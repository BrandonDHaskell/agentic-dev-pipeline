#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
echo "== test-budget-cap: a \$0.01 key must get refused, not keep spending =="

if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then skip "no master key in env"; summary; exit $?; fi
GW_HOST="${GATEWAY_URL#http://}"; GW_HOST="${GW_HOST%%:*}"
GW_PORT="${GATEWAY_URL##*:}"
if ! reachable "$GW_HOST" "$GW_PORT"; then skip "gateway unreachable"; summary; exit $?; fi

gw() { curl -fsS -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" "$@"; }

# mint a near-zero key
KEY=$(gw -X POST "${GATEWAY_URL}/key/generate" -H 'Content-Type: application/json' \
  -d '{"key_alias":"captest","models":["night-driver"],"max_budget":0.01}' | jq -r .key)
ok '[[ -n "$KEY" && "$KEY" != null ]]' "minted a test key"

# hammer it until refused or 8 tries
refused=0
for i in $(seq 1 8); do
  code=$(curl -s -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer ${KEY}" -H 'Content-Type: application/json' \
    "${GATEWAY_URL}/v1/chat/completions" \
    -d '{"model":"night-driver","messages":[{"role":"user","content":"hi"}],"max_tokens":400}')
  [[ "$code" == "429" || "$code" == "400" || "$code" == "402" ]] && { refused=1; break; }
done
ok '[[ $refused -eq 1 ]]' "over-budget key was refused (got a 4xx before 8 calls)"

gw -X POST "${GATEWAY_URL}/key/delete" -H 'Content-Type: application/json' \
  -d "{\"keys\":[\"${KEY}\"]}" >/dev/null 2>&1 || true
summary; exit $?
#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
echo "== test-fail-closed: gateway must refuse when Postgres (the ledger) is down =="
echo "   THE most important test. If it fails open, a 2am DB hiccup un-caps you."

if ! command -v podman >/dev/null && ! command -v docker >/dev/null; then
  skip "no container runtime here (run this ON the laptop)"; summary; exit $?; fi
if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then skip "no master key"; summary; exit $?; fi
GW_HOST="${GATEWAY_URL#http://}"; GW_HOST="${GW_HOST%%:*}"; GW_PORT="${GATEWAY_URL##*:}"
if ! reachable "$GW_HOST" "$GW_PORT"; then skip "gateway unreachable"; summary; exit $?; fi

CR=$(command -v podman || command -v docker)
echo "  !! This test STOPS postgres briefly. Ctrl-C now if that's not OK."
sleep 3

# baseline: a request works
base=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" \
  "${GATEWAY_URL}/v1/models"); ok '[[ "$base" =~ ^2 ]]' "baseline request works ($base)"

$CR stop postgres >/dev/null 2>&1 || { skip "couldn't stop postgres container"; summary; exit $?; }
sleep 4

# with the ledger down, a spend-incurring request must NOT succeed
code=$(curl -s -o /dev/null -w '%{http_code}' \
  -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" -H 'Content-Type: application/json' \
  "${GATEWAY_URL}/v1/chat/completions" \
  -d '{"model":"night-driver","messages":[{"role":"user","content":"hi"}],"max_tokens":5}')
no '[[ "$code" =~ ^2 ]]' "chat completion refused while ledger is down (got $code)"

$CR start postgres >/dev/null 2>&1 || true
sleep 4
echo
echo "  If the completion SUCCEEDED (2xx) with postgres down, LiteLLM fails OPEN."
echo "  Fix: a supervisor that kills the gateway when the ledger is unreachable."
echo "  Better to serve nothing than to serve unbounded."
summary; exit $?
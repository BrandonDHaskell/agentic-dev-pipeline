#!/usr/bin/env bash
# Guardrail: prove the deploy filters actually strip history/secrets/models
# before runtime/ and sandbox/ reach the agent VM.
#
# Method: run rsync BOTH ways and diff.
#   unfiltered dry-run = everything that exists
#   filtered   dry-run = what the real deploy would ship
# Every forbidden path present in the tree MUST be absent from the filtered plan.
# If a forbidden path exists AND survives the filter -> FAIL (would be shipped).
set -uo pipefail

command -v rsync >/dev/null || { echo "  FAIL: rsync not installed"; exit 1; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

FORBID='(^|/)\.env$|(^|/)\.git/|\.key$|id_ed25519|\.gguf$'
FILTERS=(--filter='- .git' --filter='- .env' --filter='- *.key'
         --filter='- id_ed25519*' --filter='- pipeline-state/' --filter='- *.gguf')

fail=0
for zone in runtime sandbox; do
  raw="$(rsync -a --dry-run -v "$ROOT/$zone/" /tmp/_vnc_$zone/ 2>&1)"
  filtered="$(rsync -a "${FILTERS[@]}" --dry-run -v "$ROOT/$zone/" /tmp/_vnc_${zone}f/ 2>&1)"

  present="$(echo "$raw"      | grep -E "$FORBID" || true)"
  shipped="$(echo "$filtered" | grep -E "$FORBID" || true)"

  if [[ -n "$shipped" ]]; then
    echo "  FAIL [$zone]: forbidden path survives the filter:"
    echo "$shipped" | sed 's/^/    /'; fail=1
  elif [[ -n "$present" ]]; then
    echo "  ok [$zone]: forbidden paths exist but the filter strips them:"
    echo "$present" | sed 's/^/    (stripped) /'
  else
    echo "  ok [$zone]: no forbidden paths present"
  fi
done
exit $fail
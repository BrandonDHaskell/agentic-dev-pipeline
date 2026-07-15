#!/usr/bin/env bash
# Static checks: does the CODE match `contracts/`? Runs anywhere, no live 
# system.
# 
# NOTE: This test is EXPECTED TO FAIL today on the two known drifts — that
# failure is the contract doing its job. See contracts/task-exit-codes.md.
source "$(dirname "$0")/lib.sh"
echo "== test-contracts: code matches contracts/ =="

R="$REPO_ROOT"
WRAP="$R/runtime/dispatch-wrapper.sh"
RUNTASK="$R/runtime/run-task.sh"
DISP="$R/orchestration/bin/night-dispatch.py"
LITE="$R/orchestration/litellm/config.yaml"
SWAP="$R/inference/llama-swap.yaml"
GATE="$R/sandbox/run-gate.sh"

have() { [[ -f "$1" ]]; }

# ---- SSH verbs: wrapper case-labels == the four verbs ----
if have "$WRAP"; then
  for v in dispatch kill-task kill-all health; do
    ok "grep -qE '^\\s*${v}\\)' '$WRAP'" "wrapper handles '$v'"
  done
  # no stray verbs
  extra=$(grep -oE '^\s+[a-z-]+\)' "$WRAP" | tr -d ' )' | grep -vE '^(dispatch|kill-task|kill-all|health)$' || true)
  ok '[[ -z "$extra" ]]' "wrapper has no verbs outside the contract (${extra:-none})"
else skip "dispatch-wrapper.sh absent"; fi

# ---- exit codes: producer set == consumer set (the 43 drift lives here) ----
if have "$RUNTASK" && have "$DISP"; then
  prod=$(grep -oE 'exit [0-9]+' "$RUNTASK" | awk '{print $2}' | sort -u | grep -vE '^(1|2)$' | tr '\n' ' ')
  cons=$(grep -oE 'rc == [0-9]+' "$DISP" | awk '{print $3}' | sort -u | tr '\n' ' ')
  echo "    producer terminal/special codes: ${prod:-none}"
  echo "    consumer handled codes:          ${cons:-none}"
  ok "grep -q 'exit 42' '$RUNTASK'"  "run-task emits 42 (budget)"
  ok "grep -q 'exit 43' '$RUNTASK'"  "run-task emits 43 (secret scanner)  <-- KNOWN DRIFT: fails until added"
  ok "grep -q 'exit 143' '$RUNTASK'" "run-task emits 143 (graceful)"
  ok "grep -q 'rc == 43' '$DISP'"    "dispatcher handles 43"
else skip "run-task.sh or dispatcher absent"; fi

# ---- model aliases: local-worker -> a real llama-swap id ----
if have "$LITE" && have "$SWAP"; then
  target=$(grep -A3 'model_name: local-worker' "$LITE" | grep -oE 'openai/[a-z0-9-]+' | head -1 | sed 's|openai/||')
  ok "grep -qE '^\\s*\"${target}\":' '$SWAP'" "gateway local-worker -> llama-swap '${target}' exists"
else skip "config.yaml or llama-swap.yaml absent"; fi

# ---- container labels ----
if have "$RUNTASK" && have "$GATE"; then
  ok "grep -q 'pipeline=night' '$RUNTASK'" "run-task labels pipeline=night"
  ok "grep -q 'pipeline=night' '$GATE'"    "run-gate labels pipeline=night"
  ok "grep -q 'pipeline.task' '$WRAP'"     "wrapper kill-task filters pipeline.task"
else skip "label producers absent"; fi

summary; exit $?
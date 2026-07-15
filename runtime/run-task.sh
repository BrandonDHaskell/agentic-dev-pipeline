#!/usr/bin/env bash
# =============================================================================
# run-task.sh <issue_number>   —   /opt/agent/run-task.sh on the runtime VM
#
# The contract implementation. Invoked by the forced-command wrapper, one
# process per task, killed between tasks.
#
# THE ONE IDEA THAT MATTERS HERE:
#   OpenHands runs the tests during its loop. This script does NOT trust that.
#   The agent is the untrusted party; "tests pass" is its claim, not a fact.
#   run-task.sh re-runs the gate itself, in a fresh network-DENIED container,
#   and only that result decides pass/fail. The harness is the referee. It does
#   not take the player's word for the score.
#
# Exit contract (consumed by the laptop dispatcher):
#   0  + "PR_OPENED" on stdout   tests green, PR up
#   42                            gateway refused (budget). TERMINAL — no retry.
#   any other nonzero            failed the gate
#
# On SIGTERM (the 06:45 graceful stop): commit WIP, push, open a DRAFT PR, exit.
# =============================================================================
set -uo pipefail

ISSUE="${1:?usage: run-task.sh <issue_number>}"
[[ "$ISSUE" =~ ^[0-9]{1,7}$ ]] || { echo "bad issue number" >&2; exit 2; }

# --- env passed via SSH (AcceptEnv-whitelisted). The driver key. ---
: "${LLM_BASE_URL:?}" "${LLM_API_KEY:?}" "${LLM_MODEL:?}"
: "${WORKER_BASE_URL:=}" "${WORKER_API_KEY:=}" "${WORKER_MODEL:=}"
: "${GITHUB_TOKEN:?}" "${GITHUB_REPO:?}"

WORK="/srv/agent/work/${ISSUE}"
SCRATCH="${WORK}/repo"
BRANCH="agent/issue-${ISSUE}"
RUNTIME_IMG="docker.openhands.dev/openhands/runtime:latest"   # pin a digest in prod
GATE_IMG="pipeline/test-gate:latest"                          # built from sandbox/Dockerfile
LABEL_ARGS=(--label pipeline=night --label "pipeline.task=${ISSUE}")

# per-task circuit breakers. The gateway cap is the backstop; these are line one.
MAX_ITER="${MAX_ITER:-40}"
TASK_BUDGET_TOK="${TASK_BUDGET_TOK:-2000000}"

log() { echo "$(date -Is) [task ${ISSUE}] $*" >&2; }

# --------------------------------------------------------------------------
# SIGTERM: partial work is reviewable; a dead container is not.
# --------------------------------------------------------------------------
GRACEFUL=0
on_term() {
  GRACEFUL=1
  log "SIGTERM — committing WIP and opening a draft PR"
  docker kill $(docker ps -q "${LABEL_ARGS[@]/#/--filter label=}" 2>/dev/null) 2>/dev/null || true
  if [[ -d "$SCRATCH/.git" ]]; then
    git -C "$SCRATCH" add -A
    git -C "$SCRATCH" commit -q -m "WIP: issue #${ISSUE} (graceful stop at $(date -Is))" || true
    git -C "$SCRATCH" push -q origin "$BRANCH" 2>/dev/null || true
    open_pr draft || true
  fi
  exit 143
}
trap on_term TERM INT

# --------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------
gh_api() {  # gh_api METHOD PATH [json]
  curl -fsS -X "$1" \
    -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${GITHUB_REPO}$2" \
    ${3:+-d "$3"}
}

open_pr() {  # open_pr [draft]
  local draft="false"; [[ "${1:-}" == "draft" ]] && draft="true"
  local title; title=$(gh_api GET "/issues/${ISSUE}" | jq -r .title)
  gh_api POST "/pulls" "$(jq -nc \
    --arg t "[agent] ${title}" --arg h "$BRANCH" --arg b "main" \
    --arg body "Closes #${ISSUE}. Automated. Gate: independent test run in a network-denied container." \
    --argjson d "$draft" \
    '{title:$t, head:$h, base:$b, body:$body, draft:$d}')" >/dev/null \
    && log "PR opened (draft=${draft})"
}

# --------------------------------------------------------------------------
# 1. scratch clone + branch. NEVER the working tree; always a throwaway.
# --------------------------------------------------------------------------
rm -rf "$WORK"; mkdir -p "$WORK"
log "cloning ${GITHUB_REPO}"
git clone -q --depth 50 \
  "https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPO}.git" "$SCRATCH" \
  || { log "clone failed"; exit 1; }
git -C "$SCRATCH" checkout -q -b "$BRANCH"
git -C "$SCRATCH" config user.name  "agent"
git -C "$SCRATCH" config user.email "agent@pipeline.local"

# --------------------------------------------------------------------------
# 2. the project declares its own gate. The pipeline is project-agnostic;
#    the consumer repo supplies the test command. No pytest hardcoded here.
# --------------------------------------------------------------------------
DESC="${SCRATCH}/.agentic-pipeline.yml"
if [[ -f "$DESC" ]]; then
  TEST_CMD=$(yq -r '.test // "false"' "$DESC")
  TEST_TIMEOUT=$(yq -r '.test_timeout // 1200' "$DESC")
  SETUP_CMD=$(yq -r '.setup // ""' "$DESC")
else
  log "no .agentic-pipeline.yml in repo — refusing. A task with no gate is not a task."
  exit 1
fi
log "gate: ${TEST_CMD} (timeout ${TEST_TIMEOUT}s)"

# --------------------------------------------------------------------------
# 3. build the task prompt from the issue. Narrow scope beats clever framing.
# --------------------------------------------------------------------------
ISSUE_JSON=$(gh_api GET "/issues/${ISSUE}")
TASK=$(jq -r '"Issue #'"${ISSUE}"': \(.title)\n\n\(.body)\n\nConstraints: change the minimum necessary. Do not modify unrelated files. Make the project test suite pass."' <<<"$ISSUE_JSON")

# --------------------------------------------------------------------------
# 4. run OpenHands headless against the scratch clone.
#    --override-with-envs is MANDATORY: without it OpenHands ignores LLM_* and
#    hangs waiting for interactive first-run setup. Model slug is LiteLLM's.
#    Headless is always auto-approve — which is why the egress allowlist and the
#    VM boundary are doing the real containment, not a confirm prompt.
# --------------------------------------------------------------------------
export SANDBOX_VOLUMES="${SCRATCH}:/workspace:rw"
export SANDBOX_RUNTIME_CONTAINER_IMAGE="$RUNTIME_IMG"
export OPENHANDS_SUPPRESS_BANNER=1
export LOG_ALL_EVENTS=true
JSONL="${WORK}/trajectory.jsonl"

log "OpenHands starting"
timeout --signal=TERM "${TEST_TIMEOUT}" \
  env LLM_MODEL="$LLM_MODEL" LLM_API_KEY="$LLM_API_KEY" LLM_BASE_URL="$LLM_BASE_URL" \
      LLM_MAX_ITERATIONS="$MAX_ITER" \
  openhands --headless --json --override-with-envs \
    -t "$TASK" > "$JSONL" 2>"${WORK}/openhands.log"
OH_RC=$?

# budget refusal surfaces as an LLM auth/budget error in the stream.
# 403 from the gateway (secret_scanner) or budget-exhausted → TERMINAL.
if grep -qiE '"status_code":\s*(402|403|429)|budget|exceeded your' "$JSONL" 2>/dev/null; then
  if grep -qiE 'budget|exceeded your' "$JSONL" 2>/dev/null; then
    log "gateway refused: budget. Terminal."; exit 42
  fi
  if grep -qiE '"status_code":\s*403' "$JSONL" 2>/dev/null; then
    log "SECRET SCANNER BLOCKED an outbound request. Investigate this trajectory."; exit 43
  fi
fi
[[ $OH_RC -eq 124 ]] && log "OpenHands hit wall-clock timeout"

# nothing changed? not a pass.
if git -C "$SCRATCH" diff --quiet && git -C "$SCRATCH" diff --cached --quiet; then
  log "agent produced no changes"
  exit 1
fi

# --------------------------------------------------------------------------
# 5. THE GATE. Independent. Network-DENIED. This is the only opinion that counts.
#    Not the OpenHands runtime image (the agent could have tampered with it) —
#    a clean gate container that mounts the code read-... writable for build
#    artifacts, but with NO network. If the suite needs the network to pass,
#    that is a smell worth seeing.
# --------------------------------------------------------------------------
log "running the gate independently (two-phase: deps proxied, tests offline)"
export TEST_CMD SETUP_CMD TEST_TIMEOUT GATE_IMG
set +e
/opt/agent/run-gate.sh "$SCRATCH" "$ISSUE"
GATE_RC=$?
set -e
log "gate exit: ${GATE_RC}"

[[ "$GRACEFUL" -eq 1 ]] && exit 143   # SIGTERM landed during the gate

if [[ $GATE_RC -ne 0 ]]; then
  log "GATE FAILED. No PR. The agent's claim of success is irrelevant."
  exit 1
fi

# --------------------------------------------------------------------------
# 6. gate is green → commit, push, open a real PR.
# --------------------------------------------------------------------------
git -C "$SCRATCH" add -A
git -C "$SCRATCH" commit -q -m "fix: issue #${ISSUE}

Automated change. Gate passed: independent test run, network-denied container.
See trajectory for the agent's reasoning."
git -C "$SCRATCH" push -q origin "$BRANCH" || { log "push failed"; exit 1; }

open_pr || { log "PR creation failed"; exit 1; }
echo "PR_OPENED"
exit 0
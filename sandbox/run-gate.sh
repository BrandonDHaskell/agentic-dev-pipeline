#!/usr/bin/env bash
# =============================================================================
# run-gate.sh <scratch_dir> <issue>   —   /opt/agent/run-gate.sh on the VM
#
# The two-phase gate. run-task.sh calls THIS instead of a bare `docker run`.
# Keeping the container mechanics in sandbox/ is why they live here, not in
# runtime/.
#
#   Phase 1 (deps):  network = sandbox-egress (proxy-only, domain allowlist).
#                    Installs deps into a named volume. Poisoned-package risk
#                    exists but is bounded — it can only reach allowlisted
#                    registries, never arbitrary hosts.
#
#   Phase 2 (gate):  network = none. The volume from phase 1 is mounted
#                    READ-ONLY. This is where agent-authored test code runs, and
#                    it cannot send a single packet anywhere.
#
# Exit: 0 = gate green, nonzero = failed. run-task.sh maps that to the contract.
# =============================================================================
set -uo pipefail

SCRATCH="${1:?scratch dir}"; ISSUE="${2:?issue}"
IMG="${GATE_IMG:-pipeline/test-gate:latest}"
DEPS_VOL="deps-${ISSUE}"
LABELS=(--label pipeline=night --label "pipeline.task=${ISSUE}")

# from the consumer repo's .agentic-pipeline.yml (parsed by run-task.sh, exported)
: "${TEST_CMD:?}" "${SETUP_CMD:=}" "${TEST_TIMEOUT:=1200}"

# shared hardening flags
readarray -t HARDEN < <(grep -vE '^\s*(#|$)' "$(dirname "$0")/run-args.env")

cleanup() { docker volume rm -f "$DEPS_VOL" >/dev/null 2>&1 || true; }
trap cleanup EXIT

log() { echo "$(date -Is) [gate ${ISSUE}] $*" >&2; }

# -------- Phase 1: deps, proxy-limited --------
if [[ -n "$SETUP_CMD" ]]; then
  log "deps phase (proxy-limited): ${SETUP_CMD}"
  docker volume create "$DEPS_VOL" >/dev/null
  docker run --rm "${LABELS[@]}" "${HARDEN[@]}" \
    --network sandbox-egress \
    -e HTTP_PROXY=http://egress-proxy:8888 \
    -e HTTPS_PROXY=http://egress-proxy:8888 \
    -e http_proxy=http://egress-proxy:8888 \
    -e https_proxy=http://egress-proxy:8888 \
    -e PIP_CACHE_DIR=/deps/pipcache \
    -v "${SCRATCH}:/workspace:rw" \
    -v "${DEPS_VOL}:/deps:rw" \
    -w /workspace \
    "$IMG" bash -lc "$SETUP_CMD" \
    || { log "deps phase failed"; return 1 2>/dev/null || exit 1; }
fi

# -------- Phase 2: gate, NO network --------
log "gate phase (network none): ${TEST_CMD}"
timeout --signal=TERM "$TEST_TIMEOUT" \
  docker run --rm "${LABELS[@]}" "${HARDEN[@]}" \
    --network none \
    -v "${SCRATCH}:/workspace:rw" \
    -v "${DEPS_VOL}:/deps:ro" \
    -w /workspace \
    "$IMG" bash -lc "$TEST_CMD"
GATE_RC=$?
log "gate exit ${GATE_RC}"
exit $GATE_RC
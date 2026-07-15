#!/usr/bin/env bash
# 06:52 — hard stop. Runs regardless of dispatcher state.
# Revoking the night key is the real backstop: even if everything else wedged,
# the credential is gone and nothing can spend.
set -uo pipefail
source "${HOME}/pipeline-state/.env"
log() { echo "[teardown $(date -Is)] $*"; }

log "stopping dispatcher"
systemctl --user stop night-dispatch.service 2>/dev/null || true

log "revoking night key"
key=$(cat "${HOME}/pipeline-state/run/night.key" 2>/dev/null || true)
if [[ -n "$key" ]]; then
  curl -fsS -X POST http://127.0.0.1:4000/key/delete \
    -H "Authorization: Bearer ${LITELLM_MASTER_KEY}" \
    -H 'Content-Type: application/json' \
    -d "{\"keys\": [\"${key}\"]}" >/dev/null && log "revoked" || log "WARN revoke failed"
  rm -f "${HOME}/pipeline-state/run/night.key"
fi

log "kill-all on the agent VM (forced-command verb)"
ssh -i "${HOME}/pipeline-state/id_ed25519_dispatch" -o BatchMode=yes \
  "${AGENT_SSH_HOST:-agent-vm}" kill-all || true

log "teardown complete"
#!/usr/bin/env bash
# 22:55 — wake workstation, verify healthy, preload the MoE.
# The point is to FAIL AT 22:55, not at 03:00. A night that aborts here is free.
set -euo pipefail
source "${HOME}/pipeline-state/.env"
log() { echo "[preflight $(date -Is)] $*"; }

log "waking ${WORKSTATION_HOST} (${WORKSTATION_MAC})"
wakeonlan "${WORKSTATION_MAC}" || true

log "waiting for llama-swap"
for i in $(seq 1 48); do
  curl -fsS -m 5 -H "Authorization: Bearer ${LLAMA_SWAP_KEY}" \
    "http://${WORKSTATION_HOST}:9292/health" >/dev/null 2>&1 && { log "up (${i})"; break; }
  [[ $i -eq 48 ]] && { log "FATAL: workstation never came up"; exit 1; }
  sleep 5
done

log "preloading night-worker"
curl -fsS -m 600 -H "Authorization: Bearer ${LLAMA_SWAP_KEY}" \
  "http://${WORKSTATION_HOST}:9292/v1/chat/completions" \
  -d '{"model":"night-worker","messages":[{"role":"user","content":"ok"}],"max_tokens":1}' \
  >/dev/null || { log "FATAL: worker preload failed"; exit 1; }

log "gateway liveness"
curl -fsS -m 10 http://127.0.0.1:4000/health/liveliness >/dev/null \
  || { log "FATAL: gateway down"; exit 1; }

log "agent VM reachable via forced command"
ssh -i "${HOME}/pipeline-state/id_ed25519_dispatch" -o BatchMode=yes \
  "${AGENT_SSH_HOST:-agent-vm}" health | grep -q OK \
  || { log "FATAL: agent VM health != OK"; exit 1; }

log "preflight green"
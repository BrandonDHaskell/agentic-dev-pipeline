#!/usr/bin/env bash
# 06:55 — swap llama-swap back to FIM so autocomplete is warm at 07:00.
# Requesting the FIM model IS the swap; the MoE/9B gets evicted.
set -euo pipefail
source "${HOME}/pipeline-state/.env"
curl -fsS -m 60 -H "Authorization: Bearer ${LLAMA_SWAP_KEY}" \
  "http://${WORKSTATION_HOST}:9292/v1/completions" \
  -d '{"model":"fim","prompt":"def _warm():","max_tokens":1}' >/dev/null
echo "[day-profile $(date -Is)] FIM warm, night worker evicted"
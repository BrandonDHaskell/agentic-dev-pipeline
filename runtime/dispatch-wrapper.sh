#!/usr/bin/env bash
# FORCED COMMAND. /opt/agent/dispatch-wrapper.sh on the runtime VM.
# The laptop's dispatch key is pinned to this via command= in authorized_keys.
# It CANNOT open a shell. It can utter exactly the four verbs below.
# $SSH_ORIGINAL_COMMAND is treated as DATA — split on whitespace, never eval'd.
set -euo pipefail
umask 077
LOG=/var/log/agent/dispatch-wrapper.log
mkdir -p "$(dirname "$LOG")"
log() { echo "$(date -Is) [${SSH_CLIENT%% *}] $*" >> "$LOG"; }
deny() { log "DENIED: ${SSH_ORIGINAL_COMMAND:-<none>}"; echo "refused" >&2; exit 126; }

CMD="${SSH_ORIGINAL_COMMAND:-}"; [[ -z "$CMD" ]] && deny
read -r -a ARGV <<< "$CMD"
VERB="${ARGV[0]:-}"; ARG="${ARGV[1]:-}"
is_issue() { [[ "$ARG" =~ ^[0-9]{1,7}$ ]]; }
log "ACCEPTED: $CMD"

case "$VERB" in
  dispatch)  is_issue && [[ ${#ARGV[@]} -eq 2 ]] || deny; exec /opt/agent/run-task.sh "$ARG" ;;
  kill-task) is_issue && [[ ${#ARGV[@]} -eq 2 ]] || deny
             exec docker kill "$(docker ps -q --filter "label=pipeline.task=${ARG}")" 2>/dev/null || exit 0 ;;
  kill-all)  [[ ${#ARGV[@]} -eq 1 ]] || deny
             ids=$(docker ps -q --filter "label=pipeline=night" || true)
             [[ -n "$ids" ]] && docker kill $ids; log "kill-all: [${ids:-none}]"; exit 0 ;;
  health)    [[ ${#ARGV[@]} -eq 1 ]] || deny
             docker info >/dev/null 2>&1 && echo OK || { echo "docker down" >&2; exit 1; } ;;
  *) deny ;;
esac
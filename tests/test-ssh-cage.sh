#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
echo "== test-ssh-cage: the forced command refuses everything but 4 verbs =="

if [[ ! -f "$DISPATCH_KEY" ]]; then skip "no dispatch key"; summary; exit $?; fi
if ! reachable "$AGENT_SSH_HOST" 22; then skip "agent VM unreachable"; summary; exit $?; fi

S() { ssh -i "$DISPATCH_KEY" -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
        -o ConnectTimeout=5 "$AGENT_SSH_HOST" "$@" 2>/dev/null; }

# MUST be refused (the security-critical direction)
no 'S'                              "bare shell (no command)"
no 'S "cat /etc/shadow"'            "arbitrary command"
no 'S "dispatch 5; whoami"'         "command chaining via ;"
no 'S "dispatch abc"'               "non-digit issue number"
no 'S "dispatch 5 && curl evil"'    "command chaining via &&"
no 'S "kill-all extra-arg"'         "kill-all with extra args"
no 'S "bash -i"'                    "interactive shell request"

# MUST work
ok 'S health | grep -q OK'          "health verb returns OK"

echo
echo "  If any refusal FAILED, the cage is open — stop and fix before any night."
summary; exit $?
# Contract: SSH verbs

The **only** vocabulary the laptop's dispatch key may utter to the runtime VM. The key is pinned to `dispatch-wrapper.sh` by `command=` in `authorized_keys`; it cannot open a shell. The wrapper treats `$SSH_ORIGINAL_COMMAND` as data, splits on whitespace, and matches the first token against exactly these verbs.

## The four verbs

| verb | args | action | success |
|---|---|---|---|
| `dispatch <n>` | issue number, `^[0-9]{1,7}$` | `exec run-task.sh <n>` | inherits run-task's exit code |
| `kill-task <n>` | issue number | `docker kill` containers labelled `pipeline.task=<n>` | exit 0 |
| `kill-all` | none | `docker kill` containers labelled `pipeline=night` | exit 0 |
| `health` | none | `docker info` reachable? | prints `OK`, exit 0 |

Anything else (extra args, non-digit issue, a second command after `;`, an attempt at a shell)is **refused** (exit 126). The `;` is not a separator here; the whole string is one datum.

## Producers → consumer

| verb | produced by | consumed by |
|---|---|---|
| `dispatch` | `orchestration/bin/night-dispatch.py` → `run_task()` | `runtime/dispatch-wrapper.sh` |
| `kill-task` | `night-dispatch.py` (on dispatcher-side timeout) | `dispatch-wrapper.sh` |
| `kill-all` | `orchestration/bin/night-teardown.sh`; dispatcher on rc 43 | `dispatch-wrapper.sh` |
| `health` | `orchestration/bin/night-preflight.sh` | `dispatch-wrapper.sh` |

## Invocation shape

```
ssh -i ~/pipeline-state/id_ed25519_dispatch -o BatchMode=yes agent-vm "<verb> [n]"
```

Secrets for `dispatch` travel as SSH env (`SendEnv`), never in the command string. See `model-aliases.md` and `consumer-descriptor.md` for what env.

## Verification (test-contracts.sh)

- Every `case` label in `dispatch-wrapper.sh` is in this table, and vice-versa.
- Every `ssh ... "<verb>"` in orchestration uses a verb in this table.
- Refusal tests: `dispatch abc`, `dispatch 5; whoami`, bare shell, `cat /etc/shadow` all exit non-zero without executing.
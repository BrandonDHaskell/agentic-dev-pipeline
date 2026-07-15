# Contract: container labels

Every container spawned during a night must be labelled so the kill verbs can find it. A missing label means a container the 06:52 `kill-all` can't see (which is a process *still* running (and possibly spending)) into your workday.

## The labels

| label | value | on which containers |
|---|---|---|
| `pipeline` | `night` | **every** container spawned during a night (no exceptions) |
| `pipeline.task` | `<issue_number>` | per-task containers (gate deps phase, gate test phase, OpenHands runtime) |

## Who applies them

| spawner | file | labels set |
|---|---|---|
| task runner | `runtime/run-task.sh` | `LABEL_ARGS=(--label pipeline=night --label pipeline.task=<n>)` |
| gate runner | `sandbox/run-gate.sh` | `LABELS=(--label pipeline=night --label pipeline.task=<n>)` |
| OpenHands runtime | spawned by OpenHands | **see caveat below** |

## Who reads them

| reader | file | filter |
|---|---|---|
| `kill-task <n>` | `runtime/dispatch-wrapper.sh` | `--filter label=pipeline.task=<n>` |
| `kill-all` | `runtime/dispatch-wrapper.sh` | `--filter label=pipeline=night` |

## CAVEAT — OpenHands' own runtime container

OpenHands spawns its runtime container itself; it may not inherit these labels. Two options, pick one and document it:

1. Configure `SANDBOX_RUNTIME_CONTAINER_IMAGE` label passthrough if the version supports it; or
2. `kill-all` additionally greps containers by the OpenHands naming prefix.

Until resolved, **`kill-all` may miss the OpenHands runtime container.** The VM boundary still contains it (it dies with the guest), but a clean kill is better than relying on that. Track this; don't assume the label covers it.

## Verification (test-contracts.sh)

- `run-task.sh` and `run-gate.sh` both set `pipeline=night` on every `docker run`.
- `dispatch-wrapper.sh` `kill-task` filters `pipeline.task`, `kill-all` filters
  `pipeline=night`.
- Integration: spawn a labelled sleeper, confirm `kill-all` reaps it.
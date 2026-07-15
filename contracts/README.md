# contracts/

The interfaces the zones agree on. This directory is why the pipeline is a monorepo: these are the seams where two zones must match, and where a silent mismatch is a 3am failure rather than a compile error.

## The rule

**Change the contract here first. Then change both sides to match.** Never edit a producer or consumer directly to "fix" a mismatch — that just moves the drift. `tests/test-contracts.sh` asserts the code matches these docs; if it fails, one side wandered.

## The contracts

| file | seam | producer(s) | consumer(s) |
|---|---|---|---|
| `ssh-verbs.md` | laptop → VM control | orchestration dispatcher/teardown/preflight | runtime `dispatch-wrapper.sh` |
| `task-exit-codes.md` | VM → laptop result | runtime `run-task.sh` | orchestration dispatcher |
| `model-aliases.md` | agent → gateway → inference | orchestration `config.yaml` | inference `llama-swap.yaml` |
| `container-labels.md` | task lifecycle → kill | runtime/sandbox container spawns | `dispatch-wrapper.sh` kill verbs |
| `consumer-descriptor.md` | pipeline → any consumer repo | each consumer's `.agentic-pipeline.yml` | runtime `run-task.sh` |

## Single source of truth

The five READMEs (root + four zones) and the code all restate pieces of these. Those restatements are convenience copies. **When they disagree with a file here, this file wins.** Trim restatements to pointers where possible.
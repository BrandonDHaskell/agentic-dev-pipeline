# Contract: task exit codes

The result channel from `run-task.sh` (runtime VM) to the dispatcher (laptop). The dispatcher branches the night on these. Getting one wrong means either a runaway (missed terminal signal) or a wasted slot (a win counted as a failure).

## The codes

| code | stdout | meaning | dispatcher action |
|---|---|---|---|
| `0` | `PR_OPENED` | gate green, PR opened | count **win**, next task |
| `2` | — | bad usage / bad issue number | count miss, next task |
| `42` | — | gateway refused: **budget** | **TERMINAL** — stop the night |
| `43` | — | **secret scanner tripped** (blocked exfil) | **HALT LOUDLY** — kill-all, revoke night key, urgent alert, stop |
| `143` | — | SIGTERM at deadline: WIP committed, **draft** PR opened | count **partial**, leave issue open, next task |
| other | — | failed the independent gate | count **miss**, next task |

## Why 42 and 43 are both terminal but different

- **42** is economic: you're out of money. Stop cleanly, report, try tomorrow. 
- **43** is a security event: something in a task tried to send credential-shaped data out through the gateway. That is not "this task failed"; it means a task attempted exfiltration (possibly via prompt injection). Halt everything, kill containers, revoke, and make noise. Do **not** quietly continue the queue.

## Why 143 is not a failure

A task truncated by the 06:45 SIGTERM did partial work and left a draft PR. Counting it as a failure poisons your gate-pass-rate metric — the one number that tells you whether the pipeline is working. It's a separate `partial` bucket.

## Producer → consumer

- Producer: `runtime/run-task.sh` (every `exit` path).
- Consumer: `orchestration/bin/night-dispatch.py` → `run_task()` return mapping
  and `main()` loop branching.

## KNOWN DRIFT (fix before first real night)

- `run-task.sh` as shipped exits `42` on budget but **never emits `43`**. The dispatcher already handles `43`. Add the `exit 43` path to `run-task.sh` on the secret-scanner/403 branch (the review of run-task.sh flagged this).

## Verification (test-contracts.sh)

- Every `exit N` in `run-task.sh` appears in this table.
- Every `rc == N` in the dispatcher appears in this table.
- Symmetric difference of the two sets is empty **except** intentional passthrough (`other = failed`). Today that check FAILS on 43 until run-task.sh is fixed (that failure is the contract doing its job).
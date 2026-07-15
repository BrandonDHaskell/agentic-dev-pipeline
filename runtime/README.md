# runtime/ — the KVM guest. The dangerous zone.

This is the one place untrusted code actually runs. Everything here exists to answer one question: **when the agent goes wrong** (bad code, prompt injection from an issue body, a runaway loop) **what stops it, and what's the blast radius?**

## The layers, outermost first

1. **VM boundary.** OpenHands needs the Docker socket (root-equivalent). So it lives in a KVM guest, not on the host with your source and keys. Worst case, `virsh destroy` the guest and rebuild from cloud-init.
2. **No sudo.** The `agent` user cannot escalate inside the guest.
3. **Forced-command SSH.** The laptop's key speaks four verbs, never a shell.
4. **Egress allowlist** on the per-task sandbox (that's `sandbox/`, Zone C).
5. **Branch protection on main** (GitHub side). Even a fully compromised agent
   cannot merge — it can only open a PR for review.

## The idea that makes the gate trustworthy

`run-task.sh` does not rely on OpenHands’ claim that the tests passed. Although OpenHands runs the tests during its own execution loop, the agent is considered untrusted, so its report is treated only as a claim — not as the final verdict. After the agent finishes, `run-task.sh` independently reruns the project’s test command in a fresh container with `--network none`. Only the result of that independent test run determines whether the task passes or fails.

The harness is the referee. It does not take the player's word for the score.

## The project supplies its own gate

The pipeline is project-agnostic. Each consumer repo ships a
`.agentic-pipeline.yml`:

```yaml
test: "pytest -q"
test_timeout: 1200
setup: "pip install -e ."      # optional
```

No repo, no descriptor → `run-task.sh` refuses the task.

## The exit contract (consumed by the dispatcher)

| exit | meaning | dispatcher does |
|---|---|---|
| `0` + `PR_OPENED` | gate green, PR up | count a win, next task |
| `42` | gateway refused (budget) | **stop the night. terminal.** |
| `143` | SIGTERM — WIP draft PR opened | graceful stop |
| other | failed the gate | count a miss, next task |

## Install

```bash
# on the HOST
./vm/provision-vm.sh
virsh autostart agent-vm

# into the guest (via `make deploy-runtime` from repo root — rsync, not clone)
#   dispatch-wrapper.sh -> /opt/agent/
#   run-task.sh         -> /opt/agent/
#   openhands/config.toml -> /home/agent/.openhands/
#   ssh/50-agent.conf   -> /etc/ssh/sshd_config.d/
#   paste laptop pubkey -> /home/agent/.ssh/authorized_keys
#   systemd/*           -> enable openhands-gc.timer
```

## Verify the cage before trusting a night (from the laptop)

```
ssh agent-vm                        # REFUSED (no shell)
ssh agent-vm 'cat /etc/shadow'      # REFUSED
ssh agent-vm 'dispatch 5; whoami'   # REFUSED (; is not a separator here)
ssh agent-vm 'dispatch abc'         # REFUSED (not digits)
ssh agent-vm health                 # prints OK
```

If any of the first four gets through, stop and fix it. The whole SSH design
rests on those four refusals.

## Notes

- **CPU contention.** Inference (`--threads 16`) and this VM (8 vCPU) oversubscribe the 7950X during active decode. Fine for an unattended batch. If you ever want them isolated, `cpuset` the VM to cores 8-15 and pin llama.cpp to 0-7 — an optimization, not a requirement.
- **The runtime image should be digest-pinned** in run-task.sh before real use; `:latest` is a placeholder.
- **run-task.sh is deliberately strict about "no changes = fail."** An agent that edits nothing has not solved anything, regardless of what it claims.
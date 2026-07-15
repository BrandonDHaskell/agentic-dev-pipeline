# orchestration/ — external server control

Holds every credential; holds no source code. Coordinates the night, enforces the budget, and is the single revocation point. Currently, sequential by design.

## What runs here

| Item | Notes |
|---|---|
| LiteLLM | credential airlock; mints per-task + per-night virtual keys |
| Postgres | key defs + the spend ledger (enforcement backing, not telemetry) |
| Prometheus + Grafana | metrics |
| 6 systemd timers | the coordination layer |
| forced-command SSH | the only channel to the agent VM |

Note: No Redis (one gateway, nothing to sync), nginx/Caddy, Tailscale (LAN +
forced-command key), n8n (systemd is cron).

## Budget model (hybrid, sequential)

- **Night key**: minted 23:00, deleted 06:52, lifetime cap `NIGHT_BUDGET_USD`. Global ceiling and single revocation point.
- **Per-task key**: minted per task, lifetime cap `TASK_BUDGET_USD`, revoked when the task ends. Blast radius = one task. A rogue task overspends by at most its own ceiling before the between-task cumulative check stops the night.
- **Worker key**: `$0`, local models only. A runaway bulk loop costs nothing.

Zero external churn: the provider sees one real key; the gateway mints locals instantly.

## Exit-code handling (matches runtime/run-task.sh)

| rc | meaning | dispatcher |
|---|---|---|
| 0 + PR_OPENED | win | count, next |
| 42 | budget refused | **stop the night** |
| 43 | secret scanner tripped | **kill-all, revoke, alert, stop** |
| 143 | SIGTERM / WIP draft PR | count as *partial*, leave issue open |
| other | failed gate | count as miss, next |

43 is not a task failure, *it's an attempted credential exfiltration*. It halts the night loudly.

## Layout

```
~/agentic-dev-pipeline/orchestration/   the repo. symlinked into ~/.config.
~/pipeline-state/                        NOT git. .env, dispatch key, run/.
```

## Install

```bash
./bin/../../orchestration/00-provision.sh    # if you kept the provisioner
cp .env.example ~/pipeline-state/.env && chmod 600 ~/pipeline-state/.env && $EDITOR ...

# pin the litellm digest
podman pull ghcr.io/berriai/litellm:v1.83.0
podman inspect --format '{{index .RepoDigests 0}}' ghcr.io/berriai/litellm:v1.83.0
#   -> paste into containers/litellm.container

# symlink units (git pull becomes the deploy)
mkdir -p ~/.config/systemd/user ~/.config/containers/systemd
ln -sf ~/agentic-dev-pipeline/orchestration/systemd/*.{service,timer,target,slice} ~/.config/systemd/user/
ln -sf ~/agentic-dev-pipeline/orchestration/containers/*.{container,network} ~/.config/containers/systemd/
systemctl --user daemon-reload
systemctl --user enable --now pipeline.target
```

## The switch

```bash
systemctl --user start pipeline.target    # everything up, timers armed
systemctl --user stop  pipeline.target    # everything down (PartOf= makes stop stop)
systemd-cgtop | grep pipeline.slice       # one accountable footprint
```


## Starting out slow

`.env` ships `MAX_TASKS_PER_NIGHT=6 / NIGHT_BUDGET_USD=25 / TASK_BUDGET_USD=5`. For the first week drop to `2 / 5 / 3`. The first question isn't "is the agent good" — it's "does the plumbing survive eight hours unattended," and that's a five-dollar question.

## TODO (do not skip):

- [ ] **Cap fires.** Mint a $0.10 key, loop cheap requests, expect a hard refusal.
- [ ] **Counter survives reboot.** Spend, `reboot`, confirm the counter didn't reset.
- [ ] **Fails CLOSED.** Stop Postgres, send a request. If LiteLLM keeps proxying to Anthropic while it can't reach its own ledger, your cap is decorative. This is the single most important thing to verify in the whole build.


# agentic-dev-pipeline

A two-machine pipeline that runs test-gated coding agents overnight and hands you a short stack of reviewable PRs in the morning. Project-agnostic: any repo that ships a `.agentic-pipeline.yml` descriptor can be a consumer.

The design rests on this statement: **on this hardware, a local model cannot drive the agent loop well enough to be worth your morning review time.** So a frontier model (Claude, ChatGPT, Gemini, etc.) drives, under a hard budget cap, and the local model does bulk grunt work. Everything else follows from that and from a second constraint: **your scarce resource is review attention, not tokens or GPU hours** — which is why the pipeline runs *sequentially* and caps itself at what you can actually read over coffee.

---

## The two machines (plus a Pi)

| host | spec | role |
|---|---|---|
| **workstation** | Ryzen 9 7950X · 96 GB · RTX 2080 Super 8 GB · Debian 13 | all compute: inference + the agent VM |
| **laptop** | i7-7500U · 32 GB · Debian 13 headless | control plane: gateway, keys, scheduler |
| **pi** | Raspberry Pi 5 · 4 GB | out-of-band watchdog + kill switch (the one thing *not* in the pipeline) |

The laptop holds every credential and no source code. The workstation holds all the code and no provider keys. That inversion is the security design in one line.

---

## The four zones

Named for what they do, not where they sit. Each has its own README.

| zone | runs on | trust | what it is |
|---|---|---|---|
| **`inference/`** | workstation host, user `llama` | trusted | llama.cpp + llama-swap. FIM by day, worker model by night. |
| **`runtime/`** | KVM guest on the workstation | **hightly dangerous** | OpenHands controller + the task runner. Where untrusted code is orchestrated. |
| **`sandbox/`** | spawned per task inside the VM | untrusted | the per-task containers. Deps install proxied; tests run with no network. |
| **`orchestration/`** | laptop | trusted | LiteLLM gateway, Postgres ledger, the six timers, the dispatcher. |

```
                          laptop (orchestration)                 workstation
  ┌─────────────┐        ┌────────────────────────┐        ┌───────────────────────┐
  │ Claude Code │──day──▶│                        │        │  inference (host)     │
  │  / editor   │────────┼───────────────┐        │┌──────▶│  llama-swap :9292     │
  └─────────────┘    FIM (loopback, workstation-local)     │   day: FIM            │
                         │  LiteLLM gateway :4000 │───────▶│   night: worker/MoE   │
  ┌────────────┐         │  Postgres (spend)      │        └───────────────────────┘
  │ 6 systemd  │─────────│  6 timers + dispatcher │        ┌───────────────────────┐
  │  timers    │         └──────────┬─────────────┘        │  runtime (KVM guest)  │
  └────────────┘          forced-command SSH ─────────────▶│  dispatch-wrapper.sh  │
                     (dispatch|kill-task|kill-all|health)  │  run-task.sh          │
        ┌─────┐                                            │   └─ OpenHands        │
        │ pi  │──watchdog + kill switch (out of band)──────│   └─ sandbox/         │
        └─────┘                                            └───────────────────────┘
```

---

## How a night runs

Hard window, 23:00 → 07:00, enforced by timers and key deletion (not by any process cooperating).

```
22:55  preflight: wake workstation, health-check, preload the worker model.
       (Fails here for free; a 03:00 failure costs a morning.)
23:00  mint ephemeral night key (global cap). Dispatch loop opens.
       For each task, sequentially, until MAX_TASKS / budget / last-dispatch:
         mint per-task key (blast-radius cap) → ssh dispatch <n> → run-task.sh:
           scratch clone → OpenHands edits → INDEPENDENT test gate → PR → exit code
         revoke per-task key.
06:00  last dispatch. No task started that can't plausibly finish.
06:45  SIGTERM: in-flight agent commits WIP, opens a draft PR.
06:52  hard stop: revoke night key, kill-all containers.
06:55  swap llama-swap back to FIM so autocomplete is warm.
07:00  one push notification: N tried, M green, $X spent, cost/PR, links.
```

The exit code from `run-task.sh` is the contract between the VM and the laptop: `0`+`PR_OPENED` = win, `42` = budget (stop the night), `43` = secret scanner tripped (halt loudly), `143` = graceful partial. See `contracts/`.

---

## The load-bearing ideas

These are the decisions the whole thing depends on. If you change one, re-derive the rest.

1. **Frontier drives, local works.** A local model at 8 GB VRAM lands below the SWE-bench threshold where overnight success justifies review overhead. Claude drives under a cap; the local model summarises, classifies, triages.
2. **Review attention is the scarce resource.** `MAX_TASKS_PER_NIGHT` is set to what you can read, not what fits in the window. Sequential, not concurrent — concurrency buys throughput you can't consume.
3. **The harness is the referee.** OpenHands runs tests in its loop, but `run-task.sh` re-runs them independently in a network-denied container. The agent's "tests pass" is a claim, not a verdict.
4. **The test suite is the acceptance gate.** No `.agentic-pipeline.yml`, no task. A task whose success a machine can't check doesn't belong overnight.
5. **Credentials live in exactly one process.** The gateway mints revocable, budget-capped, model-scoped virtual keys. Nothing downstream holds a real provider key. One `/key/delete` severs everything.
6. **Prefer removing capability over checking for misuse.** The `$0` worker key can't reach a paid provider. The gate container has no network. The SSH key can't open a shell. Controls beat policies.

---

## Security model at a glance

Defence in depth, outermost first:

- **VM boundary** — OpenHands needs a root-equivalent Docker socket, so it lives in a KVM guest, never on the host with your source and keys.
- **Forced-command SSH** — the laptop's key speaks four verbs, never a shell.
- **Egress allowlist** — sandbox containers reach a domain-allowlisted proxy for deps and nothing else; the test phase has no network at all.
- **Gateway budget caps** — enforced *outside* the agent's trust boundary. Agent logic, buggy or injected, cannot route around them.
- **Branch protection on `main`** — even a fully compromised agent can only open a PR you review.
- **Out-of-band kill switch** — hosted on the Pi, so a wedged laptop can't also disable your ability to stop the run.

Threat model detail lives in `docs/threat-model.md`.

---

## Repo layout & the deploy boundary

```
agentic-dev-pipeline/          private. NOTHING secret, by construction.
├── README.md                  ← you are here
├── Makefile                   the deploy boundary
├── .gitignore
├── contracts/                 the interfaces the zones agree on
├── inference/                 → rsync to workstation:/opt/inference
├── runtime/                   → rsync to agent-vm:/opt/agent
├── sandbox/                   → rsync to agent-vm:/opt/sandbox
├── orchestration/             → symlink into laptop ~/.config
├── tests/                     the scripts that prove the cage holds
└── docs/                      threat-model, runbook
```

Secrets live in `~/pipeline-state/` on each machine, outside the tree, injected at runtime. That's what makes the repo safe to hold and push.

**The repo is never cloned onto the agent VM.** A clone would hand the agent the timer schedule, the laptop's address, the kill-switch URL, and the secret-scanner regexes. `make deploy-runtime` rsyncs *artifacts*, not history. The only git on the VM is a throwaway scratch clone of the consumer repo, inside the sandbox.

---

## Bootstrap order

Stand it up bottom-up; each layer is testable before the next exists.

1. **`inference/`** — build llama.cpp (SM 75), tune `--n-cpu-moe`, confirm FIM is sub-200 ms and the worker answers from the laptop.
2. **`orchestration/`** — gateway up, then run the three tests that matter: cap fires, counter survives reboot, **fails closed when Postgres dies**.
3. **`runtime/` + `sandbox/`** — provision the VM, run the four SSH-cage refusal tests and the egress test before any real task.
4. **First real night** — `MAX_TASKS=2`, `$5` cap, one repo you know how to check. Learn whether the *plumbing* survives eight hours before asking whether the agent is any good.

---

## v1 discipline

The temptation is to wire in the local driver, run ten parallel agents, and point it at a greenfield project overnight. Don't. v1 is deliberately dull:

- Sonnet drives, through a `$5`/task and `$25`/night cap.
- Sequential. Two tasks a night to start.
- GitHub issues in, PRs out, your existing test suite as the gate.
- No local model in the loop yet — add it only after you've measured real per-task cost and test-gate pass rate.

The numbers you get in week one — cost per merged PR, gate pass rate — decide everything downstream, including whether that GPU upgrade is ever worth it.

---

## Status

Built: `inference/`, `runtime/`, `sandbox/`, `orchestration/`. Remaining root items: `contracts/`, `tests/`, `Makefile`, `docs/`. See each zone's README for what's proven vs. what still needs a first real run — notably the budget-refusal propagation path and the Docker-vs-nftables egress tuning, both flagged in place.
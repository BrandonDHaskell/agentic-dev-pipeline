# sandbox/ — per-task isolation, deployed into the runtime VM

The gate and the agent-work containers both run agent-influenced code. This zone decides what that code can touch. One principle: **the test run** (where agent-authored code actually executes) **gets zero network. Full stop.**

## Two phases, two network postures

| phase | what runs | network | why |
|---|---|---|---|
| deps | `setup` from the repo's descriptor | proxy-only, domain allowlist | installs need registries; nothing else |
| gate | `test` from the repo's descriptor | **none** | this is where malicious test code would run |

This split ensure dependencies re-warmed in phase 1 into a named volume, which phase 2 mounts **read-only** and runs against with no network at all.

## Why a proxy, not an IP allowlist

PyPI, npm, crates, GitHub are all CDN-backed with rotating IPs. An IP allowlist breaks weekly or gets widened until it means nothing. `tinyproxy` with a **domain** allowlist says what you actually mean, and survives the CDNs moving.

## The layers

1. `sandbox-internal` is a Docker `--internal` network (no route out, at all).
2. The agent's work container sits there; its only reachable peer is the proxy.
3. The proxy (`sandbox-egress` + `sandbox-internal`) forwards to allowlisted domains only. A raw-IP connection through it dies at the proxy.
4. `egress-allowlist.nft` is the VM-level backstop (belt to Docker's suspenders) in case a Docker rule regresses or someone adds a route by hand.
5. The gate container is `--network none`: Docker enforces it directly, no rules needed.

## THE control to actually verify

The whole anti-injection story reduces to one test. From inside a spawned sandbox container:

```bash
curl -m5 https://example.com          # must FAIL (not allowlisted)
curl -m5 https://pypi.org             # deps phase: ok. gate phase: FAIL.
curl -m5 http://attacker.test         # must FAIL, always
```

If a gate-phase container can reach anything, the containment is theatre. Run `tests/test-egress.sh` (in the repo's tests/) before trusting a night.

## Install (on the runtime VM)

```bash
docker build -t pipeline/test-gate:latest -f Dockerfile .   # pin a digest for prod
./egress-proxy/networks.sh
cp egress-proxy/egress-proxy.container ~/.config/containers/systemd/
systemctl --user daemon-reload && systemctl --user start egress-proxy
# merge egress-allowlist.nft into the VM's nftables; verify it survives docker start:
sudo nft -f egress-allowlist.nft && sudo nft list ruleset | grep -A20 'table inet sandbox'
```

## Notes / honest edges

- **Docker vs nftables is genuinely fiddly.** Docker rewrites the ruleset on start. Load `egress-allowlist.nft` AFTER docker is up and confirm with `nft list ruleset` that your drop isn't shadowed. If it is, drop the table priority to -200. This is the part most likely to need hands-on tuning.
- **`--read-only` rootfs** breaks test suites that write outside /workspace, /deps, or /tmp. That's usually a test-hygiene smell — but if a project needs a writable path, add a tmpfs line to run-args.env rather than dropping the flag.
- **run-task.sh should call `run-gate.sh`**, not its own inline `docker run`. That inline version had the `--network none` + `pip install` contradiction; run-gate.sh is the corrected replacement. Update the reference when you wire the two together.
- **Poisoned packages remain a residual risk** in the deps phase — the proxy bounds *where* they reach, not *whether* a malicious dependency executes. Committing lockfiles in the consumer repo and installing with `--require-hashes` (pip) or `npm ci` closes most of that gap.
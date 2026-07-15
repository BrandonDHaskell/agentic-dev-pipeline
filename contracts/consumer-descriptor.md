# Contract: consumer repo descriptor

The interface between the (project-agnostic) pipeline and any repo it works on. This is the fifth contract — not in the original four, but real: `run-task.sh` refuses any repo without it, and the root README promises project-agnosticism that only this file delivers.

## The file

Each consumer repo ships `.agentic-pipeline.yml` at its root:

```yaml
# required
test: "pytest -q"              # the acceptance gate. Exit 0 = pass.

# optional
setup: "pip install -e ."      # deps step, runs in the PROXIED phase
test_timeout: 1200             # seconds; default 1200
```

## How run-task.sh uses it

| field | phase | network | notes |
|---|---|---|---|
| `setup` | deps | proxied (registries allowlisted) | may install; runs first |
| `test` | gate | **none** | the verdict. Runs offline against pre-installed deps. |
| `test_timeout` | gate | — | wall-clock bound on the test phase |

No file, or no `test` field → `run-task.sh` **refuses the task** (exit 1). A task whose success a machine can't check does not belong in the overnight queue.

## Design consequences

- **Deps must install in `setup`, not `test`.** The test phase has no network by design; anything `test` tries to fetch will fail. That failure is a smell worth seeing, not a bug to work around.
- **Commit a lockfile.** `setup` reaching a poisoned package is the residual risk the egress proxy bounds but doesn't eliminate. `pip install --require-hashes` / `npm ci` closes most of it.
- **The pipeline knows nothing project-specific.** Language, framework, test command — all declared here. That's what lets one pipeline serve many repos.

## Verification (test-contracts.sh + per-repo)

- A fixture repo with a valid descriptor passes the gate; one without is refused.
- `setup`/`test` are strings; `test_timeout` is an int if present.
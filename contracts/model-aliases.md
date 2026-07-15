# Contract: model aliases

Two namespaces meet here. Agents ask the **gateway** for an alias; the gateway resolves some aliases to cloud providers and one to **llama-swap**, which knows its own model ids. The seam is `local-worker → night-worker`, and it spans `orchestration/` and `inference/`.

## Namespace 1 — gateway aliases (what agents request)

Defined in `orchestration/litellm/config.yaml`. Agents/keys reference these, never a raw model name — so you can swap the underlying model without touching any agent config.

| alias | resolves to | attached to which key |
|---|---|---|
| `night-driver` | `anthropic/claude-sonnet-5` | per-task key, night key |
| `night-driver-hard` | `anthropic/claude-opus-4-8` | separate key, flagged-hard tasks only |
| `day-chat` | `anthropic/claude-sonnet-5` | day-interactive |
| `local-worker` | `openai/night-worker` @ llama-swap | worker key ($0 budget) |

## Namespace 2 — llama-swap model ids (what inference serves)

Defined in `inference/llama-swap.yaml`. These are requested directly (FIM, loopback) or via the `local-worker` alias (worker, through the gateway).

| id | model | when | reached via |
|---|---|---|---|
| `fim` | Qwen2.5-Coder-7B | day autocomplete | direct, loopback `:9292` |
| `fim-fast` | Qwen2.5-Coder-3B | day, if 7B lags | direct, loopback |
| `night-worker` | Qwen3.5-9B Q4 | night bulk work | gateway `local-worker` |
| `night-worker-big` | 35B-A3B MoE | night, needs reasoning | gateway (retarget `local-worker`) |

## THE SEAM

`local-worker` (gateway) **must** point at a real llama-swap id. Today that is `night-worker`. If you rename either side, rename both:

- gateway: `orchestration/litellm/config.yaml` → `local-worker` `model:` field
- inference: `inference/llama-swap.yaml` → the `"night-worker":` block key

`night-preflight.sh` preloads by requesting `night-worker` — that string must match too, or preflight warms the wrong model (or none).

## Verification (test-contracts.sh)

- `local-worker`'s `model:` (strip `openai/`) exists as a key in `llama-swap.yaml`.
- The model id `night-preflight.sh` preloads exists in `llama-swap.yaml`.
- `day-profile.sh` requests an id that exists in `llama-swap.yaml` (`fim`).
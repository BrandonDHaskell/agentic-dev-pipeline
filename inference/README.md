# inference/ — workstation host, user `llama`

Serves two models to two consumers, and never both at once, because 8GB of Turing VRAM does not permit it.

| | consumer | transport | why |
|---|---|---|---|
| `fim` | your editor | **loopback** | Editor runs on this box. FIM never touches the network. |
| `night-worker` | laptop gateway | LAN :9292 | The `local-worker` alias resolves here. |

## The GPU and the constraint 

RTX 2080 SUPER is Turing (SM 7.5): 8GB, ~496 GB/s, **no BF16, no FP8**. That
rules out most modern vLLM/SGLang paths, which assume both. llama.cpp is needed for this reason.

The machine is multipurpose including gaming on ocasion. The display stays on the 2080S meaning a budget of **~7.2GB usable**.

## Install

    sudo useradd -r -m -d /opt/inference -s /usr/sbin/nologin llama
    sudo install -d -o llama /opt/inference/{models,logs,bin}

    ./build-llamacpp.sh                    # SM 75. Not optional.
    # drop the llama-swap release binary in /opt/inference/bin/
    ./fetch-models.sh                      # pin the hashes in models.manifest

    ./tune-ncmoe.sh /opt/inference/models/<moe>.gguf     # ← DO THIS
    # ...then set --n-cpu-moe in llama-swap.yaml from the result

    sudo cp systemd/llama-swap.service /etc/systemd/system/
    sudo systemctl enable --now llama-swap
    # merge nftables-llama.nft into the host ruleset

## Sanity checks

    # FIM path (loopback, sub-200ms is the target)
    time curl -s localhost:9292/v1/completions -d '{"model":"fim","prompt":"def fib(n):","max_tokens":32}' >/dev/null

    # night path, from the LAPTOP
    curl -s workstation:9292/v1/chat/completions \
      -d '{"model":"night-worker","messages":[{"role":"user","content":"hi"}]}'
    # ^ this evicts fim. That IS the profile flip. There is no flip script.

## Two things I want you to actually measure

**Your memory clock.** `sudo dmidecode -t memory | grep -i "configured memory speed"`.
2x48GB dual-rank on AM5 very often does not train at its rated 6400. Hybrid MoE
decode is bandwidth-bound, so this number, not the GPU, sets your night-worker-big
speed. Under 6000 and my estimates were optimistic.

**Whether `fim` at 7B feels fast enough.** Ghost text that lags your typing is
worse than no ghost text. If it drags, switch the editor to `fim-fast` (3B) —
roughly 3x the decode rate for somewhat worse completions. It's one word in your
editor config; there's no reason to agonise, just try both.
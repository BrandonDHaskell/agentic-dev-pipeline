#!/usr/bin/env bash
# Find the right --n-cpu-moe for this box. Do not guess this; measure it.
#
# -ncmoe N pushes the expert FFNs of N layers into system RAM while attention
# and shared layers stay on the GPU. Because only ~3B params activate per token,
# you read ~1.7GB per token instead of the ~20GB a dense 32B would demand.
# That is the entire reason an 8GB card can run a 35B model at all.
#
# The optimum is the SMALLEST N that does not OOM: fewer experts in RAM = fewer
# bytes across the DDR5 bus = faster decode. Sweep down until it breaks.
set -euo pipefail

BIN=${BIN:-/opt/inference/llama.cpp/build/bin}
MODEL=${1:?usage: tune-ncmoe.sh /path/to/moe.gguf}

echo "== memory clock (this is your real bottleneck, not the GPU) =="
sudo dmidecode -t memory | grep -i "configured memory speed" | sort -u
echo "   Anything under 6000 and hybrid decode will be slower than estimated."
echo "   2x48GB dual-rank on AM5 very often does NOT train at its rated speed."
echo

printf '%-8s %-12s %-12s %s\n' "ncmoe" "prefill t/s" "decode t/s" "result"
for N in 999 40 36 32 28 24 20 16; do
  out=$("${BIN}/llama-bench" -m "${MODEL}" -ngl 99 --n-cpu-moe "${N}" \
        -p 512 -n 128 -r 2 -o csv 2>/dev/null) || { printf '%-8s %s\n' "$N" "OOM — stop here, use the previous row"; break; }
  pp=$(echo "$out" | awk -F, '/pp512/{print $NF}' | tr -d '"' | cut -d. -f1)
  tg=$(echo "$out" | awk -F, '/tg128/{print $NF}' | tr -d '"' | cut -d. -f1)
  printf '%-8s %-12s %-12s %s\n' "$N" "${pp:-?}" "${tg:-?}" "ok"
done

echo
echo "Pick the lowest ncmoe that did not OOM, leaving ~500MB VRAM headroom."
echo "Then set it in llama-swap.yaml under night-worker-big."
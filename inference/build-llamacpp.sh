#!/usr/bin/env bash
# Build llama.cpp for an RTX 2080 SUPER (Turing, SM 7.5).
#
# The arch flag is not optional. Turing has FP16 tensor cores and INT8, but NO
# BF16 and NO FP8. Building without -DCMAKE_CUDA_ARCHITECTURES=75 either fails
# or silently produces a binary that JITs at every launch.
#
# The modern vLLM/SGLang paths assume BF16 weights and FP8 KV.
set -euo pipefail

PREFIX=${PREFIX:-/opt/inference}
SRC="${PREFIX}/llama.cpp"
JOBS=$(nproc)

command -v nvcc >/dev/null || { echo "nvcc not found. Install the CUDA toolkit."; exit 1; }
nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv

sudo install -d -o "$(id -un)" "${PREFIX}"

if [[ -d "${SRC}/.git" ]]; then
  git -C "${SRC}" fetch --tags && git -C "${SRC}" pull --ff-only
else
  git clone https://github.com/ggml-org/llama.cpp "${SRC}"
fi

# Pin it. An unattended pipeline should not silently change inference engines
# because you happened to rebuild on a Tuesday. Record what you built.
git -C "${SRC}" rev-parse HEAD > "${PREFIX}/llama.cpp.sha"
echo "building $(cat "${PREFIX}/llama.cpp.sha")"

cmake -S "${SRC}" -B "${SRC}/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=75 \
  -DGGML_CUDA_F16=ON \
  -DGGML_NATIVE=ON \
  -DLLAMA_CURL=ON \
  -DLLAMA_BUILD_TESTS=OFF

cmake --build "${SRC}/build" --config Release -j "${JOBS}"

"${SRC}/build/bin/llama-server" --version
echo
echo "OK. Binaries in ${SRC}/build/bin/"
echo "Now run ./tune-ncmoe.sh to find the expert-offload split for YOUR memory clock."
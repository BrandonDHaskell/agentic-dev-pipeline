# =============================================================================
# pipeline/test-gate — the referee image.
#
# Two jobs, run as two phases by run-gate.sh:
#   1. deps  : install the project's dependencies (proxy-limited network)
#   2. gate  : run the project's test command (NO network at all)
#
# The image itself carries only the language toolchains. Project deps are NOT
# baked in — they come from each consumer repo's lockfile at deps-phase time,
# so one image serves one repo and whatever's next.
# =============================================================================
FROM debian:13-slim

# Toolchains for the languages your projects actually use. Add/trim to taste —
# every extra runtime is extra attack surface in a container that runs
# agent-authored code.
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git \
      python3 python3-venv python3-pip pipx \
      nodejs npm \
      build-essential \
    && rm -rf /var/lib/apt/lists/*

# Non-root. The gate runs code the agent wrote; it does so as nobody-in-particular.
RUN useradd -m -u 10001 -s /usr/sbin/nologin runner
USER runner
WORKDIR /workspace

# pip/npm honour these; run-gate.sh sets them only in the deps phase.
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_INPUT=1 \
    NPM_CONFIG_FUND=false \
    NPM_CONFIG_AUDIT=false

# No ENTRYPOINT. run-gate.sh supplies the command per phase.
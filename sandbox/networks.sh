#!/usr/bin/env bash
# Create the two docker networks the sandbox model needs. Run once on the VM.
set -euo pipefail
# agent side: --internal = NO route to the outside world at all.
docker network inspect sandbox-internal >/dev/null 2>&1 || \
  docker network create --internal --subnet 172.31.0.0/24 sandbox-internal
# proxy side: normal bridge, the proxy's outbound path.
docker network inspect sandbox-egress >/dev/null 2>&1 || \
  docker network create --subnet 172.30.0.0/24 sandbox-egress
echo "networks ready: sandbox-internal (no egress), sandbox-egress (proxy only)"
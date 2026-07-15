#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
echo "== test-egress: sandbox containers can't reach the internet =="
echo "   Run this ON the agent VM (where docker + the sandbox networks live)."

if ! command -v docker >/dev/null; then skip "no docker (run on the agent VM)"; summary; exit $?; fi
IMG="${GATE_IMG:-pipeline/test-gate:latest}"
docker image inspect "$IMG" >/dev/null 2>&1 || { skip "gate image not built"; summary; exit $?; }

# gate phase = --network none. Nothing resolves, nothing connects.
G() { docker run --rm --network none "$IMG" bash -lc "$1" 2>/dev/null; }
no 'G "curl -m5 https://example.com"'        "network-none: reach example.com"
no 'G "curl -m5 https://pypi.org"'           "network-none: reach pypi"
no 'G "getent hosts github.com"'             "network-none: even DNS resolves"

# deps phase = proxied. allowlisted host OK, arbitrary host DENIED.
if docker network inspect sandbox-egress >/dev/null 2>&1; then
  P() { docker run --rm --network sandbox-egress \
        -e HTTPS_PROXY=http://egress-proxy:8888 -e HTTP_PROXY=http://egress-proxy:8888 \
        "$IMG" bash -lc "$1" 2>/dev/null; }
  ok 'P "curl -m8 -sfo /dev/null https://pypi.org/simple/"' "proxied: pypi allowed"
  no 'P "curl -m8 -sfo /dev/null https://example.com"'      "proxied: example.com denied"
  no 'P "curl -m8 -sfo /dev/null http://attacker.test"'     "proxied: attacker host denied"
else
  skip "sandbox-egress network not created yet"
fi

echo
echo "  If a network-none container reached ANYTHING, the containment is theatre."
summary; exit $?
# shared test helpers. sourced by every test-*.sh
# TAP-ish output: PASS/FAIL/SKIP with a running tally in the caller.
set -uo pipefail

PASS=0; FAIL=0; SKIP=0
_g() { printf '\033[32m'; }; _r() { printf '\033[31m'; }; _y() { printf '\033[33m'; }; _n() { printf '\033[0m'; }

pass() { _g; echo "  PASS $*"; _n; PASS=$((PASS+1)); }
fail() { _r; echo "  FAIL $*"; _n; FAIL=$((FAIL+1)); }
skip() { _y; echo "  SKIP $*"; _n; SKIP=$((SKIP+1)); }

# a check that MUST succeed
ok()   { if eval "$1"; then pass "${2:-$1}"; else fail "${2:-$1}"; fi; }
# a check that MUST fail (refusals, denials) — the security-critical direction
no()   { if eval "$1"; then fail "${2:-should have been refused: $1}"; else pass "${2:-refused: $1}"; fi; }

reachable() { timeout 3 bash -c "</dev/tcp/$1/$2" 2>/dev/null; }

summary() {
  echo
  echo "  ── ${PASS} passed, ${FAIL} failed, ${SKIP} skipped ──"
  [[ $FAIL -eq 0 ]]
}

# load env if present (for host names / keys); tests degrade to SKIP without it
[[ -f "${HOME}/pipeline-state/.env" ]] && source "${HOME}/pipeline-state/.env" || true
: "${WORKSTATION_HOST:=workstation}" "${AGENT_SSH_HOST:=agent-vm}"
: "${GATEWAY_URL:=http://127.0.0.1:4000}"
DISPATCH_KEY="${HOME}/pipeline-state/id_ed25519_dispatch"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
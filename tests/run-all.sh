#!/usr/bin/env bash
# Run every test. Separates real failures from environment skips.
# Usage: ./run-all.sh          (all)
#        ./run-all.sh static   (only tests that need no live system — CI-safe)
cd "$(dirname "$0")"
MODE="${1:-all}"

STATIC=(test-contracts.sh)
LIVE=(test-ssh-cage.sh test-budget-cap.sh test-egress.sh)
DESTRUCTIVE=(test-fail-closed.sh)   # stops postgres; opt-in only

case "$MODE" in
  static) set -- "${STATIC[@]}" ;;
  live)   set -- "${STATIC[@]}" "${LIVE[@]}" ;;
  all)    set -- "${STATIC[@]}" "${LIVE[@]}" ;;
  full)   set -- "${STATIC[@]}" "${LIVE[@]}" "${DESTRUCTIVE[@]}" ;;
  *) echo "usage: run-all.sh [static|live|all|full]"; exit 2 ;;
esac

echo "fail-closed (destructive) is NOT in 'all'. Run './run-all.sh full' to include it."
echo

rc=0
for t in "$@"; do
  echo "════════════════════════════════════════════════════════"
  bash "$t" || rc=1
  echo
done
exit $rc
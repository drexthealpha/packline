#!/usr/bin/env bash
# Every Packline test in one go, stopping at the first failure:
#   1 pytest (the rules on the CSV files; no Docker)
#   2 the ObjectScript tests in the running SCO container (./setup.sh first)
#   3 the screen checks (quick: one phone size and 1280; FULL=1 for every size) and
#     check:build, when src/ui has its packages
#     (cd src/ui && npm ci)
# A part that cannot run here is reported as skipped, with what it needs.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== 1 pytest"
./setup.sh --data-only >/dev/null
python3 -m pytest -q tests

echo "== 2 ObjectScript tests in SCO"
if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
  out=$(./scripts/test-iris.sh)
  echo "$out" | grep -E "^(All PASSED|Some tests FAILED|.*FAILED)" || true
  echo "$out" | grep -q "All PASSED" || { echo "$out" | tail -40; echo "ObjectScript tests FAILED"; exit 1; }
else
  echo "skipped: SCO is not running (./setup.sh starts it)"
fi

echo "== 3 screen checks"
if [ -d src/ui/node_modules ]; then
  ux=check:ux:quick; [ "${FULL:-0}" = 1 ] && ux=check:ux
  (cd src/ui && npm run --silent "$ux" && npm run --silent check:build)
else
  echo "skipped: no src/ui/node_modules (cd src/ui && npm ci, about 250 MB)"
fi
echo "== all tests passed"

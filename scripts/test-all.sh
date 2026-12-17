#!/usr/bin/env bash
# Every Packline test in one go, stopping at the first failure:
#   1 pytest (the rules on the CSV files; no Docker)
#   1b with FULL=1 only: ./setup.sh again on the running install, leaving no new production
#     error, warning or failed message (scripts/production-errors.sh mark, then check)
#   2 the ObjectScript tests in the running SCO container (./setup.sh first)
#   3 the screen checks (quick: one phone size and 1280; FULL=1 for every size) and
#     check:build, when src/ui has its packages
#     (cd src/ui && npm ci, about 260 MB; npx playwright install --only-shell chromium, about 290 MB)
#   With FULL=1, each ObjectScript run below is also checked from outside afterwards: it must
#   leave no new production error (scripts/production-errors.sh mark, then check).
#   4 with FULL=1 only: what a reviewer does first (scripts/reviewer-walk.sh: the README walk,
#     the reviewer commands, the own-dataset examples), then pytest and the ObjectScript tests
#     again: they must pass on a reviewer's data too. This changes the data as the walk does;
#     ./setup.sh --reset, then ./setup.sh, gives the starting figures back.
#   5 with FULL=1 only: ./setup.sh --stop, ./setup.sh --start, then the ObjectScript tests again
#     (they must pass after a restart too)
#   6 with FULL=1 only: the crash check (scripts/test-restart.sh: a logged call survives
#     docker kill and ./setup.sh --start)
# A part that cannot run here is reported as skipped, with what it needs.
#   --quick  a smoke run in about a minute: pytest, one API call per page on the running
#            stack (each must answer 200 with JSON), and check:build
set -euo pipefail
cd "$(dirname "$0")/.."
# pytest from the README's venv (python3 -m venv .venv && .venv/bin/pip install pytest) when there.
PY=python3; [ -x .venv/bin/python ] && PY=.venv/bin/python

if [ "${1:-}" = "--quick" ]; then
  echo "== 1 pytest"
  ./setup.sh --data-only >/dev/null
  "$PY" -m pytest -q tests
  echo "== 2 one API call per page"
  if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
    PACKLINE_USER=sam PACKLINE_PASSWORD=packline-demo
    [ -f packline.env ] && . ./packline.env       # Packline's own sign-in, not the admin
    for route in "/" board suppliers/SUP-0005 "lots/next?item=PART004&qty=150" humidity zones production/errors issues kpis settings; do
      out=$(curl -s -u "$PACKLINE_USER:$PACKLINE_PASSWORD" -o /dev/null -w "%{http_code} %{content_type}" "http://localhost:${PACKLINE_WEB_PORT:-52773}/packline/${route#/}")
      case "$route:$out" in
        /:200\ text/html*|*:200\ application/json*) echo "ok   $route" ;;
        *) echo "FAIL $route: $out"; exit 1 ;;
      esac
    done
  else
    echo "skipped: SCO is not running (./setup.sh starts it)"
  fi
  echo "== 3 build"
  if [ -d src/ui/node_modules ]; then (cd src/ui && npm run --silent check:build); else echo "skipped: no src/ui/node_modules"; fi
  echo "== quick tests passed"
  exit 0
fi

echo "== 1 pytest"
./setup.sh --data-only >/dev/null
"$PY" -m pytest -q tests

# With FULL=1: ./setup.sh again on the running install, as reviewers do (panel 52 reran it 16 s
# after the first): it must leave no new production error, warning or failed message.
if [ "${FULL:-0}" = 1 ] && docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
  echo "== 1b ./setup.sh again on the running install"
  ./scripts/production-errors.sh mark
  rc=0; out=$(./setup.sh 2>&1) || rc=$?
  [ "$rc" = 0 ] || { echo "$out" | tail -40; echo "setup rerun FAILED"; exit 1; }
  ./scripts/production-errors.sh check
fi

echo "== 2 ObjectScript tests in SCO"
if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
  [ "${FULL:-0}" = 1 ] && ./scripts/production-errors.sh mark
  rc=0; out=$(./scripts/test-iris.sh 2>&1) || rc=$?
  echo "$out" | grep -E "^(All PASSED|Some tests FAILED|.*FAILED)" || true
  [ "$rc" = 0 ] || { echo "$out" | tail -40; echo "ObjectScript tests FAILED"; exit 1; }
  [ "${FULL:-0}" = 1 ] && ./scripts/production-errors.sh check
else
  echo "skipped: SCO is not running (./setup.sh starts it)"
fi

echo "== 3 screen checks"
if [ -d src/ui/node_modules ]; then
  ux=check:ux:quick; [ "${FULL:-0}" = 1 ] && ux=check:ux
  (cd src/ui && npm run --silent "$ux" && npm run --silent check:build)
else
  echo "skipped: no src/ui/node_modules (cd src/ui && npm ci, about 260 MB; then npx playwright install --only-shell chromium, about 290 MB)"
fi
if [ "${FULL:-0}" = 1 ]; then
  echo "== 4 the tests again after the README walk and the reviewer commands"
  if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
    ./scripts/production-errors.sh mark
    ./scripts/reviewer-walk.sh
    "$PY" -m pytest -q tests
    rc=0; out=$(./scripts/test-iris.sh 2>&1) || rc=$?
    echo "$out" | grep -E "^(All PASSED|Live data untouched|.*FAILED)" || true
    [ "$rc" = 0 ] || { echo "$out" | tail -40; echo "ObjectScript tests FAILED after the walk"; exit 1; }
    ./scripts/production-errors.sh check
  else
    echo "skipped: SCO is not running (./setup.sh starts it)"
  fi
  echo "== 5 ./setup.sh --stop, ./setup.sh --start, then the ObjectScript tests again"
  if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
    ./setup.sh --stop >/dev/null && ./setup.sh --start >/dev/null
    ./scripts/production-errors.sh mark
    rc=0; out=$(./scripts/test-iris.sh 2>&1) || rc=$?
    echo "$out" | grep -E "^(All PASSED|Live data untouched|.*FAILED)" || true
    [ "$rc" = 0 ] || { echo "$out" | tail -40; echo "ObjectScript tests FAILED after a restart"; exit 1; }
    ./scripts/production-errors.sh check
  else
    echo "skipped: SCO is not running (./setup.sh starts it)"
  fi
  echo "== 6 crash check: docker kill, then ./setup.sh --start"
  if docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
    ./scripts/test-restart.sh
  else
    echo "skipped: SCO is not running (./setup.sh starts it)"
  fi
fi
echo "== all tests passed"

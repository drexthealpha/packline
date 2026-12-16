#!/usr/bin/env bash
# Does what a reviewer does first, through the same API calls the pages make: the README's
# 8-step walk, then its "For reviewers who prefer commands" block, then both own-dataset
# examples (three damp readings and a humidity check; a sensor file). Each call must answer 2xx.
# It changes the data as a reviewer would (an issue closed, calls logged, PO dates, a purchase
# order, readings, a new damp-air issue). The tests must still pass after it: CI and
# FULL=1 scripts/test-all.sh run them again after this. ./setup.sh --reset, then ./setup.sh,
# gives the starting figures back.
set -euo pipefail
cd "$(dirname "$0")/.."
PACKLINE_USER=sam PACKLINE_PASSWORD=packline-demo
# shellcheck source=../packline.env
[ -f packline.env ] && . ./packline.env
B=http://localhost:${PACKLINE_WEB_PORT:-52773}/packline

call() {   # method path [json body]
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "$PACKLINE_USER:$PACKLINE_PASSWORD" -X "$1" \
    -H 'Content-Type: application/json' ${3:+-d "$3"} "$B/$2")
  case "$code" in 2*) echo "ok   $1 $2" ;; *) echo "FAIL $1 $2: HTTP $code" >&2; exit 1 ;; esac
}

echo "== README walk"
call GET  board                                                                   # 1, 2
# Sam's morning: "He marks them down", Done on card 1, which closes SCO's issue for each lot.
for uid in $(curl -s -u "$PACKLINE_USER:$PACKLINE_PASSWORD" "$B/board" |
             python3 -c 'import json,sys; print(" ".join(u for a in json.load(sys.stdin)["actionItems"] if a["kind"] == "expiring" for u in a.get("uids") or []))'); do
  call POST "issues/$uid/done" '{"note":""}' >/dev/null
done
echo "ok   Done on card 1 (the mark-down)"
call POST issues/DO-2026-12-11-pull/done '{"note":""}'                           # 3
call GET  issues
call POST suppliers/SUP-0005/call '{"note":"","answers":[{"ref":"9c2e279b","date":"2026-12-17"}]}'   # 4
call POST suppliers/SUP-0005/call '{"note":"","rest":"onTime"}'
call GET  'lots/next?item=PART004&qty=150'                                       # 6
call GET  'lots/next?item=PART004&qty=500'
call POST orders '{"item":"PART004","qty":267}'
call GET  humidity                                                                # 7
call POST zones/readings '{"zone":"CANDY","time":"2026-12-11T07:00","humidity":58,"source":"meter"}'

echo "== For reviewers who prefer commands"
call POST issues/DO-2026-12-11-pull/done
call POST suppliers/SUP-0005/call '{"ref":"9c2e279b","date":"2026-12-17"}'

echo "== Own dataset"
call POST zones/readings '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
call POST humidity/check
f=$(mktemp); trap 'rm -f "$f"' EXIT
printf 'zone,time,humidity\nCOOKIE,2026-12-11 08:00,72\nCOOKIE,2026-12-11 09:00,72\nCOOKIE,2026-12-11 10:00,72\n' > "$f"
chmod 644 "$f"     # as the README's printf leaves it: IRIS must be able to read it (mktemp makes it 600)
docker compose cp "$f" sco:/external/readings-in/readings.csv >/dev/null && echo "ok   sensor file readings.csv"
echo "== walk done: the data is now as a reviewer leaves it (./setup.sh --reset, then ./setup.sh, starts over)"

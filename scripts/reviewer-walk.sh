#!/usr/bin/env bash
# Does what a reviewer does first, in the README's order, through the same API calls the pages
# make: the 8-step walk (step 5's two commands at step 5), the four tasks' "Try it"
# calls, then both own-dataset examples (three damp readings as JSON, the same as a sensor file,
# then a humidity check).
# Each call must answer 2xx, and each figure the README quotes is checked at the point where the
# README quotes it, including the ones an earlier step changes (step 7's meter reading and the
# own-dataset readings change the damp-air card). So the README and this script cannot drift.
#
# It changes the data as a reviewer would (an issue closed, calls logged, PO dates, a purchase
# order, readings, a new damp-air issue). On data a walk already changed (CI and FULL=1
# scripts/test-all.sh run it again after the tests), the figures the walk itself changes are
# not checked again; every call still must answer 2xx. ./setup.sh --reset, then ./setup.sh,
# gives the starting figures back.
#
# --file-alone: only the own-dataset file example and the check after it, on fresh data (right
# after ./setup.sh): the file alone must give what the README says, without the JSON example.
set -euo pipefail
cd "$(dirname "$0")/.."
PACKLINE_USER=sam PACKLINE_PASSWORD=packline-demo
# shellcheck source=../packline.env
[ -f packline.env ] && . ./packline.env
B=http://localhost:${PACKLINE_WEB_PORT:-52773}/packline
OUT=$(mktemp); f=$(mktemp); trap 'rm -f "$OUT" "$f"' EXIT

call() {   # method path [json body]: the answer is kept in $OUT for expect
  local code
  code=$(curl -s -o "$OUT" -w '%{http_code}' -u "$PACKLINE_USER:$PACKLINE_PASSWORD" -X "$1" \
    -H 'Content-Type: application/json' ${3:+-d "$3"} "$B/$2")
  case "$code" in 2*) echo "ok   $1 $2" ;; *) echo "FAIL $1 $2: HTTP $code" >&2; exit 1 ;; esac
}

# expect "what the README says" 'python test on d (the last answer, as JSON)' [walked]
# "walked": a figure the walk itself changes, checked only on fresh data.
expect() {
  if [ "${3:-}" = walked ] && [ "$FRESH" != 1 ]; then echo "  -   $1 (not checked: the data was walked before)"; return; fi
  if python3 - "$2" "$OUT" <<'PY'
import json, sys
d = json.load(open(sys.argv[2]))
board = lambda kind: next(c for c in d["cards"] if c["kind"] == kind)
sys.exit(0 if eval(sys.argv[1], {"d": d, "board": board}) else 1)
PY
  then echo "  ok  $1"; else echo "  FAIL README says: $1" >&2; head -c 600 "$OUT" >&2; echo >&2; exit 1; fi
}

damp_hours() {   # the dashboard's "Damp hours by day" pivot, as "day:hours" pairs
  docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep '^d ' | cut -d' ' -f2- | tr '\n' ' '
set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT [Measures].[dampHours] ON 0, NON EMPTY [readingTime].[H1].[Day].Members ON 1 FROM [PacklineDampAir]")
for r = 1:1:rs.%GetRowCount() { set v = rs.%GetOrdinalValue(1, r) if v { do rs.%GetOrdinalLabel(.l, 2, r) write "d ", $zdate($zdateh(l(1), 6), 3), ":", v, ! } }
halt
OS
}
# The dashboard and Weather show the same damp hours: per day, the dashboard's count is the
# hours of the damp spells Weather lists (the forecast's, and each zone's measured ones).
agree() {
  local hours h z
  hours=$(damp_hours); h=$(mktemp); z=$(mktemp)
  curl -s -u "$PACKLINE_USER:$PACKLINE_PASSWORD" "$B/humidity" > "$h"; curl -s -u "$PACKLINE_USER:$PACKLINE_PASSWORD" "$B/zones" > "$z"
  if python3 - "$h" "$z" "$hours" <<'PY'
import json, sys
from datetime import datetime, timedelta
spells = json.load(open(sys.argv[1]))["spells"] + [s for z in json.load(open(sys.argv[2]))["zones"] for s in z.get("spells") or []]
seen = {datetime.fromisoformat(s["start"]) + timedelta(hours=i) for s in spells for i in range(s["hours"])}
weather = {}
for t in seen:
    weather[t.date().isoformat()] = weather.get(t.date().isoformat(), 0) + 1
board = dict(p.split(":") for p in sys.argv[3].split())
board = {d: int(n) for d, n in board.items()}
print("  ok  Dashboard and Weather agree on damp hours by day:", board) if board == weather else print("  FAIL dashboard", board, "Weather", weather)
sys.exit(board != weather)
PY
  then rm -f "$h" "$z"; else rm -f "$h" "$z"; exit 1; fi
}

# The README's sensor file (the same three candy aisle hours), dropped in the readings folder;
# the file source reads it within 10 seconds and moves it out of the folder.
sensor_file() {
  printf 'zone,time,humidity\nCANDY,2026-12-11 05:00,72\nCANDY,2026-12-11 06:00,72\nCANDY,2026-12-11 07:00,72\n' > "$f"
  chmod 644 "$f"     # as the README's printf leaves it: IRIS must be able to read it (mktemp makes it 600)
  docker compose cp "$f" sco:/external/readings-in/readings.csv >/dev/null && echo "ok   sensor file readings.csv"
  for _ in $(seq 30); do
    docker compose exec -T sco test -e /external/readings-in/readings.csv || break
    sleep 1
  done
  call GET zones >/dev/null
  expect 'The sensor file loaded: 3 readings saved' 'd["files"]["last"]["file"] == "readings.csv" and d["files"]["last"]["saved"] == 3 and not d["files"]["last"]["error"]'
  expect 'Its three candy aisle readings are in' 'any(z["zoneId"] == "CANDY" and z.get("readings", 0) >= 3 for z in d["zones"])'
}

# The check after the readings, and what the README says follows: one High issue for the
# candy aisle's damp morning, the card "Damp air now", and the forecast's issue as it was.
# On walked data the candy aisle's issue may be closed already: step 7's reading ended its
# spell before, SCO's KPI closed it, and SCO raises no second issue for the same first hour.
check_after_readings() {
  call POST humidity/check
  expect 'Then check: issuesRaised 1' 'd["issuesRaised"] == 1' walked
  call GET  board
  expect 'The damp-air card reads "Measured 72% in the candy aisle" and is High, titled "Damp air now", and says to act now' \
    'board("damp")["figure"] == {"qualifier": "Measured", "value": "72%", "label": "in the candy aisle"} and board("damp")["severity"] == 1 and board("damp").get("actNow") is True and board("damp")["nextStep"].startswith("Now: ") and board("damp")["by"] == "now" and board("damp")["when"].startswith("Do it now: the candy aisle read 72% at Fri 11 Dec, 07:00.")'
  expect 'The card still warns of Tuesday: "Ahead Tue 15 Dec, 03:00: worst case 94%"' 'board("damp")["why"].startswith("Ahead Tue 15 Dec, 03:00: worst case 94%; warm the chocolate room to 18")'
  call GET  humidity
  expect 'Weather says to act now too' 'd["actNow"] and d["actNow"]["text"].startswith("Damp now: the candy aisle read 72%")'
  call GET  issues
  expect 'The candy aisle'"'"'s SCO issue says to act now too, and is the one High damp-air issue open' \
    '[(i["severity"], (i.get("nextStep") or "")[:5], (i.get("description") or "")[:38]) for i in d["issues"] if i["kind"] == "damp" and i["status"] == "open" and i["severity"] == 1] == [(1, "Now: ", "Damp air measured in the candy aisle F")]' walked
  expect 'The forecast'"'"'s Tuesday issue stays a Watch, in its own words' \
    'any(i["kind"] == "damp" and i["status"] == "open" and i["severity"] == 2 and (i.get("description") or "").startswith("Damp air Tue 15 Dec 03:00") for i in d["issues"])' walked
  hours=$(damp_hours)
  case " $hours" in *" 2026-12-11:3 "*) echo "  ok  The dashboard adds 3 damp hours on 11 Dec" ;;
    *) echo "  FAIL README says: the dashboard adds 3 damp hours on 11 Dec; it has: $hours" >&2; exit 1 ;; esac
  agree
}

# Fresh data: the pull task still open and no reading sent yet, as after a plain ./setup.sh.
call GET issues >/dev/null
FRESH=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(int(any(i["uid"] == "DO-2026-12-11-pull" and i["status"] == "open" for i in d["issues"])))' "$OUT")
call GET zones >/dev/null
[ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["feed"]["yours"])' "$OUT")" = 0 ] || FRESH=0
[ "$FRESH" = 1 ] && echo "== fresh data: every quoted figure is checked" || echo "== data walked before: figures the walk changes are not checked again"

if [ "${1:-}" = "--file-alone" ]; then
  [ "$FRESH" = 1 ] || { echo "FAIL --file-alone needs fresh data: ./setup.sh --reset, then ./setup.sh" >&2; exit 1; }
  echo "== Own dataset: the sensor file alone, on fresh data"
  sensor_file
  check_after_readings
  echo "== the file example alone gives what the README says"
  exit 0
fi

echo "== README walk"
call GET board                                                                    # 1
expect 'The Expiring soon card is High and reads "21,721 units to mark down this week"' 'board("expiring")["severity"] == 1 and (board("expiring")["figure"]["value"], board("expiring")["figure"]["label"]) == ("21,721", "units to mark down this week")'
expect 'The Damp air coming card (no zone damp yet) is a Watch: it reads "Worst case 94% humidity inside"' 'not board("damp").get("actNow") and board("damp")["severity"] == 2 and board("damp")["figure"]["qualifier"] == "Worst case" and board("damp")["figure"]["value"] == "94%"' walked
expect 'Late store orders card: why "The other 31 wait on Candy Canes (12 ct)", Details "94% likely in by Sat 12 Dec"' \
  'board("late")["why"].startswith("The other 31 wait on Candy Canes (12 ct)") and any("94% likely in by Sat 12 Dec" in x for x in board("late")["details"])'
expect 'Below the cards, Short on the shelf: "104 short now", "4,530 on the way" for Candy Canes' 'any(p["name"].startswith("Candy Canes") and p["gap"] == 104 and p["arriving"] == 4530 for p in d["week"]["parts"])'
call POST issues/DO-2026-12-11-pull/done '{"note":""}'                            # 3
call GET  issues
expect 'Show all: the pull task shows Closed' 'any(i["uid"] == "DO-2026-12-11-pull" and i["status"] == "closed" for i in d["issues"])'
call POST suppliers/SUP-0005/call '{"note":"","answers":[{"ref":"9c2e279b","date":"2026-12-17"}]}'   # 4
expect '"1 of 14 answered"' 'd.get("answered") == 1 and d.get("asked") == 14' walked
call POST suppliers/SUP-0005/call '{"note":"","rest":"onTime"}'
expect '"14 of 14 answered"' 'd.get("answered") == 14 and d.get("asked") == 14' walked
call GET board
expect 'The row reads "Called: all 14 answered": Prairie Crunch is off the supplier card' 'not any(l["supplierId"] == "SUP-0005" for l in board("suppliers").get("lines", []))' walked
# SCO closes the call line's workflow task in the background (about 5 s): its issue is closed soon after.
for i in $(seq 1 30); do
  st=$(printf "SELECT status FROM SC_Data.Issue WHERE uid = 'DO-2026-12-11-call-SUP-0005'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC | grep -c '| closed |' || true)
  [ "$st" -ge 1 ] && break; sleep 1
done
[ "$st" -ge 1 ] && echo "  ok  Step 4, SCO: the call line's issue is closed" || { echo "  FAIL the call line's issue is not closed in SCO" >&2; exit 1; }
# 5: the new date in SCO, through its REST API and its SQL (the README's two commands)
date=$(curl -s -u "superuser:$(cat .admin-password)" "http://localhost:${PACKLINE_WEB_PORT:-52773}/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4" |
       python3 -c 'import json,sys; print(json.load(sys.stdin).get("committedDeliveryDate", "")[:10])')
[ "$date" = 2026-12-17 ] && echo "  ok  Step 5, SCO's REST API: committedDeliveryDate 2026-12-17" || { echo "  FAIL SCO's REST API gives committedDeliveryDate '$date'" >&2; exit 1; }
sql=$(printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" |
  docker compose exec -T sco iris sql IRIS -U SC)
case "$sql" in *2026-12-17*) true ;; *) false ;; esac && echo "  ok  Step 5, SQL: committedDeliveryDate 2026-12-17" || { echo "  FAIL SQL does not show 2026-12-17" >&2; exit 1; }
call GET  'lots/next?item=PART004&qty=150'                                        # 6
expect 'Lots: Gingerbread Cookies, next lot 4 Jan, which can go to stores until its last ship date, Sun 13 Dec' 'd["lot"]["expirationDate"] == "2027-01-04" and d["lot"]["lastShipDate"] == "2026-12-13"'
expect 'Pick plan for 150 uses three lots and skips one with 21 days left' 'len(d["plan"]) == 3 and any(s["expirationDate"] == "2027-01-01" and s["daysLeft"] == 21 and "21 days" in s["reason"] for s in d["skipped"])'
call GET  'lots/next?item=PART004&qty=500'
expect 'For 500: 267 short, and the open orders due that day (390 units) cover it: no new order' 'd["shortfall"] == 267 and sum(a["quantity"] for a in d["arrivals"] if not a["daysOverdue"]) == 390'
call GET  humidity                                                                # 7
expect 'Weather: the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00' 'd["spells"][0]["start"] == "2026-12-15T03:00" and d["spells"][0]["end"] == "2026-12-16T03:00"'
call POST zones/readings '{"zone":"CANDY","time":"2026-12-11T07:00","humidity":40,"source":"meter"}'
call GET  board
expect 'Step 7: the damp-air card still leads with "Worst case 94%", adds "Measured: candy aisle 40%", due before Tue 15 Dec, 03:00' \
  '(board("damp")["figure"]["qualifier"], board("damp")["figure"]["value"]) == ("Worst case", "94%") and board("damp")["why"].startswith("Measured: candy aisle 40%") and board("damp")["by"] == "before Tue 15 Dec, 03:00" and board("damp")["when"].startswith("Do it before Tue 15 Dec, 03:00.")' walked
call GET  zones
expect 'Step 7: Weather checks the estimate against the reading: 40% read, 39% estimated' \
  'd["check"]["text"] == "Estimate check, 1 hour: your readings 40%, the estimate 39%, 1 point low."' walked
call GET  kpis                                                                    # 8
expect 'Dashboard: 64,569 can'"'"'t reach stores in time, 52.6% of stock; 82 late store orders; 1,989 of 2,455 PO lines (81.0%)' \
  '(lambda k: k["StockExpiringRate"]["raw"] == 64569 and k["StockExpiringRate"]["value"] == 52.6 and k["LateStoreOrders"]["value"] == 82 and (k["SupplierOTIF"]["raw"], k["SupplierOTIF"]["base"], k["SupplierOTIF"]["value"]) == (1989, 2455, "81.0"))({x["name"]: x for x in d["kpis"]})'
hours=$(damp_hours)
case " $hours" in *" 2026-12-15:21 2026-12-16:4 "*) echo "  ok  Dashboard: damp hours 21 on 15 Dec, 4 on 16 Dec" ;;
  *) echo "  FAIL README says: damp hours 21 on 15 Dec, 4 on 16 Dec; the dashboard has: $hours" >&2; exit 1 ;; esac
# On walked data step 7's reading can end the readings' spell from before; the dashboard's
# damp hours follow at the next damp-air check (the own-dataset check below, or the hourly one).
if [ "$FRESH" = 1 ]; then agree; else echo "  -   Dashboard and Weather agree on damp hours by day (checked after the own-dataset check below)"; fi

echo "== The four tasks"
call GET  kpis
expect 'Task 1: SupplierOTIF 81.0' 'next(k for k in d["kpis"] if k["name"] == "SupplierOTIF")["value"] == "81.0"'
call GET  'lots/next?item=PART004&qty=150'
call POST humidity/check
expect 'Task 3: "issuesRaised":0, "dampIssuesOpen":1' 'd["issuesRaised"] == 0 and d["dampIssuesOpen"] == 1' walked

echo "== Own dataset"
call POST zones/readings '[{"zone":"CANDY","time":"2026-12-11T05:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T06:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T07:00","humidity":72}]'
sensor_file
check_after_readings
echo "== Extra, not in the README: Done on the Expiring soon card, as in Sam's morning"
call GET board >/dev/null
for uid in $(python3 -c 'import json,sys; print(" ".join(u for a in json.load(open(sys.argv[1]))["actionItems"] if a["kind"] == "expiring" for u in a.get("uids") or []))' "$OUT"); do
  call POST "issues/$uid/done" '{"note":""}' >/dev/null
done
echo "ok   Done on the Expiring soon card"
echo "== walk done: the data is now as a reviewer leaves it (./setup.sh --reset, then ./setup.sh, starts over)"

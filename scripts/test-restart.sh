#!/usr/bin/env bash
# Crash check: a call Sam logged is still there after an unclean stop.
#   1 logs the README walk's step 4 call (Prairie Crunch Snacks: PO 9c2e279b, new date Thu
#     17 Dec), as a reviewer does in the walk;
#   2 kills the SCO container (docker kill: no clean shutdown, as in a crash or power cut);
#   3 starts it again with ./setup.sh --start, where IRIS replays its journal;
#   4 checks that SCO still holds the call (its issue) and the PO's new date.
# It needs a running install (./setup.sh). Run alone, it takes about a minute.
set -euo pipefail
cd "$(dirname "$0")/.."
PACKLINE_USER=sam PACKLINE_PASSWORD=packline-demo
[ -f packline.env ] && . ./packline.env
BASE=http://localhost:${PACKLINE_WEB_PORT:-52773}
PO=9c2e279b-358d-4d10-88ce-0f309e8a6ee4 DATE=2026-12-17
docker compose ps --status running 2>/dev/null | grep sco >/dev/null || { echo "SCO is not running: ./setup.sh first" >&2; exit 1; }

sql() {
  docker compose exec -T sco iris session IRIS -U SC <<OS | tr -d '\r' | grep '^got ' | cut -d' ' -f2-
set n = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Issue WHERE uid = ?", "$1") do n.%Next()
set d = ##class(%SQL.Statement).%ExecDirect(, "SELECT committedDeliveryDate AS d FROM SC_Data.PurchaseOrder WHERE uid = ?", "$PO") do d.%Next()
write "got ", n.n, " ", \$piece(d.d, " "), !
halt
OS
}

echo "== 1 log a call"
reply=$(curl -s -u "$PACKLINE_USER:$PACKLINE_PASSWORD" -H 'Content-Type: application/json' \
  -d "{\"ref\":\"$PO\",\"date\":\"$DATE\"}" "$BASE/packline/suppliers/SUP-0005/call")
# The call's own SCO issue: "call" in the reply, or its uid once every order has an answer.
call=$(python3 -c 'import json,sys; r=json.load(sys.stdin); print(r.get("call") or (r.get("uid", "") if r.get("uid", "").startswith("CALL-") else ""))' <<<"$reply")
[ -n "$call" ] || { echo "FAIL: the call was not logged: $reply" >&2; exit 1; }
echo "logged $call; SCO now: $(sql "$call")"

echo "== 2 docker kill (no clean shutdown)"
# Journalling must be on (state 0), and the journal buffer is written out first, so the
# check is about recovery, not about the last second before a crash.
state=$(docker compose exec -T sco iris session IRIS -U %SYS <<'OS' | tr -d '\r' | grep '^state ' | cut -d' ' -f2
write "state ", ##class(%SYS.Journal.System).GetState(), ! do ##class(%SYS.Journal.System).Sync()
halt
OS
)
[ "$state" = 0 ] || { echo "FAIL: IRIS's journal is not on (state '$state')" >&2; exit 1; }
docker kill -s KILL "$(docker compose ps -q sco)" >/dev/null

echo "== 3 ./setup.sh --start"
./setup.sh --start 2>&1 | tail -1

echo "== 4 the call is still in SCO"
# IRIS can still be finishing its start-up (a session is refused for a few seconds): ask
# again for up to a minute before calling it a failure.
got=""
for _ in $(seq 30); do got=$(sql "$call" || true); [ -n "$got" ] && break; sleep 2; done
[ "$got" = "1 $DATE" ] || { echo "FAIL: after the restart SCO has '$got', expected '1 $DATE' (the call's issue, the PO's date)" >&2; exit 1; }
docker compose logs --no-log-prefix sco 2>/dev/null | grep -E "No open transactions|rolled back" | tail -1 | sed 's/^[^]]*] /IRIS: /' || true
echo "restart check passed: the call $call and PO ${PO:0:8}'s date $DATE survived docker kill"

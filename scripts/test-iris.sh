#!/usr/bin/env bash
# Runs the ObjectScript unit tests in tests/iris inside the running SCO container.
# The tests run under Packline.TestManager, which reads only log lines written while each test ran.
# The result page's link is printed as localhost (the port the gateway publishes), not
# the container's own address, which the host cannot open. A new journal file at the end
# lets IRIS compress the one the tests filled, so repeated runs keep the disk use small.
#
# The tests run beside the reviewer's own data, so this script also checks the tests: it
# notes every SCO issue (status, how it was closed), the production's errors and warnings
# (the Weather page's "Hourly check" counter) and the workflow runs that failed, before
# and after the run. Any difference is a test that touched live data, and fails the run.
#
# A test deletes its own issues so that SCO never runs an analysis on one that is gone
# (Packline.Test.Case DeleteIssue): such a run would be retried every 3 s, two production
# errors each time. The run fails if any is left (orphans, below).
#
# Packline.TestManager runs them: IRIS's own manager, except that a test fails for a "fatal"
# line written to messages.log while it ran, not for one already there (IRIS logs two at every
# start, about an expired certificate, so after ./setup.sh --stop/--start every test failed).
#
# Exits 0 only when the manager reports "All PASSED" and the live data is as it was.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG=$(mktemp); BEFORE=$(mktemp); AFTER=$(mktemp); trap 'rm -f "$LOG" "$BEFORE" "$AFTER"' EXIT

# What a reviewer did last may still be on its way when the tests start: a sensor file waiting
# in /external/readings-in (read every 5 s), messages in the production's queues, readings
# whose damp-air issue the next hourly check raises, and SCO's own analysis of a new issue
# (its minute task queues one for each open issue with a process and none yet; the queue
# service runs one every 3 s). If the tests start first, they meet that work half-done: a
# settings test re-runs the check and raises the reviewer's issue. So, before the snapshot:
# wait for the inbox and the queues to empty, run the check the hourly service runs
# (Packline.Humidity.Check: it raises what the reviewer's readings already call for), then
# wait for SCO's analyses to be queued and to settle (up to 90 s each). An issue in
# "workflow" counts as open, as the Issues page shows it.
settle() {
  docker compose exec -T sco iris session IRIS -B -U SC <<'OS' >/dev/null
set end = $zh + 90
for { set busy = ($zsearch("/external/readings-in/*.csv") '= ""), q = ##class(%ResultSet).%New("Ens.Queue:Enumerate") do q.Execute() while q.Next() { set:q.Get("Count") busy = 1 } quit:'busy||($zh > end)  hang 1 }
do ##class(Packline.Humidity).Check()
set end = $zh + 90
for { set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Issue i WHERE i.status <> 'closed' AND i.processName IS NOT NULL AND i.processName <> '' AND NOT EXISTS (SELECT 1 FROM SC_Core_Data_Internal.IssueAnalysis a WHERE a.issueId = i.ID)") quit:'(rs.%Next() && rs.n)||($zh > end)  hang 1 }
set end = $zh + 90
for { set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis WHERE status IN ('created', 'in progress', 'running custom bp')") quit:'(rs.%Next() && rs.n)||($zh > end)  hang 1 }
halt
OS
}

# SCO analysis runs whose issue is gone. SCO's queue service retries a queued one every 3 s,
# two production errors a try; the tests must leave none.
orphans() {
  docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep '^orphan ' | awk '{print $2}'
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis a WHERE NOT EXISTS (SELECT 1 FROM SC_Data.Issue i WHERE i.ID = a.issueId)")
do rs.%Next() write "orphan ", rs.n, !
halt
OS
}

# What a reviewer sees: each issue's state, the error counter, failed workflow runs, and the
# settings the pages follow (a test sets its own in its process only: Packline.Today.Setting).
snapshot() {
  docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep '^live ' | sort
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, status, resolutionType, severity, closeTime FROM SC_Data.Issue")
while rs.%Next() { write "live issue ", rs.uid, " ", $select(rs.status = "workflow": "open", 1: rs.status), " ", rs.resolutionType, " ", rs.severity, " ", rs.closeTime, ! }
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM Ens_Util.Log WHERE Type IN (2, 3)")
do rs.%Next() write "live production errors and warnings ", rs.n, !
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM Ens.MessageHeader WHERE IsError = 1")
do rs.%Next() write "live failed production messages ", rs.n, !
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis WHERE status = 'failed'")
do rs.%Next() write "live failed workflow runs ", rs.n, !
for g = "AsOf", "Day21Ships", "BasketNearDated", "Dehumidifier", "OutdoorIssue", "HumidityThreshold", "SetPointC" { write "live setting ", g, " ", $get(^Packline(g)), ! }
halt
OS
}

# Every IRIS terminal session here is an emergency one (iris session -B, run as the instance's
# owner inside the container): it needs none of the 8 connections SCO Community Edition's
# licence allows, so signed-in browsers never hold the tests up. If all 8 are in use, the few
# checks that need one more connection (a dashboard page, a production update restarting a job)
# report themselves as skipped and say why; everything else runs.

# The tests' own sessions come from the SCO container's address (user@address in IRIS's
# licence list); after the run none may be left open.
own_sessions() {
  docker compose exec -T sco iris session IRIS -B -U %SYS <<'OS' | tr -d '\r' | grep '^own ' | awk '{print $2}'
set ip = $System.INetInfo.HostNameToAddr($System.INetInfo.LocalHostName()), n = 0
set rs = ##class(%ResultSet).%New("%SYSTEM.License:ConnectionList") do rs.Execute()
while rs.Next() { set:$piece(rs.GetData(1), "@", 2) = ip n = n + rs.GetData(3) }
write "own ", n, !
halt
OS
}

settle
# A supplier call's close may still run in the background (Packline.Actions.DoneSoon): it ends first.
printf 'if ##class(Packline.Actions).Settle()\nhalt\n' | docker compose exec -T sco iris session IRIS -B -U SC >/dev/null
snapshot > "$BEFORE"
# Packline runs from a copy in a Docker volume (setup.sh): the tests are copied in afresh, so
# the run uses this folder's tests as they are now.
docker compose exec -T -u root sco sh -c 'rm -rf /opt/packline/tests/iris && mkdir -p /opt/packline/tests'
docker compose cp tests/iris sco:/opt/packline/tests/iris >/dev/null
docker compose exec -T -u root sco chmod -R a+rX /opt/packline/tests
docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | sed -E "s#https?://[0-9.]+:[0-9]+/#http://localhost:${PACKLINE_WEB_PORT:-52773}/#g" | tee "$LOG"
set ^UnitTestRoot = "/opt/packline/tests/iris"
do $system.OBJ.Load("/opt/packline/src/cls/Packline/TestManager.cls", "ck-d")
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(ID) AS m FROM SC_Core_Data_Internal.IssueAnalysis"), firstRun = $select(rs.%Next(): +rs.m, 1: 0)
do ##class(Packline.TestManager).RunTest(, "/nodelete")
hang 5 do ##class(Packline.Test.Case).SettleWorkflows(firstRun)
do ##class(%SYS.Journal.System).RollToNextFile()
halt
OS
snapshot > "$AFTER"

grep -q "All PASSED" "$LOG" || { echo "ObjectScript tests FAILED" >&2; exit 1; }
skipped=$(grep -c 'TestSkipped:.*(skipped)' "$LOG" || true)
left=$(own_sessions)
orphan=$(orphans)
[ "${orphan:-0}" = 0 ] || { echo "The tests left $orphan SCO analysis run(s) whose issue is gone (SCO's queue retries each every 3 s, logging production errors)" >&2; exit 1; }
[ "${left:-0}" = 0 ] || { echo "The tests left $left web connection(s) open (each test must end the sessions it opens)" >&2; exit 1; }
if ! diff -u "$BEFORE" "$AFTER" > "$LOG"; then
  echo "The tests changed live data (before -> after):" >&2
  grep '^[-+]live' "$LOG" >&2
  exit 1
fi
[ "$skipped" = 0 ] || echo "Skipped $skipped check(s), each saying why above: all 8 connections Community Edition allows were in use."
# The same counts as For IT and GET /packline/production/errors (the last 7 days,
# Packline.ProductionErrors.Json), so the two never seem to disagree; entries older than that
# (SCO's image ships one warning, logged 1 Oct, before Packline is installed) are said apart.
read -r recent failed older early < <(docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep '^week ' | cut -d' ' -f2-
set o = ##class(%DynamicObject).%FromJSON(##class(Packline.ProductionErrors).Json(7))
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM Ens_Util.Log WHERE Type IN (2, 3)")
do rs.%Next() set all = rs.n
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MIN(TimeLogged) AS t FROM Ens_Util.Log WHERE ConfigName %STARTSWITH 'Packline'")
do rs.%Next() set since = rs.t
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM Ens_Util.Log WHERE Type IN (2, 3) AND TimeLogged < ?", since)
do rs.%Next() set early = rs.n
write "week ", o.errors + o.warnings, " ", o.erroredMessages, " ", all - o.errors - o.warnings, " ", early, !
halt
OS
)
note=""
if [ "${older:-0}" != 0 ]; then
  [ "$older" = 1 ] && what="1 older entry" || what="$older older entries"
  if [ "${early:-0}" = "$older" ]; then note="; $what came with SCO's image, logged before Packline was installed"
  else note="; $what, over 7 days old"; fi
fi
echo "Live data untouched: $(grep -c '^live issue' "$AFTER") SCO issues as they were. In the last 7 days, as For IT counts them: ${recent:-?} production errors and warnings, ${failed:-?} failed messages$note. No new ones."

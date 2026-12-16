#!/usr/bin/env bash
# Runs the ObjectScript unit tests in tests/iris inside the running SCO container.
# With the TestCoverage package installed in namespace SC, the run also records line
# coverage of the Packline classes; without it, the plain %UnitTest manager runs.
# The result page's link is printed as localhost (the port the gateway publishes), not
# the container's own address, which the host cannot open. A new journal file at the end
# lets IRIS compress the one the tests filled, so repeated runs keep the disk use small.
#
# The tests run beside the reviewer's own data, so this script also checks the tests: it
# notes every SCO issue (status, how it was closed), the production's errors and warnings
# (the Weather page's "Hourly check" counter) and the workflow runs that failed, before
# and after the run. Any difference is a test that touched live data, and fails the run.
#
# A workflow run SCO starts late for an issue a test has already deleted is the tests' own and
# is removed at the end (Packline.Test.Case SettleWorkflows); runs of live issues are not.
#
# Exits 0 only when the manager reports "All PASSED" and the live data is as it was.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG=$(mktemp); BEFORE=$(mktemp); AFTER=$(mktemp); trap 'rm -f "$LOG" "$BEFORE" "$AFTER"' EXIT

# What a reviewer sees: each issue's state, the error counter, failed workflow runs.
snapshot() {
  docker compose exec -T sco iris session IRIS -U SC <<'OS' | tr -d '\r' | grep '^live ' | sort
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, status, resolutionType, severity, closeTime FROM SC_Data.Issue")
while rs.%Next() { write "live issue ", rs.uid, " ", rs.status, " ", rs.resolutionType, " ", rs.severity, " ", rs.closeTime, ! }
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM Ens_Util.Log WHERE Type IN (2, 3)")
do rs.%Next() write "live production errors and warnings ", rs.n, !
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis WHERE status = 'failed'")
do rs.%Next() write "live failed workflow runs ", rs.n, !
halt
OS
}

# Web connections: SCO Community Edition serves at most 8 at once (its licence key), and
# every signed-in browser holds 1 (Packline's page and the IRIS BI dashboard share one
# session, Packline.Setup COOKIEPATH) until it signs out or sits idle for 15 minutes. The
# tests need up to 3 of their own (this terminal, then sign-ins through the web gateway), so
# a run that starts with too few free waits for them, at most 16 minutes (a browser's idle
# timeout, and a minute more), instead of failing with HTTP 503. Prints "<in use> <limit>".
connections() {
  docker compose exec -T sco iris session IRIS -U %SYS <<'OS' 2>&1 | tr -d '\r' | grep -E '^conn |LICENSE LIMIT' || true
write "conn ", $System.License.InstanceConnections(), " ", $System.License.KeyEnforcedUnits(), !
halt
OS
}
# The tests' own sessions come from the SCO container's address (user@address in IRIS's
# licence list); after the run none may be left open.
own_sessions() {
  docker compose exec -T sco iris session IRIS -U %SYS <<'OS' | tr -d '\r' | grep '^own ' | awk '{print $2}'
set ip = $System.INetInfo.HostNameToAddr($System.INetInfo.LocalHostName()), n = 0
set rs = ##class(%ResultSet).%New("%SYSTEM.License:ConnectionList") do rs.Execute()
while rs.Next() { set:$piece(rs.GetData(1), "@", 2) = ip n = n + rs.GetData(3) }
write "own ", n, !
halt
OS
}
waited=0
while :; do
  read -r _ used limit <<<"$(connections | sed 's/.*LICENSE LIMIT.*/conn 8 8/' | head -1)" || true
  used=${used:-0} limit=${limit:-8}
  [ $((limit - used)) -ge 3 ] && break
  if [ "$waited" = 0 ]; then
    echo "Waiting for web connections: $used of the $limit that SCO Community Edition allows are in use."
    echo "Each signed-in browser holds 1 until it signs out or is idle for 15 minutes."
    echo "Waiting at most 16 minutes. Sign out of Packline in your browser to go on now."
  fi
  [ "$waited" -ge 960 ] && { echo "ObjectScript tests not run: still $used of $limit web connections in use after 16 minutes" >&2; exit 1; }
  sleep 20; waited=$((waited + 20))
done

snapshot > "$BEFORE"
# Packline runs from a copy in a Docker volume (setup.sh): the tests are copied in afresh, so
# the run uses this folder's tests as they are now.
docker compose exec -T -u root sco sh -c 'rm -rf /opt/packline/tests/iris && mkdir -p /opt/packline/tests'
docker compose cp tests/iris sco:/opt/packline/tests/iris >/dev/null
docker compose exec -T -u root sco chmod -R a+rX /opt/packline/tests
docker compose exec -T sco iris session IRIS -U SC <<'OS' | sed -E "s#https?://[0-9.]+:[0-9]+/#http://localhost:${PACKLINE_WEB_PORT:-52773}/#g" | tee "$LOG"
set ^UnitTestRoot = "/opt/packline/tests/iris"
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(ID) AS m FROM SC_Core_Data_Internal.IssueAnalysis"), firstRun = $select(rs.%Next(): +rs.m, 1: 0)
if ##class(%Dictionary.CompiledClass).%ExistsId("TestCoverage.Manager") { set p("CoverageClasses") = $listbuild("Packline.Lots","Packline.API","Packline.Loader","Packline.Humidity","Packline.Actions","Packline.SCO","Packline.Workflow","Packline.WeatherIntegration","Packline.Today","Packline.Zones","Packline.ProductionErrors") do ##class(TestCoverage.Manager).RunTest(, "/nodelete", .p) } else { do ##class(%UnitTest.Manager).RunTest(, "/nodelete") }
hang 5 do ##class(Packline.Test.Case).SettleWorkflows(firstRun)
do ##class(%SYS.Journal.System).RollToNextFile()
halt
OS
snapshot > "$AFTER"

grep -q "All PASSED" "$LOG" || { echo "ObjectScript tests FAILED" >&2; exit 1; }
left=$(own_sessions)
[ "${left:-0}" = 0 ] || { echo "The tests left $left web connection(s) open (each test must end the sessions it opens)" >&2; exit 1; }
if ! diff -u "$BEFORE" "$AFTER" > "$LOG"; then
  echo "The tests changed live data (before -> after):" >&2
  grep '^[-+]live' "$LOG" >&2
  exit 1
fi
echo "Live data untouched: $(grep -c '^live issue' "$AFTER") SCO issues as they were; $(grep 'errors and warnings' "$AFTER" | awk '{print $NF}') production errors and warnings, as before"

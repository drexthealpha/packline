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

snapshot > "$BEFORE"
# Packline runs from a copy in a Docker volume (setup.sh): the tests are copied in afresh, so
# the run uses this folder's tests as they are now.
docker compose exec -T -u root sco sh -c 'rm -rf /opt/packline/tests/iris && mkdir -p /opt/packline/tests'
docker compose cp tests/iris sco:/opt/packline/tests/iris >/dev/null
docker compose exec -T -u root sco chmod -R a+rX /opt/packline/tests
docker compose exec -T sco iris session IRIS -U SC <<'OS' | sed -E "s#https?://[0-9.]+:[0-9]+/#http://localhost:${PACKLINE_WEB_PORT:-52773}/#g" | tee "$LOG"
set ^UnitTestRoot = "/opt/packline/tests/iris"
if ##class(%Dictionary.CompiledClass).%ExistsId("TestCoverage.Manager") { set p("CoverageClasses") = $listbuild("Packline.Lots","Packline.API","Packline.Loader","Packline.Humidity","Packline.Actions","Packline.SCO","Packline.Workflow","Packline.WeatherIntegration","Packline.Today","Packline.Zones","Packline.ProductionErrors") do ##class(TestCoverage.Manager).RunTest(, "/nodelete", .p) } else { do ##class(%UnitTest.Manager).RunTest(, "/nodelete") }
do ##class(%SYS.Journal.System).RollToNextFile()
halt
OS
snapshot > "$AFTER"

grep -q "All PASSED" "$LOG" || { echo "ObjectScript tests FAILED" >&2; exit 1; }
if ! diff -u "$BEFORE" "$AFTER" > "$LOG"; then
  echo "The tests changed live data (before -> after):" >&2
  grep '^[-+]live' "$LOG" >&2
  exit 1
fi
echo "Live data untouched: $(grep -c '^live issue' "$AFTER") SCO issues as they were; $(grep 'errors and warnings' "$AFTER" | awk '{print $NF}') production errors and warnings, as before"

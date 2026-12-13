#!/usr/bin/env bash
# Runs the ObjectScript unit tests in tests/iris inside the running SCO container.
# With the TestCoverage package installed in namespace SC, the run also records line
# coverage of the Packline classes; without it, the plain %UnitTest manager runs.
# The result page's link is printed as localhost (the port the gateway publishes), not
# the container's own address, which the host cannot open. A new journal file at the end
# lets IRIS compress the one the tests filled, so repeated runs keep the disk use small.
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T sco iris session IRIS -U SC <<'OS' | sed -E 's#https?://[0-9.]+:[0-9]+/#http://localhost:52773/#g'
set ^UnitTestRoot = "/opt/packline/tests/iris"
if ##class(%Dictionary.CompiledClass).%ExistsId("TestCoverage.Manager") { set p("CoverageClasses") = $listbuild("Packline.Lots","Packline.API","Packline.Loader","Packline.Humidity","Packline.Actions","Packline.SCO","Packline.Workflow","Packline.WeatherUpload","Packline.Zones","Packline.ProductionErrors") do ##class(TestCoverage.Manager).RunTest(, "/nodelete", .p) } else { do ##class(%UnitTest.Manager).RunTest(, "/nodelete") }
do ##class(%SYS.Journal.System).RollToNextFile()
halt
OS

#!/usr/bin/env bash
# Runs the ObjectScript unit tests in tests/iris inside the running SCO container.
# With the TestCoverage package installed in namespace SC, the run also records line
# coverage of the Packline classes; without it, the plain %UnitTest manager runs.
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T sco iris session IRIS -U SC <<'OS'
set ^UnitTestRoot = "/opt/packline/tests/iris"
if ##class(%Dictionary.CompiledClass).%ExistsId("TestCoverage.Manager") { set p("CoverageClasses") = $listbuild("Packline.Lots","Packline.API","Packline.Loader","Packline.Humidity","Packline.Actions","Packline.SCO") do ##class(TestCoverage.Manager).RunTest(, "/nodelete", .p) } else { do ##class(%UnitTest.Manager).RunTest(, "/nodelete") }
halt
OS

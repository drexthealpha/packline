#!/usr/bin/env bash
# The production errors a run of the tests leaves behind, the number the For IT page and
# GET /packline/production/errors count (SCO's event log, Ens_Util.Log, errors and warnings,
# and failed messages in the production's message trace, Ens.MessageHeader IsError).
#   scripts/production-errors.sh mark    note how many there are now (in .production-errors)
#   scripts/production-errors.sh check   wait until SCO's issue analyses have settled (up to
#                                        90 s), then fail if there are more than at "mark",
#                                        listing the new ones
# CI and FULL=1 scripts/test-all.sh run "mark" before the tests and "check" after them: a test
# that leaves SCO something to retry (an analysis queued for an issue the test deleted, say)
# fails the run, even when its errors come after the test itself has finished.
set -euo pipefail
cd "$(dirname "$0")/.."
MARK=.production-errors

count() {
  docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep '^count ' | awk '{print $2, $3}'
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(ID) AS m FROM Ens_Util.Log")
do rs.%Next() set l = +rs.m
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(ID) AS m FROM Ens.MessageHeader")
do rs.%Next() write "count ", l, " ", +rs.m, !
halt
OS
}

case "${1:-}" in
  mark)
    count > "$MARK"
    read -r l m < "$MARK"
    echo "Production log noted at entry $l, message $m" ;;
  check)
    [ -s "$MARK" ] || { echo "Run scripts/production-errors.sh mark before the tests" >&2; exit 2; }
    read -r since msgs < "$MARK"
    msgs=${msgs:-999999999999}
    out=$(docker compose exec -T sco iris session IRIS -B -U SC <<OS | tr -d '\r' | grep '^new ' || true
set end = \$zh + 90
for { set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis WHERE status IN ('created', 'in progress', 'running custom bp')") quit:'(rs.%Next() && rs.n)||(\$zh > end)  hang 1 }
hang 6
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TimeLogged, ConfigName, SUBSTRING(Text, 1, 200) AS t FROM Ens_Util.Log WHERE ID > ? AND Type IN (2, 3) ORDER BY ID", $since)
while rs.%Next() { write "new ", rs.TimeLogged, " | ", rs.ConfigName, " | ", \$translate(rs.t, \$char(10, 13), "  "), ! }
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TimeCreated, SourceConfigName AS s, TargetConfigName AS t FROM Ens.MessageHeader WHERE ID > ? AND IsError = 1 ORDER BY ID", $msgs)
while rs.%Next() { write "new ", rs.TimeCreated, " | failed message ", rs.s, " -> ", rs.t, ! }
halt
OS
)
    rm -f "$MARK"
    if [ -n "$out" ]; then
      echo "The tests left $(printf '%s\n' "$out" | wc -l) new production error(s), warning(s) or failed message(s):" >&2
      printf '%s\n' "$out" | sed 's/^new /  /' | head -20 >&2
      exit 1
    fi
    echo "No new production errors, warnings or failed messages since the mark" ;;
  *) echo "Usage: scripts/production-errors.sh mark|check" >&2; exit 2 ;;
esac

#!/usr/bin/env bash
# SCO bug: two runs of SCO's KPI task (SC.Core.Tasks.UpdateKPIIssue) at the same time close open
# KPI issues whose objects are still in the KPI, as resolutionType "noLongerValid", and SCO keeps
# them closed. Run from the Packline folder with the stack up (./setup.sh). It changes SCO
# issues: run ./setup.sh --fresh afterwards to get the walk's data back.
set -euo pipefail
cd "$(dirname "$0")/../.."
sql() { printf '%s\nquit\n' "$1" | docker compose exec -T sco iris sql IRIS -U SC 2>/dev/null | grep -oE '^\| *[0-9]+ *\|' | tr -dc '0-9\n' | head -1; }
OPEN="SELECT COUNT(*) FROM SC_Data.Issue WHERE triggerType = 'KPI' AND status <> 'closed' AND %EXACT(triggerObjectId) IN ('StockExpiringRate', 'StockPackFirst')"
GONE="SELECT COUNT(*) FROM SC_Data.Issue WHERE triggerType = 'KPI' AND status = 'closed' AND resolutionType = 'noLongerValid' AND %EXACT(triggerObjectId) IN ('StockExpiringRate', 'StockPackFirst')"
run='do ##class(SC.Core.Tasks.UpdateKPIIssue).%New().OnTask()'
echo "One run first, so the issues match the KPIs:"
printf '%s\nhalt\n' "$run" | docker compose exec -T sco iris session IRIS -U SC >/dev/null
before=$(sql "$OPEN"); closed0=$(sql "$GONE")
echo "  open lot issues: $before, closed as noLongerValid: $closed0"
echo "Nothing in the data changes. Two runs at the same time:"
printf '%s\nhalt\n' "$run" | docker compose exec -T sco iris session IRIS -U SC >/dev/null &
printf '%s\nhalt\n' "$run" | docker compose exec -T sco iris session IRIS -U SC >/dev/null &
wait
after=$(sql "$OPEN"); closed1=$(sql "$GONE")
echo "  open lot issues: $after, closed as noLongerValid: $closed1"
echo "One more run on its own (SCO does not open them again):"
printf '%s\nhalt\n' "$run" | docker compose exec -T sco iris session IRIS -U SC >/dev/null
echo "  open lot issues: $(sql "$OPEN")"
if [ "$after" -lt "$before" ]; then echo "BUG: $((before - after)) open issues were closed though their lots are still in the KPI."; else echo "Not seen this time (it depends on timing): run it again."; fi

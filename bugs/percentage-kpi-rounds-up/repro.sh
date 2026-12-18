#!/usr/bin/env bash
# SCO bug: a Business KPI of valueType "percentage" reports its value rounded UP to a whole
# number: 1,989 of 2,455 PO lines (81.02%) is reported as 82, not 81. Run from the Packline
# folder with the stack up (./setup.sh). It adds one KPI definition, ReproPctRound, to SCO.
set -euo pipefail
cd "$(dirname "$0")/../.."
auth="superuser:$(cat .admin-password)"
api="http://localhost:${PACKLINE_WEB_PORT:-52773}/api/SC/scbi/v1/kpi"
curl -s -o /dev/null -u "$auth" -H 'Content-Type: application/json' -X POST "$api/definitions" --data @- <<'JSON'
{"name":"ReproPctRound","label":"Repro: percentage rounding","description":"Share of due PO lines on time in full, as a percentage KPI","type":"DeepSee","baseObject":"PurchaseOrderLine","status":"Active","watchingThreshold":90,"warningThreshold":80,"issueKpi":false,
 "deepseeKpiSpec":{"namespace":"SC","cube":"PacklineSupplierOTIF","kpiMeasure":"%COUNT","valueType":"percentage","kpiConditions":["[due].[H1].[flag].&[Yes]","[otif].[H1].[flag].&[Yes]"],"baseConditions":["[due].[H1].[flag].&[Yes]"]}}
JSON
sleep 2
answer=$(curl -s -u "$auth" "$api/values/ReproPctRound")
echo "SCO answers: $answer"
python3 - "$answer" <<'PY'
import json, sys
v = json.loads(sys.argv[1])["values"][0]
raw, base = v["details"]["rawValue"], v["details"]["baseValue"]
share = 100 * raw / base
print(f"raw {raw} / base {base} = {share:.2f}%; nearest whole number {round(share)}; SCO says {v['value']}")
print("BUG: rounded up" if v["value"] > round(share) else "Not seen")
PY

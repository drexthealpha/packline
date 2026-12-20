#!/usr/bin/env bash
# SCO bug: the KPI values API returns the value of a KPI whose kpiMeasure is a calculated
# member as a JSON string ("81.0", "59.4"); a KPI on a stored measure returns a number (466).
# Run from the Packline folder with the stack up (./setup.sh). It only reads.
set -euo pipefail
cd "$(dirname "$0")/../.."
auth="superuser:$(cat .admin-password)"
api="http://localhost:${PACKLINE_WEB_PORT:-52773}/api/SC/scbi/v1/kpi"
calc=$(curl -s -u "$auth" "$api/values/SupplierOTIF?expandDimension=supplier")
stored=$(curl -s -u "$auth" "$api/values/LatePOLines")
echo "Calculated member (SupplierOTIF, measure otifPct): $calc"
echo "Stored measure (LatePOLines, measure %COUNT):     $stored"
python3 - "$calc" "$stored" <<'PY'
import json, sys
calc = json.loads(sys.argv[1])["values"]
stored = json.loads(sys.argv[2])["values"]
texts = [v for v in calc if isinstance(v["value"], str)]
print(f"calculated member: {len(texts)} of {len(calc)} values are JSON strings; stored measure: value is {type(stored[0]['value']).__name__}")
print("BUG: numbers returned as text" if texts and not isinstance(stored[0]["value"], str) else "Not seen")
PY

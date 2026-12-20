# The KPI values API returns a calculated member's value as text, not as a number

**Product:** InterSystems Supply Chain Orchestrator Community Edition 2026.1-1.7.3.

**What happens:** for a DeepSee Business KPI whose `kpiMeasure` is a calculated member of
its cube, `GET /api/SC/scbi/v1/kpi/values/{kpiName}` answers every value as a JSON string:
`"value":"81.0"`, and with `expandDimension` `"value":"86.1"`, `"value":"59.4"`. A KPI on
a stored measure answers a number on the same API (`"value":466`). A client that reads the
values as numbers (sorting, sums, Power BI, comparison with the KPI's thresholds) gets text.

**Expected:** a number, as for every other KPI: `"value":81.0`, `"value":86.1`.

**Steps to reproduce** (`repro.sh` in this folder does them; it only reads):
1. Install Packline (`./setup.sh`). Its KPI SupplierOTIF reads the calculated member
   `otifPct` (`ROUND([Measures].[otifShare],1)`) of the cube PacklineSupplierOTIF; its KPI
   LatePOLines reads the stored measure `%COUNT`.
2. GET `/api/SC/scbi/v1/kpi/values/SupplierOTIF?expandDimension=supplier`.
3. GET `/api/SC/scbi/v1/kpi/values/LatePOLines`.

**Result, 20 Dec 2026:** step 2 answers six values, all strings
(`{"label":"Prairie Crunch Snacks","value":"59.4"}`); step 3 answers `{"value":466}`.
IRIS BI hands a calculated member's cell to the caller as a string; SCO puts it into the
JSON as it is, without turning it into a number.

**How Packline works around it:** the Power BI report converts the value to a number in its
query (`bi/powerbi/Packline.SemanticModel/definition/tables/KPIs.tmdl`).

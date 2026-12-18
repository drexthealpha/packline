# A percentage Business KPI is rounded up, not to the nearest whole number

**Product:** InterSystems Supply Chain Orchestrator Community Edition 2026.1-1.7.3.

**What happens:** a Business KPI with `"valueType": "percentage"` reports its value as a
whole number rounded **up**: 1,989 of 2,455 PO lines on time in full is 81.02%, and SCO's
KPI API answers `"value": 82` (`details.rawValue` 1989, `details.baseValue` 2455).

**Expected:** 81 (nearest whole number), or the share to one decimal, 81.0.

**Steps to reproduce** (`repro.sh` in this folder does them):
1. Install Packline (`./setup.sh`); it builds the cube PacklineSupplierOTIF.
2. POST the KPI definition in `repro.sh` to `/api/SC/scbi/v1/kpi/definitions`: valueType
   percentage, measure `%COUNT`, kpiConditions due and on time in full, baseConditions due.
3. GET `/api/SC/scbi/v1/kpi/values/ReproPctRound`.

**Result, 18 Dec 2026:** `{"value":82,"details":{"rawValue":1989,"baseValue":2455}}`.

**How Packline works around it:** its supplier KPI, SupplierOTIF, is a raw KPI whose measure
is the share to one decimal, so SCO reports 81.0 (`src/cls/Packline/Cube/SupplierOTIF.cls`).

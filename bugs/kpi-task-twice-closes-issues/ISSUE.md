# Two runs of SCO's KPI task at once close valid KPI issues

**Product:** InterSystems Supply Chain Orchestrator Community Edition 2026.1-1.7.3
(`containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3`).

**What happens:** when `SC.Core.Tasks.UpdateKPIIssue` runs twice at the same time (SCO's own
schedule runs it every minute, so a second run started by an application can overlap it),
SCO closes open issues of KPIs whose objects are still in the KPI, with resolutionType
`noLongerValid`. Later runs do not open them again, so the issues are lost.

**Expected:** a second run finds the same objects in the KPI and leaves their issues open.

**Steps to reproduce** (`repro.sh` in this folder does them):
1. Install Packline (`./setup.sh`). It creates two issue KPIs, StockExpiringRate and
   StockPackFirst, with one open issue per lot.
2. Run the task once: `do ##class(SC.Core.Tasks.UpdateKPIIssue).%New().OnTask()`.
3. Count open KPI issues of those two KPIs.
4. Start the same call in two IRIS sessions at the same time, change nothing in the data.
5. Count again.

**Result, 18 Dec 2026:** 64 open before; after the two runs, 10 open and 54 closed as
`noLongerValid`; a further single run left them closed.

**How Packline works around it:** its own runs take a lock, hold SCO's scheduled run off
while setup raises the issues, and open again any lot issue closed while the lot is still in
the KPI (`src/cls/Packline/LotIssues.cls`).

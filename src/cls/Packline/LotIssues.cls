/// The lot issues SCO raises itself. Two Business KPIs have issueKpi on: StockExpiringRate
/// (lots too late for stores: mark down) and StockPackFirst (lots within 30 days of expiry
/// that can still ship: pick first). SCO's KPI task (SC.Core.Tasks.UpdateKPIIssue, every
/// minute) raises one issue per lot in each KPI and closes it when the lot leaves.
/// SCO gives each such issue the KPI's own description, the same for every lot: its KPI
/// definition has no field for per-issue text. So right after SCO's task runs (setup, the
/// hourly service, a ship-rule change), Packline words each new one through SCO's issue
/// API: which item, how many units, the expiry and what to do, with the owner, the next
/// step and the lot's fields in issueData (packline.lots.kpi_issue). SCO's task keeps these
/// words on its later runs. The issues stay SCO's: raised, kept and closed by its KPI task.
Class Packline.LotIssues
{

/// Runs SCO's KPI task now (it also runs every minute on its own), one run at a time, then
/// closes any second issue it raised for one lot (Dedupe) and opens again any lot issue it
/// closed while the lot is still in its KPI (Packline.Lots.ReopenBack).
/// Two runs of SCO's task at once close open issues of lots that are still in the KPI, all
/// at one instant, as "noLongerValid" (two runs in parallel closed 48 of 54 lot issues in a
/// test), and SCO keeps such an issue closed. So Packline's own runs (setup, the hourly
/// service, a setting, "Check the forecast now") wait for each other on a lock; setup holds
/// SCO's own run (each minute) off while it builds the cubes and raises the issues
/// (Packline.Setup.HoldScoTasks); and an issue that a later overlap with SCO's own run closes
/// is opened again by the next run here (ReopenBack), at the latest the hourly one.
ClassMethod RunKpiTask() As %Status
{
    lock +^Packline("KpiTask"):120 else  quit $$$ERROR($$$GeneralError, "another run of SCO's KPI task did not finish in 2 minutes; try again")
    // SCO's own run (each minute) is held off for this one where the caller may suspend a
    // task (the hourly service, setup, the tests): two runs at once can raise one spell's or
    // lot's issue twice, after Dedupe below has looked. A caller who may not (Packline's
    // sign-in user) runs as before, and Dedupe on a later run closes such a second issue.
    set held = ..HoldSco()
    // An issue SCO's run closes ("noLongerValid", a setting changed back a moment ago) while
    // its analysis still waits in SCO's queue makes that analysis fail in the production
    // ("Issue is already closed", an error For IT counts): queued analyses run first.
    do ..AnalysesDone()
    // SCO's task prints a line as it runs: to the null device, so that it cannot end up in
    // an answer of Packline's API (POST /humidity/check, /settings).
    set io = $io, null = ##class(%Device).GetNullDevice()
    open null use null
    try { set sc = ##class(SC.Core.Tasks.UpdateKPIIssue).%New().OnTask() } catch ex { set sc = ex.AsStatus() }
    use io close null
    do:held ##class(Packline.Setup).ReleaseScoTasks()
    if $$$ISOK(sc) set sc = ##class(Packline.Lots).ReopenBack("StockExpiringRate", "TooLate")
    if $$$ISOK(sc) set sc = ##class(Packline.Lots).ReopenBack("StockPackFirst", "PackFirst")
    lock -^Packline("KpiTask")
    $$$QuitOnError(sc)
    quit ..Dedupe()
}

/// Waits (at most `seconds`) until no issue analysis waits in SCO's queue (status "created"):
/// SCO's Queue Issue Analysis service starts the queued ones every 3 s, and a run that has
/// started has its issue already. A run waiting for Sam's choice is not waited for.
ClassMethod AnalysesDone(seconds As %Integer = 20) As %Boolean
{
    set end = $zh + seconds
    for {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis a JOIN SC_Data.Issue i ON i.ID = a.issueId WHERE a.status = 'created' AND i.status <> 'closed'")
        quit:'(rs.%Next() && rs.n)
        quit:$zh>end
        hang 0.5
    }
    quit $zh '> end
}

/// Rebuilds a cube that SCO's KPIs read, never while a run of SCO's KPI task is reading it:
/// under the same lock as RunKpiTask (re-entrant, so RunKpiTask's own callers may hold it).
/// ./setup.sh --ipm stopped 1 time in 2 with "SQLCODE -51 ... LITERAL (1) found" or
/// "<INVALID OREF>ExtractDrillThroughSelect" in SCO's KPI task: the hourly service, started a
/// moment before, was rebuilding PacklineDampAir while setup's run of the task queried it.
/// The cubes whose counts depend on today's date (late store orders, stock that can't reach
/// stores in time, on time in full so far, revenue shipped).
Parameter DATECUBES = "PacklineSupplierOTIF,PacklineStock,PacklineStoreOrders,PacklineRevenue";

/// Builds the date-dependent cubes again when today has moved on since they were built
/// (^Packline("CubesAsOf")): with --today the date changes at midnight, and SCO's KPIs and the
/// dashboard read these cubes (they kept Fri 11 Dec's counts on Mon 14 Dec).
/// rebuilt: 1 when it built them.
ClassMethod RefreshCubes(Output rebuilt As %Boolean) As %Status
{
    set rebuilt = 0, today = ##class(Packline.Today).Date()
    quit:($get(^Packline("CubesAsOf")) = today) $$$OK
    set sc = $$$OK
    for i = 1:1:$length(..#DATECUBES, ",") {
        set sc = ..BuildCube($piece(..#DATECUBES, ",", i))
        quit:$$$ISERR(sc)
    }
    quit:$$$ISERR(sc) sc
    set ^Packline("CubesAsOf") = today, rebuilt = 1
    quit $$$OK
}

ClassMethod BuildCube(cube As %String) As %Status
{
    quit:'##class(%DeepSee.Utils).%CubeExists(cube) $$$OK
    lock +^Packline("KpiTask"):120 else  quit $$$ERROR($$$GeneralError, "a run of SCO's KPI task did not finish in 2 minutes; the cube "_cube_" was not rebuilt")
    try { set sc = ##class(%DeepSee.Utils).%BuildCube(cube, 0, 0) } catch ex { set sc = ex.AsStatus() }
    lock -^Packline("KpiTask")
    quit sc
}

/// Holds off SCO's scheduled tasks for one run of its KPI task (Packline.Setup.HoldScoTasks),
/// and returns 1 when this call did, so the caller lets them run again. Returns 0 when setup
/// holds them already, or the caller may not suspend a task. A hold left by a process that
/// stopped half-way (older than 15 minutes) is let go first, so SCO's tasks never stay held.
ClassMethod HoldSco() As %Boolean
{
    set id = $order(^Packline("HeldScoTask", ""), 1, since)
    if id '= "" {
        // Minutes since the hold, by $horolog arithmetic (no SQL: inside IPM's install an SQL
        // date function here stopped the install).
        set h = $zdatetimeh(since, 3, , , , , , , , ""), now = $horolog
        set age = $select(h = "": 999999, 1: ($piece(now, ",") - $piece(h, ",")) * 86400 + $piece(now, ",", 2) - $piece(h, ",", 2))
        quit:age<900 0
        try { do ##class(Packline.Setup).ReleaseScoTasks() } catch { quit }
    }
    try { set sc = ##class(Packline.Setup).HoldScoTasks() } catch { set sc = $$$ERROR($$$GeneralError, "no right to suspend a task") }
    quit:$$$ISOK(sc) ''$data(^Packline("HeldScoTask"))
    quit 0
}

/// The lots in a KPI's band (Packline.Cube.Util.ExpiryBand) that have no open issue of that
/// KPI and none that Sam closed: after a run of SCO's KPI task, this is 0. Setup checks it.
ClassMethod Missing(kpi As %String, band As %String) As %Integer
{
    set n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT p.uid, p.quantity, p.expirationDate,"
        _" (SELECT COUNT(*) FROM SC_Data.Issue i WHERE i.triggerType = 'KPI' AND i.triggerObjectId = ? AND i.impactedObjectId = p.uid"
        _" AND (i.status <> 'closed' OR ISNULL(i.resolutionType, '') <> 'noLongerValid')) AS kept FROM SC_Data.ProductInventory p", kpi)
    while rs.%Next() {
        continue:##class(Packline.Cube.Util).ExpiryBand(rs.expirationDate, rs.quantity)'=band
        set:'rs.kept n = n + 1
    }
    quit n
}

/// When two runs of SCO's KPI task overlap (Packline runs it while its own schedule does),
/// both can raise an issue for the same lot (or damp spell). The first stays; each later open one is closed
/// with a note, so there is one issue per lot.
ClassMethod Dedupe(Output closed As %Integer) As %Status
{
    set closed = 0, sc = $$$OK
    try {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, %EXACT(triggerObjectId) AS kpi, impactedObjectId FROM SC_Data.Issue"
            _" WHERE triggerType = 'KPI' AND triggerObjectId IN ('StockExpiringRate', 'StockPackFirst', 'WarehouseHumidityHigh') AND status <> 'closed' ORDER BY ID")
        while rs.%Next() {
            set key = rs.kpi_"|"_rs.impactedObjectId
            if '$data(seen(key)) { set seen(key) = rs.uid continue }
            $$$ThrowOnError(##class(Packline.SCO).CloseIssue(rs.uid, "Closed by Packline: SCO's KPI task raised this twice; "_seen(key)_" stays open."))
            set closed = closed + 1
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Words every open lot issue of the two KPIs that Packline has not worded yet (force: every
/// open one, after a ship-rule change). Returns how many were worded. A second issue for one
/// lot is closed first (Dedupe). Then each lot and late-supplier issue without its SOP gets
/// it (Packline.Workflow.StartAll).
ClassMethod Describe(force As %Boolean = 0, Output worded As %Integer) As %Status
{
    set worded = 0, sc = $$$OK
    try {
        $$$ThrowOnError(..Dedupe())
        set todo = ##class(%DynamicArray).%FromJSON(..Words(force))
        set it = todo.%GetIterator()
        while it.%GetNext(, .w) {
            $$$ThrowOnError(##class(Packline.SCO).UpdateIssue(w.uid, {"description":(w.description), "issueData":(w.issueData), "severity":(w.severity)}))
            set worded = worded + 1
        }
        // Each lot issue and each late-supplier issue gets its SOP in SCO (Packline.Workflow).
        $$$ThrowOnError(##class(Packline.Workflow).StartAll())
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The words for the lot issues Describe updates: [{"uid", "description", "issueData",
/// "severity"}]: the new ones, and any whose severity no longer fits its days left (a lot
/// that reached its last 7 days becomes High; packline.lots.lot_severity).
ClassMethod Words(force As %Boolean = 0) As %String [ Language = python ]
{
    import iris, json
    from packline import lots
    asof = iris.cls("Packline.Today").Date()
    window = int(iris.cls("Packline.Lots").Window())
    kpis = list(lots.LOT_KPIS)
    out = []
    q = ("SELECT i.uid, i.triggerObjectId, i.issueData, i.severity, p.uid, p.productId, p.quantity, p.expirationDate,"
         " p.siteLocationId, d.name FROM SC_Data.Issue i JOIN SC_Data.ProductInventory p ON p.uid = i.impactedObjectId"
         " LEFT JOIN SC_Data.Product d ON d.uid = p.productId"
         " WHERE i.triggerType = 'KPI' AND i.triggerObjectId IN (?, ?) AND i.status <> 'closed'")
    for uid, kpi, data, sev, lot_id, item, qty, exp, site, name in iris.sql.exec(q, *kpis):
        lot = lots.lot_view({"uid": lot_id, "ProductId": item, "Quantity": qty, "expirationDate": exp,
                             "siteLocationId": site}, asof, window)
        if not lot["expirationDate"]:
            continue
        # SCO leaves issueData empty; a worded issue is worded again only for its severity.
        if not force and '"wordedBy"' in (data or "") and str(sev) == str(lots.lot_severity(kpi, lot)):
            continue
        out.append(dict(lots.kpi_issue(kpi, lot, name, window), uid=uid))
    return json.dumps(out)
}

}

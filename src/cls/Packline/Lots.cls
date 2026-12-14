/// Task 2 in plain SQL, so it keeps working where Embedded Python cannot run.
/// Same rules as src/python/packline/lots.py (the tests compare the two):
///   minDays      = the ship window, Window(): 21 by default, 20 with ^Packline("Day21Ships")
///   removal date = expiry - minDays: from that day a lot cannot ship (Next skips it)
///   last day to ship = removal date - 1: the last day Next offers the lot
///   alert date   = expiry - 30 days: from that day a lot is packed first
/// Shippable lots go out in expiry order, then by lot id.
Class Packline.Lots
{

Parameter ALERTDAYS = 30;

Parameter LOCATION = "LOC-WARE-001";

/// The ship window in days: a lot with this many days left or fewer cannot go to a store.
/// Task 2 skips lots expiring "within the next 3 weeks"; the organisers have not said whether
/// a lot with exactly 21 days left is within them. By default it is (21: the lot is skipped);
/// the setting ^Packline("Day21Ships") = 1 (Settings, POST /settings day21Ships) lets it ship
/// (20). As packline.lots.window_for. Every lot count follows it: lots/next, the pick plan,
/// the plan page, the cube PacklineStock and so SCO's KPIs and their issues.
ClassMethod Window() As %Integer
{
    quit $select(+$get(^Packline("Day21Ships")): 20, 1: 21)
}

/// After the ship rule changes: SCO's stock cube and the issues its stock KPIs raise follow
/// at once (SCO's own KPI task closes the issues of lots that left a KPI and raises the new
/// ones), and so do the day's "Do first" issues.
ClassMethod ApplyRule() As %Status
{
    $$$QuitOnError(##class(%DeepSee.Utils).%BuildCube("PacklineStock", 0, 0))
    $$$QuitOnError(##class(SC.Core.Tasks.UpdateKPIIssue).%New().OnTask())
    $$$QuitOnError(..ReopenBack("StockExpiringRate", "TooLate"))
    $$$QuitOnError(##class(Packline.Actions).Reconcile())
    quit ##class(Packline.Actions).Raise()
}

/// SCO's KPI task closes the issue of a lot that leaves the KPI ("noLongerValid") and, when
/// the lot comes back, keeps that closed issue rather than raising a new one. After a rule
/// change back, such an issue is opened again when its lot is in the KPI's band once more
/// (band: Packline.Cube.Util.ExpiryBand). Issues Sam closed are left alone.
ClassMethod ReopenBack(kpi As %String, band As %String) As %Status
{
    set sc = $$$OK
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT i.uid, p.quantity, p.expirationDate FROM SC_Data.Issue i JOIN SC_Data.ProductInventory p ON p.uid = i.impactedObjectId"
        _" WHERE i.triggerType = 'KPI' AND i.triggerObjectId = ? AND i.status = 'closed' AND i.resolutionType = 'noLongerValid'", kpi)
    while rs.%Next() {
        continue:##class(Packline.Cube.Util).ExpiryBand(rs.expirationDate, rs.quantity)'=band
        set sc = $$$ADDSC(sc, ##class(Packline.SCO).ReopenIssue(rs.uid))
    }
    quit sc
}

/// Reads one query parameter of the lot API that must be a whole number above 0 (qty,
/// minDays). Empty takes the default. Returns "" when it is fine, else the message for a 400.
ClassMethod WholeArg(name As %String, raw As %String, default As %Integer, Output value As %Integer) As %String
{
    set value = default
    if raw = "" quit ""
    if '$match(raw, "\d{1,9}") || (+raw <= 0) quit name_" must be a whole number above 0, not '"_$extract(raw, 1, 40)_"'"
    set value = +raw
    quit ""
}

/// True when the item is a product or part SCO knows (SC_Data.Product), or has stock rows.
ClassMethod Known(item As %String) As %Boolean
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Product WHERE uid = :item)
    if (SQLCODE = 0) && n quit 1
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.ProductInventory WHERE productId = :item)
    quit (SQLCODE = 0) && (n > 0)
}

/// Returns {"item","asof","minDays","lot":{...}|null,"skipped":[...]} and, when qty > 0,
/// a "plan" spreading qty over the shippable lots with any "shortfall".
ClassMethod Next(item As %String, asof As %String, minDays As %Integer = {..Window()}, qty As %Numeric = 0) As %DynamicObject
{
    set res = {"item":(item), "asof":(asof), "minDays":(minDays), "lot":null, "skipped":[]}
    set today = $zdateh(asof, 3)
    set sql = "SELECT uid, siteLocationId, quantity, TO_CHAR(expirationDate,'YYYY-MM-DD') AS exp,"
        _" TO_CHAR(expirationDate,'YYYY-MM-DD HH24:MI:SS') AS expAt"
        _" FROM SC_Data.ProductInventory WHERE productId = ?"
        _" ORDER BY CASE WHEN expirationDate IS NULL THEN 1 ELSE 0 END, expirationDate, uid"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, item)
    if rs.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rs.%SQLCODE, rs.%Message)
    set need = +qty, plan = [], picked = 0
    while rs.%Next() {
        set lot = ..View(rs.uid, rs.siteLocationId, rs.quantity, rs.exp, rs.expAt, today, minDays)
        set state = lot.state
        if (state = "alert") || (state = "good") {
            if res.lot = "" set res.lot = lot
            if need > 0 {
                set take = $select(need < lot.quantity: need, 1: lot.quantity)
                do plan.%Push({"lotId":(lot.lotId), "expirationDate":(lot.expirationDate), "take":(take),
                               "onHand":(lot.quantity), "packFirst":(state = "alert")})
                set need = need - take, picked = picked + take
            }
            if (res.lot '= "") && (need <= 0) quit
            continue
        }
        if res.lot = "" {
            do lot.%Set("reason", $case(state, "empty":"no stock", "expired":"expired",
                                         :"expires within "_minDays_" days"))
            do res.skipped.%Push(lot)
        }
    }
    if qty > 0 {
        set res.plan = plan, res.picked = picked
        set res.shortfall = $select(need > 0: need, 1: 0)
    }
    quit res
}

/// One lot with its dates and its state on `today` ($H).
ClassMethod View(uid, location, quantity, exp, expAt, today As %Integer, minDays As %Integer) As %DynamicObject
{
    set lot = {"lotId":(uid), "location":(location), "quantity":(+quantity),
               "expirationDate":(exp), "expiresAt":(expAt)}
    if exp = "" {
        set lot.state = $select(+quantity <= 0: "empty", 1: "good")
        quit lot
    }
    set e = $zdateh(exp, 3)
    // As packline.lots.ship_dates: the lot ships through lastShipDate, Next skips it after.
    set last = e - minDays - 1
    set lot.removalDate = $zdate(e - minDays, 3), lot.lastShipDate = $zdate(last, 3), lot.alertDate = $zdate(e - ..#ALERTDAYS, 3)
    set lot.daysLeft = e - today
    set lot.state = $select(+quantity <= 0: "empty", e <= today: "expired",
                            last < today: "remove", e - ..#ALERTDAYS <= today: "alert", 1: "good")
    quit lot
}

/// Opens one "pack first" issue per lot that has reached its alert date and can still
/// ship; a lot already raised (same uid) is skipped, so each lot is raised once.
ClassMethod RaiseAlertIssues(asof As %String = {$get(^Packline("AsOf"), "2026-12-11")}, Output raised As %Integer) As %Status
{
    set raised = 0, today = $zdateh(asof, 3), sc = $$$OK
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT uid, productId, siteLocationId, quantity, TO_CHAR(expirationDate,'YYYY-MM-DD') AS exp"
        _" FROM SC_Data.ProductInventory WHERE quantity > 0 AND expirationDate IS NOT NULL")
    if rs.%SQLCODE < 0 quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    while rs.%Next() {
        set lot = ..View(rs.uid, rs.siteLocationId, rs.quantity, rs.exp, "", today, ..Window())
        continue:lot.state'="alert"
        set uid = "EXP-"_rs.uid
        continue:##class(Packline.Humidity).IssueExists(uid)
        // Same words as packline.lots.issue_text: plain dates, thousands separators.
        set text = "Pack first: "_rs.productId_", "_$fnumber(+rs.quantity, ",")_" units (SCO record "_$extract(rs.uid, 1, 8)_"). Expires "
            _..Day($zdateh(rs.exp, 3))_"; ships to stores until "_..Day($zdateh(lot.lastShipDate, 3))_"."
        // No Business KPI stands behind this rule: raised as an API issue, as the Do first lines are.
        set sc = ##class(Packline.Humidity).NewIssue(uid, text, 3, "ProductInventory", rs.uid, "PacklinePackFirst",
            "Pickers", "Pick these "_rs.productId_" units (SCO record "_$extract(rs.uid, 1, 8)_") first for store orders until "_..Day($zdateh(lot.lastShipDate, 3))_".", "", "API")
        if $$$ISERR(sc) quit
        set raised = raised + 1
    }
    quit sc
}

/// $H date -> "Tue 15 Dec" in the data's year, "Fri 14 Jan 2028" in any other, as on the screens.
ClassMethod Day(h As %Integer) As %String
{
    set d = $zdate(h, 2)
    set year = $piece(d, " ", 3)
    // The data's year (the snapshot date), not the clock's: as packline.plain.day.
    quit $zdate(h, 11)_" "_(+$piece(d, " ", 1))_" "_$piece(d, " ", 2)_$select(year = $extract($get(^Packline("AsOf"), "2026-12-11"), 1, 4): "", 1: " "_year)
}

}

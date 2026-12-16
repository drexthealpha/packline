/// Task 2 in IRIS: the lot API (GET /packline/lots/next) and its settings. The lot rules
/// themselves are written once, in src/python/packline/lots.py, and Next calls them through
/// Embedded Python (the stack is pinned to amd64, where Embedded Python runs):
///   minDays      = the ship window, Window(): 21 by default, 20 with ^Packline("Day21Ships")
///   removal date = expiry - minDays: from that day a lot cannot ship (Next skips it)
///   last day to ship = removal date - 1: the last day Next offers the lot
///   alert date   = expiry - 30 days: from that day a lot is packed first (SCO's KPI
///                  StockPackFirst raises one issue per such lot; Packline.LotIssues words it)
/// Shippable lots go out in expiry order, then by lot id.
Class Packline.Lots
{

Parameter ALERTDAYS = 30;

/// The ship window in days: a lot with this many days left or fewer cannot go to a store.
/// Task 2 skips lots expiring "within the next 3 weeks"; the organisers have not said whether
/// a lot with exactly 21 days left is within them. By default it is (21: the lot is skipped);
/// the setting ^Packline("Day21Ships") = 1 (Settings, POST /settings day21Ships) lets it ship
/// (20). As packline.lots.window_for. Every lot count follows it: lots/next, the pick plan,
/// the plan page, the cube PacklineStock and so SCO's KPIs and their issues.
ClassMethod Window() As %Integer
{
    quit $select(+##class(Packline.Today).Setting("Day21Ships"): 20, 1: 21)
}

/// The setting ^Packline("BasketNearDated") = 1 (Settings, POST /settings basketNearDated) lets
/// this week's baskets take lots with more than 14 days left before the mark-down; by default
/// a basket takes only lots the stores would take (packline.markdown.basket_min_days).
ClassMethod BasketNearDated() As %Boolean
{
    quit ''##class(Packline.Today).Setting("BasketNearDated")
}

/// After the ship rule changes: SCO's stock cube and the issues its stock KPIs raise follow
/// at once (SCO's own KPI task closes the issues of lots that left a KPI and raises the new
/// ones; their words, which name the rule, are written again), and so do the day's "Do
/// first" issues.
ClassMethod ApplyRule() As %Status
{
    $$$QuitOnError(##class(%DeepSee.Utils).%BuildCube("PacklineStock", 0, 0))
    $$$QuitOnError(##class(Packline.LotIssues).RunKpiTask())
    $$$QuitOnError(##class(Packline.LotIssues).Describe(1))
    $$$QuitOnError(##class(Packline.Actions).Reconcile())
    quit ##class(Packline.Actions).Raise()
}

/// SCO's KPI task closes the issue of a lot that leaves the KPI ("noLongerValid") and, when
/// the lot comes back, keeps that closed issue rather than raising a new one. After a rule
/// change back, such an issue is opened again when its lot is in the KPI's band once more
/// (band: Packline.Cube.Util.ExpiryBand). Issues Sam closed are left alone. Run after each
/// run of SCO's KPI task (Packline.LotIssues.RunKpiTask).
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
    quit ..ItemId(item) '= ""
}

/// The item's id as SCO stores it ("part004" -> "PART004"), or "" for an unknown item. SQL
/// compares these ids without case, the rules in Python with it: the one place the API turns
/// what a caller typed into the stored id, so every check and rule after it agrees.
ClassMethod ItemId(item As %String) As %String
{
    set item = $zstrip(item, "<>W"), id = ""
    quit:(item = "") ""
    &sql(SELECT TOP 1 %EXACT(uid) INTO :id FROM SC_Data.Product WHERE uid = :item)
    quit:((SQLCODE = 0) && (id '= "")) id
    &sql(SELECT TOP 1 %EXACT(productId) INTO :id FROM SC_Data.ProductInventory WHERE productId = :item)
    quit $select((SQLCODE = 0): id, 1: "")
}

/// Returns {"item","asof","minDays","lot":{...}|null,"skipped":[...]} and, when qty > 0,
/// a "plan" spreading qty over the shippable lots with any "shortfall" (packline.lots.next_answer).
/// Each pick says how the floor finds it ("find"): its lot number and bin (SCO's lotNumber and
/// locationNumber, which Packline's own dataset fills), else item, expiry date and quantity on
/// hand; "findBy" says which, in words.
ClassMethod Next(item As %String, asof As %String, minDays As %Integer = {..Window()}, qty As %Numeric = 0) As %DynamicObject
{
    quit ##class(%DynamicObject).%FromJSON(..NextJson(item, asof, minDays, qty))
}

/// The item's stock rows from SC_Data.ProductInventory, through the rules in lots.py.
ClassMethod NextJson(item As %String, asof As %String, minDays As %Integer, qty As %Numeric) As %String [ Language = python ]
{
    import iris, json
    from packline import lots
    rows = [{"uid": r[0], "ProductId": r[1], "siteLocationId": r[2], "Quantity": r[3], "expirationDate": r[4] or "",
             "lotNumber": r[5] or "", "locationNumber": r[6] or ""}
            for r in iris.sql.exec("SELECT uid, productId, siteLocationId, quantity, "
                                   "TO_CHAR(expirationDate,'YYYY-MM-DD HH24:MI:SS'), lotNumber, locationNumber FROM SC_Data.ProductInventory "
                                   "WHERE productId = ?", item)]
    name = next((r[0] for r in iris.sql.exec("SELECT name FROM SC_Data.Product WHERE uid = ?", item)), None)
    return json.dumps(lots.next_answer(rows, item, asof, int(minDays), float(qty or 0), name or item))
}

/// $H date -> "Tue 15 Dec" in the data's year, "Fri 14 Jan 2028" in any other, as on the screens.
ClassMethod Day(h As %Integer) As %String
{
    set d = $zdate(h, 2)
    set year = $piece(d, " ", 3)
    // The data's year (the snapshot date), not the clock's: as packline.plain.day.
    quit $zdate(h, 11)_" "_(+$piece(d, " ", 1))_" "_$piece(d, " ", 2)_$select(year = $extract(##class(Packline.Today).Date(), 1, 4): "", 1: " "_year)
}

}

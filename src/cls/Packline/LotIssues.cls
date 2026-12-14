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

/// Words every open lot issue of the two KPIs that Packline has not worded yet (force: every
/// open one, after a ship-rule change). Returns how many were worded.
ClassMethod Describe(force As %Boolean = 0, Output worded As %Integer) As %Status
{
    set worded = 0, sc = $$$OK
    try {
        set todo = ##class(%DynamicArray).%FromJSON(..Words(force))
        set it = todo.%GetIterator()
        while it.%GetNext(, .w) {
            $$$ThrowOnError(##class(Packline.SCO).UpdateIssue(w.uid, {"description":(w.description), "issueData":(w.issueData)}))
            set worded = worded + 1
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The words for the lot issues Describe updates: [{"uid", "description", "issueData"}].
ClassMethod Words(force As %Boolean = 0) As %String [ Language = python ]
{
    import iris, json
    from packline import lots
    asof = iris.gref("^Packline")["AsOf"] or "2026-12-11"
    window = int(iris.cls("Packline.Lots").Window())
    kpis = list(lots.LOT_KPIS)
    out = []
    q = ("SELECT i.uid, i.triggerObjectId, i.issueData, p.uid, p.productId, p.quantity, p.expirationDate,"
         " p.siteLocationId, d.name FROM SC_Data.Issue i JOIN SC_Data.ProductInventory p ON p.uid = i.impactedObjectId"
         " LEFT JOIN SC_Data.Product d ON d.uid = p.productId"
         " WHERE i.triggerType = 'KPI' AND i.triggerObjectId IN (?, ?) AND i.status <> 'closed'")
    for uid, kpi, data, lot_id, item, qty, exp, site, name in iris.sql.exec(q, *kpis):
        if not force and '"wordedBy"' in (data or ""):     # SCO leaves issueData empty
            continue
        lot = lots.lot_view({"uid": lot_id, "ProductId": item, "Quantity": qty, "expirationDate": exp,
                             "siteLocationId": site}, asof, window)
        if not lot["expirationDate"]:
            continue
        out.append(dict(lots.kpi_issue(kpi, lot, name, window), uid=uid))
    return json.dumps(out)
}

}

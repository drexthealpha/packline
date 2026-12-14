/// The board answers on the loaded data, and the numbers match the CSV-based tests.
Class Packline.Test.Board Extends %UnitTest.TestCase
{

Method TestBoardNumbers()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11"))
    do $$$AssertEquals(b.suppliers.%Size(), 6)
    do $$$AssertEquals(b.suppliers.%Get(0).name, "Prairie Crunch Snacks")
    do $$$AssertEquals(b.lateSalesOrders.count, 82)
    do $$$AssertEquals(b.lateSalesOrders.shippedInFull, 11)
    do $$$AssertEquals(b.expiring.unitsExpired, 5091)
}

/// The plan's overdue line counts, supplier by supplier, what SQL counts in SC_Data: supply
/// shipments on their way (not delivered) past the carrier's committed arrival.
Method TestOverdueLineMatchesSQL()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), line = ""
    while it.%GetNext(, .a) { if a.kind = "chase" set line = a }
    do $$$AssertTrue($isobject(line), "the plan has the overdue-shipments line")
    quit:'$isobject(line)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT supplierId, COUNT(*) AS n FROM SC_Data.SupplyShipment WHERE deliveredDateTime IS NULL AND committedTimeOfArrival < '2026-12-11' GROUP BY supplierId")
    set total = 0
    while rs.%Next() { set sql(rs.supplierId) = rs.n, total = total + rs.n }
    do $$$AssertEquals(total, 22, "22 overdue shipments in SC_Data")
    set it = line.lines.%GetIterator(), n = 0
    while it.%GetNext(, .l) {
        do $$$AssertEquals(l.count, $get(sql(l.supplierId)), l.name_": the line's count is SQL's")
        set n = n + l.count
    }
    do $$$AssertEquals(n, total, "every overdue shipment is on the line")
    do $$$AssertTrue(line.text [ "22 supplier shipments", line.text)
}

/// A short pick plan names what to chase, by PO, earliest first (lots/next arrivals).
Method TestShortPickNamesThePO()
{
    set out = ##class(Packline.Test.API).Call("GET", "/lots/next?item=PART004&qty=1000", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals(out.shortfall, 767)
    do $$$AssertTrue($isobject(out.arrivals) && (out.arrivals.%Size() > 0), "arrivals to chase")
    if $isobject(out.arrivals) && out.arrivals.%Size() {
        do $$$AssertEquals(out.arrivals.%Get(0).ref, "PO e12842a2 (FedEx c7ebaac4)", "the first, by PO and carrier")
    }
}

/// Another date is a preview: that day's numbers, without SCO's KPIs (posted for today)
/// and without the status of any SCO issue.
Method TestPreviewHasNoKpisOrStatuses()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-14"))
    do $$$AssertEquals(b.asof, "2026-12-14")
    do $$$AssertEquals(b.lateSalesOrders.count, 127)
    do $$$AssertEquals(b.kpis, "")
    set it = b.actionItems.%GetIterator()
    while it.%GetNext(, .a) { do $$$AssertEquals(a.status, "", a.kind_": no SCO status in a preview") }
}

Method TestKpiLoads()
{
    set kpi = ##class(Packline.KPI.Warehouse).%New()
    do $$$AssertStatusOK(kpi.%OnLoadKPI())
    do $$$AssertEquals(kpi.%data(1, "LateStoreOrders"), 82)
}

}

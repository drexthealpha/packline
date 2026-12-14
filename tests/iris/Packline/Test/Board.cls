/// The board answers on the loaded data, and the numbers match the CSV-based tests.
Class Packline.Test.Board Extends Packline.Test.Case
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

/// The supplier sheet and the call cover every PO the supplier still owes by Fri 18 Dec,
/// part-shipped balances included, with SQL's units: PO lines of Open and PartialShip POs,
/// ordered minus every supply shipment line against them (the shortage maths' incoming).
Method TestOwedPOsMatchSQL()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT po.supplierId AS sid, COUNT(DISTINCT po.uid) AS pos, SUM(l.quantity - COALESCE(s.shipped, 0)) AS owed, "
        _"COUNT(DISTINCT CASE WHEN %EXACT(po.orderStatus) = 'PartialShip' THEN po.uid END) AS part "
        _"FROM SC_Data.PurchaseOrder po JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = po.uid "
        _"LEFT JOIN (SELECT purchaseOrderLineId, SUM(quantityShipped) AS shipped FROM SC_Data.SupplyShipmentLine GROUP BY purchaseOrderLineId) s ON s.purchaseOrderLineId = l.uid "
        _"WHERE %EXACT(po.orderStatus) IN ('Open', 'PartialShip') AND po.requestedDeliveryDate < '2026-12-19' AND l.quantity > COALESCE(s.shipped, 0) GROUP BY po.supplierId")
    while rs.%Next() { set sql(rs.sid) = $lb(rs.pos, +rs.owed, rs.part) }
    set it = b.suppliers.%GetIterator(), part = 0
    while it.%GetNext(, .s) {
        set want = $get(sql(s.supplierId), $lb(0, 0, 0))
        do $$$AssertEquals(s.openPOsDueSoon, $lg(want, 1), s.name_": POs owed by Fri 18 Dec")
        do $$$AssertEquals(s.unitsOwedSoon, $lg(want, 2), s.name_": units owed")
        do $$$AssertEquals(s.partShippedDueSoon, $lg(want, 3), s.name_": part-shipped POs")
        set part = part + s.partShippedDueSoon
        set d = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).SupplierJson(s.supplierId, "2026-12-11"))
        set pi = d.openPOs.%GetIterator(), n = 0, u = 0
        while pi.%GetNext(, .p) { if p.dueSoon set n = n + 1, u = u + p.unitsLeft }
        do $$$AssertEquals(n_"/"_u, $lg(want, 1)_"/"_$lg(want, 2), s.name_": the sheet lists the same POs and units")
    }
    do $$$AssertEquals(part, 50, "50 part-shipped POs owe units by Fri 18 Dec")
    do $$$AssertEquals($lg(sql("SUP-0005"), 2), 3203, "Prairie owes 3,203 units")
}

/// One call rule: Cocoa Ridge (Watch) holds the overdue Candy Canes shipment and is called
/// first; then the Poor and Very poor suppliers that owe POs this week.
Method TestCallRule()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), calls = ""
    while it.%GetNext(, .a) { if a.kind = "call" set calls = calls_$lb(a.ref) }
    do $$$AssertEquals($listtostring(calls), "SUP-0003,SUP-0005,SUP-0002", "who Sam calls, in order")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT supplierId FROM SC_Data.SupplyShipment WHERE uid %STARTSWITH 'd9882c88' AND deliveredDateTime IS NULL AND committedTimeOfArrival < '2026-12-11'")
    do $$$AssertTrue(rs.%Next() && (rs.supplierId = "SUP-0003"), "the overdue Candy Canes shipment is Cocoa Ridge's")
}

/// Each late store order names what holds it up: SQL finds 31 of the 82 with a basket that
/// needs Candy Canes (the only part short on the shelf this week).
Method TestLateOrdersHeldUp()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(DISTINCT o.uid) AS n FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid "
        _"LEFT JOIN (SELECT salesOrderLineId, SUM(quantityShipped) AS shipped FROM SC_Data.SalesShipmentLine GROUP BY salesOrderLineId) s ON s.salesOrderLineId = l.uid "
        _"JOIN SC_Data.BOM m ON m.productId = l.productId AND m.itemId = 'PART001' AND (m.isAlternate IS NULL OR m.isAlternate NOT IN ('1', 'YES', 'Yes', 'true')) "
        _"WHERE %EXACT(o.orderStatus) IN ('Open', 'PartialShip') AND o.committedShipDate < '2026-12-11' AND l.quantity > COALESCE(s.shipped, 0)")
    do rs.%Next()
    do $$$AssertEquals(b.lateSalesOrders.heldByStock, rs.n, "late orders waiting on Candy Canes")
    do $$$AssertEquals(rs.n, 31)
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

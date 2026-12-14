/// What Packline reads from and writes to SCO goes through SCO's own API classes, and
/// agrees with Packline's own Python rules. Run with scripts/test-iris.sh.
Class Packline.Test.SCO Extends Packline.Test.Case
{

/// The on-time numbers the screens show come from SCO's SupplierOnTimeRate KPI; they must
/// be what the Python scorecard counts on the same data, supplier by supplier, and add
/// up to the KPI's own value.
Method TestOneOnTimeNumber()
{
    set kpi = ##class(Packline.SCO).SupplierOnTime()
    set py = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = py.suppliers.%GetIterator(), delivered = 0, onTime = 0
    while it.%GetNext(, .s) {
        set k = kpi.%Get(s.name)
        do $$$AssertTrue($isobject(k), s.name_" is in the KPI")
        continue:'$isobject(k)
        do $$$AssertEquals(k.delivered, s.delivered, s.name_": deliveries")
        do $$$AssertEquals(k.delivered - k.onTime, s.lateDeliveries, s.name_": late")
        set delivered = delivered + k.delivered, onTime = onTime + k.onTime
    }
    set v = ##class(Packline.SCO).KpiValue("SupplierOnTimeRate").values.%Get(0)
    do $$$AssertEquals(v.details.baseValue, delivered, "KPI base = all deliveries")
    do $$$AssertEquals(v.details.rawValue, onTime, "KPI raw = on-time deliveries")
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 1))
    do $$$AssertEquals(b.suppliers.%Get(0).onTimeSource, "SCO KPI SupplierOnTimeRate")
    do $$$AssertEquals(b.kpis.%Size(), 8, "eight Business KPIs read back")
}

/// "Done" closes the line's issue in SCO with the note, "Not done" opens it again.
Method TestDoneRoundTrip()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set uid = b.actionItems.%Get(b.actionItems.%Size() - 1).uid
    do $$$AssertStatusOK(##class(Packline.Actions).Done(uid, "unit test"))
    set st = ##class(Packline.Actions).Statuses(uid).%Get(uid)
    do $$$AssertEquals(st.status, "closed")
    do $$$AssertEquals(st.note, "unit test")
    do $$$AssertTrue(st.owner '= "", "owner kept in SCO")
    do $$$AssertStatusOK(##class(Packline.Actions).Undo(uid))
    do $$$AssertEquals(##class(Packline.Actions).Statuses(uid).%Get(uid).status, "open")
    do $$$AssertStatusNotOK(##class(Packline.Actions).Done("DO-2026-12-11-nothing"))
}

/// The hourly re-check closes an open "Do first" issue whose line has left the board,
/// with a note, and leaves the lines still on the board open.
Method TestReconcileClosesCleared()
{
    set uid = "DO-2026-12-11-short-PART999"
    set data = {"owner":"Purchasing", "nextStep":"test", "raisedBy":"Packline"}
    set body = {"uid":(uid), "description":"Short this week: test line no longer on the board", "severity":1,
        "impactedObjectType":"Product", "impactedObjectId":"PART001", "triggerType":"API", "triggerObjectId":"PacklineDoFirst", "issueData":(data.%ToJSON())}
    do $$$AssertStatusOK(##class(Packline.SCO).CreateIssue(body))
    do $$$AssertStatusOK(##class(Packline.Actions).Raise("2026-12-11"))
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set keep = ""
    for i = 0:1:b.actionItems.%Size() - 1 {
        set u = b.actionItems.%Get(i).uid
        if ($extract(u, 1, 3) = "DO-") && (##class(Packline.Actions).Statuses(u).%Get(u).status '= "closed") { set keep = u quit }
    }
    do $$$AssertStatusOK(##class(Packline.Actions).Reconcile("2026-12-11", .closed))
    do $$$AssertTrue(closed >= 1, "closed "_closed)
    set st = ##class(Packline.Actions).Statuses(uid).%Get(uid)
    do $$$AssertEquals(st.status, "closed", "the cleared line's issue is closed")
    do $$$AssertTrue(st.note [ "Cleared", "with a note: "_st.note)
    if keep '= "" do $$$AssertNotEquals(##class(Packline.Actions).Statuses(keep).%Get(keep).status, "closed", keep_" is still on the board: left open")
    &sql(DELETE FROM SC_Data.Issue WHERE uid = :uid)
}

/// Today's "mark them down" line stands for SCO's own mark-down issues (StockExpiringRate
/// KPI), one per lot it counts, never for the pack-first issues; Done closes one, Undo opens it.
Method TestMarkDownLineClosesKpiIssues()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 1))
    set it = b.actionItems.%GetIterator(), line = ""
    while it.%GetNext(, .a) { if a.kind = "expiring" set line = a quit }
    do $$$AssertTrue($isobject(line), "today has the expiring line")
    quit:'$isobject(line)
    do $$$AssertEquals(line.uids.%Size(), b.expiring.markdown.%Size(), "one SCO issue per lot in the mark-down order")
    set u = line.uids.%GetIterator()
    while u.%GetNext(, .uid) {
        &sql(SELECT triggerType, triggerObjectId INTO :type, :kpi FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertTrue((SQLCODE = 0) && (type = "KPI") && (kpi = "StockExpiringRate"), uid_" is a StockExpiringRate issue")
    }
    set uid = line.uids.%Get(0)
    set out = ##class(Packline.Test.API).Call("POST", "/issues/"_uid_"/done", "{""note"":""unit test""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "Done on a mark-down issue")
    do $$$AssertEquals(out.status, "closed")
    set out = ##class(Packline.Test.API).Call("POST", "/issues/"_uid_"/undo", "{}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "Undo on a mark-down issue")
}

/// Every call is kept: a second call to the same supplier is its own closed issue, even
/// three in the same second (a double click); and a taken uid gets -2.
Method TestCallsAreKept()
{
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "first", .a))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "second", .b))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "third", .c))
    do $$$AssertNotEquals(a, b)
    do $$$AssertNotEquals(b, c)
    do $$$AssertNotEquals(a, c)
    do $$$AssertEquals(##class(Packline.Actions).Statuses(b).%Get(b).status, "closed")
    do $$$AssertEquals(##class(Packline.Actions).Statuses(c).%Get(c).status, "closed")
    &sql(DELETE FROM SC_Data.Issue WHERE uid IN (:a, :b, :c))
}

/// A call always counts for today, even when the page previews another day (?asof= is
/// ignored): today's Monday call line is closed and Suppliers says "called"; a preview of
/// 14 Dec shows neither.
Method TestCallCountsForToday()
{
    // The start this test needs: today's call line still open. A reviewer may have logged
    // the call already; the base class closes it again after the test.
    set uid = "DO-"_$get(^Packline("AsOf"), "2026-12-11")_"-call-SUP-0005"
    &sql(SELECT status INTO :st FROM SC_Data.Issue WHERE uid = :uid)
    if (SQLCODE = 0) && (st = "closed") do $$$AssertStatusOK(##class(Packline.Actions).Undo(uid), "call line opened for the test")
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call?asof=2026-12-14", "{""note"":""unit test""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call logged")
    do $$$AssertEquals(out.uid, "DO-2026-12-11-call-SUP-0005", "it closes today's call line")
    for day = "2026-12-11", "2026-12-14" {
        set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(day, 1))
        set it = b.suppliers.%GetIterator()
        while it.%GetNext(, .s) { quit:s.supplierId="SUP-0005" }
        set it = b.actionItems.%GetIterator(), line = ""
        while it.%GetNext(, .a) { if a.uid = ("DO-"_day_"-call-SUP-0005") set line = a quit }
        do $$$AssertTrue($isobject(line), day_": Monday has a call line for Prairie Crunch")
        do $$$AssertEquals(+s.called, day = "2026-12-11", day_": Suppliers counts the call today only")
        if $isobject(line) do $$$AssertEquals(line.status = "closed", day = "2026-12-11", day_": Monday's call line agrees")
    }
}

/// The task 4 numbers are SCO Business KPIs too, and SCO gives the numbers Packline's own
/// rules give: % stock expiring within 21 days, late store orders, revenue by basket.
Method TestTask4Kpis()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set v = ##class(Packline.SCO).KpiValue("StockExpiringRate").values.%Get(0)
    do $$$AssertEquals(+v.details.rawValue, +b.expiring.unitsExpiring, "units expiring within 21 days")
    do $$$AssertEquals(+v.details.baseValue, +b.expiring.unitsOnHand, "units on hand")
    do $$$AssertEquals(+##class(Packline.SCO).KpiValue("LateStoreOrders").values.%Get(0).value, b.lateSalesOrders.count, "late store orders")
    set rev = ##class(Packline.SCO).KpiBreakdown("RevenueByBasket", "basket"), it = b.revenue.products.%GetIterator()
    while it.%GetNext(, .p) {
        do $$$AssertTrue($zabs(rev.%Get(p.name).value - p.revenue) < 0.01, p.name_": revenue")
    }
    do $$$AssertTrue($zabs(##class(Packline.SCO).KpiValue("RevenueByBasket").values.%Get(0).value - b.revenue.total) < 1, "revenue total")
}

}

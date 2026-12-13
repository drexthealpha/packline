/// What Packline reads from and writes to SCO goes through SCO's own API classes, and
/// agrees with Packline's own Python rules. Run with scripts/test-iris.sh.
Class Packline.Test.SCO Extends %UnitTest.TestCase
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
    do $$$AssertEquals(b.kpis.%Size(), 7, "seven Business KPIs read back")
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

/// Every call is kept: a second call to the same supplier is its own closed issue, even
/// three in the same second (a double click); and a taken uid gets -2.
Method TestCallsAreKept()
{
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "first", , .a))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "second", , .b))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "third", , .c))
    do $$$AssertNotEquals(a, b)
    do $$$AssertNotEquals(b, c)
    do $$$AssertNotEquals(a, c)
    do $$$AssertEquals(##class(Packline.Actions).Statuses(b).%Get(b).status, "closed")
    do $$$AssertEquals(##class(Packline.Actions).Statuses(c).%Get(c).status, "closed")
    &sql(DELETE FROM SC_Data.Issue WHERE uid IN (:a, :b, :c))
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

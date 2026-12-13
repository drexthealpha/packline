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

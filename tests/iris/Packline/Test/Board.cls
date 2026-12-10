/// The board answers on the loaded data, and the numbers match the CSV-based tests.
Class Packline.Test.Board Extends %UnitTest.TestCase
{

Method TestBoardNumbers()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11"))
    do $$$AssertEquals(b.suppliers.%Size(), 6)
    do $$$AssertEquals(b.suppliers.%Get(0).name, "Prairie Crunch Snacks")
    do $$$AssertEquals(b.lateSalesOrders.count, 93)
    do $$$AssertEquals(b.expiring.unitsExpired, 5091)
}

Method TestKpiLoads()
{
    set kpi = ##class(Packline.KPI.Warehouse).%New()
    do $$$AssertStatusOK(kpi.%OnLoadKPI())
    do $$$AssertEquals(kpi.%data(1, "LateStoreOrders"), 93)
}

}

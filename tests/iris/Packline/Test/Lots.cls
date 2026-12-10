/// The SQL lot rules (Packline.Lots) and the Python ones (packline.lots) must agree on
/// every item of the loaded data. Run with scripts/test-iris.sh.
Class Packline.Test.Lots Extends %UnitTest.TestCase
{

Method TestSameNextLotAsPython()
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT productId AS item FROM SC_Data.ProductInventory")
    set n = 0
    while rs.%Next() {
        set sqlLot = ##class(Packline.Lots).Next(rs.item, "2026-12-11", 21)
        set py = ##class(%DynamicObject).%FromJSON(..PythonNext(rs.item))
        do $$$AssertEquals(sqlLot.lot.lotId, py.lot.lotId, rs.item_": same lot")
        do $$$AssertEquals(sqlLot.skipped.%Size(), py.skipped.%Size(), rs.item_": same lots skipped")
        set n = n + 1
    }
    do $$$AssertEquals(n, 16, "16 items with stock rows")
}

Method TestDay21IsSkipped()
{
    set res = ##class(Packline.Lots).Next("PART004", "2026-12-11", 21)
    do $$$AssertEquals(res.lot.expirationDate, "2027-01-04")
    set res = ##class(Packline.Lots).Next("PART004", "2026-12-11", 20)
    do $$$AssertEquals(res.lot.expirationDate, "2027-01-01")
}

Method TestPickPlanShortfall()
{
    set res = ##class(Packline.Lots).Next("PART004", "2026-12-11", 21, 1000000)
    do $$$AssertTrue(res.shortfall > 0, "a huge order is short")
    do $$$AssertEquals(res.plan.%Get(0).lotId, res.lot.lotId, "first pick is the next lot")
}

ClassMethod PythonNext(item As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import lots, scdata
    data = scdata.load(iris)
    return json.dumps(lots.next_lot(data["productInventory"], item, "2026-12-11", 21))
}

}

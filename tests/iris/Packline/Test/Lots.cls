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

/// The lot API's checks: qty and minDays whole numbers above 0 (else 400), the item known
/// (else 404).
Method TestLotApiArguments()
{
    for raw = "abc", "-5", "0", "1.5", "12 boxes", "1e3" {
        do $$$AssertNotEquals(##class(Packline.Lots).WholeArg("qty", raw, 0, .v), "", "qty="_raw_" is refused")
        do $$$AssertNotEquals(##class(Packline.Lots).WholeArg("minDays", raw, 21, .v), "", "minDays="_raw_" is refused")
    }
    do $$$AssertEquals(##class(Packline.Lots).WholeArg("qty", "150", 0, .v), "")
    do $$$AssertEquals(v, 150, "qty=150 is read")
    do $$$AssertEquals(##class(Packline.Lots).WholeArg("minDays", "", 21, .v), "")
    do $$$AssertEquals(v, 21, "no minDays: 21")
    do $$$AssertTrue(##class(Packline.Lots).Known("PART004"), "PART004 is known")
    do $$$AssertTrue(##class(Packline.Lots).Known("PROD001"), "PROD001 is known")
    do $$$AssertNotTrue(##class(Packline.Lots).Known("NOPE"), "NOPE is not")
}

ClassMethod PythonNext(item As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import lots, scdata
    data = scdata.load(iris)
    return json.dumps(lots.next_lot(data["productInventory"], item, "2026-12-11", 21))
}

}

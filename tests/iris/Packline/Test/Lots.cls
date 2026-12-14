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

/// The ship rule is a setting (^Packline("Day21Ships")): by default the 1 Jan lot (exactly
/// 21 days left) is skipped; with the setting on, Next offers it, and the cube band follows.
Method TestShipRuleSetting()
{
    set was = $get(^Packline("Day21Ships"))
    try {
        kill ^Packline("Day21Ships")
        do $$$AssertEquals(##class(Packline.Lots).Window(), 21)
        do $$$AssertEquals(##class(Packline.Lots).Next("PART004", "2026-12-11").lot.expirationDate, "2027-01-04")
        do $$$AssertEquals(##class(Packline.Cube.Util).ExpiryBand("2027-01-01", 5), "TooLate")
        set ^Packline("Day21Ships") = 1
        do $$$AssertEquals(##class(Packline.Lots).Window(), 20)
        do $$$AssertEquals(##class(Packline.Lots).Next("PART004", "2026-12-11").lot.expirationDate, "2027-01-01")
        do $$$AssertEquals(##class(Packline.Cube.Util).ExpiryBand("2027-01-01", 5), "Later")
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""day21Ships"": 1}", "application/json", .v), "day21Ships must be true or false")
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""day21Ships"": true}", "application/json", .v), "")
        do $$$AssertEquals(v("Day21Ships"), 1)
    } catch ex {
        do $$$AssertStatusOK(ex.AsStatus())
    }
    if was = "" { kill ^Packline("Day21Ships") } else { set ^Packline("Day21Ships") = was }
}

/// A lot's lastShipDate (what the Lots page prints as "ships until") is the last day Next
/// offers it: not skipped on that day, skipped the day after. Every lot with stock.
Method TestLastShipDateIsLastDayOffered()
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, siteLocationId, quantity, TO_CHAR(expirationDate,'YYYY-MM-DD') AS exp FROM SC_Data.ProductInventory WHERE quantity > 0 AND expirationDate IS NOT NULL")
    set n = 0
    while rs.%Next() {
        set last = ##class(Packline.Lots).View(rs.uid, rs.siteLocationId, rs.quantity, rs.exp, "", +$h, 21).lastShipDate
        set on = ##class(Packline.Lots).Next(rs.productId, last, 21), after = ##class(Packline.Lots).Next(rs.productId, $zdate($zdateh(last, 3) + 1, 3), 21)
        do $$$AssertNotTrue(..Skips(on, rs.uid), rs.uid_" is offered on "_last)
        do $$$AssertTrue(..Skips(after, rs.uid), rs.uid_" is skipped the day after "_last)
        set n = n + 1
    }
    do $$$AssertTrue(n > 100, n_" lots checked")
}

ClassMethod Skips(res As %DynamicObject, uid As %String) As %Boolean
{
    set it = res.skipped.%GetIterator(), found = 0
    while it.%GetNext(, .s) { if s.lotId = uid set found = 1 quit }
    quit found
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

/// Every issue Packline files under triggerType KPI names a Business KPI SCO has; the
/// pack-first issues have no KPI behind them and are filed as API issues.
Method TestIssuesFiledUnderRealKpis()
{
    do $$$AssertStatusOK(##class(Packline.Lots).RaiseAlertIssues(, .raised))
    &sql(SELECT COUNT(*), MAX(%EXACT(triggerType)), MAX(%EXACT(triggerObjectId)) INTO :n, :type, :trigger FROM SC_Data.Issue WHERE uid %STARTSWITH 'EXP-')
    do $$$AssertTrue(n > 0, n_" pack-first issues")
    do $$$AssertEquals(type, "API", "pack-first issues are API issues")
    do $$$AssertEquals(trigger, "PacklinePackFirst")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT %EXACT(triggerObjectId) AS kpi FROM SC_Data.Issue WHERE triggerType = 'KPI' AND (uid %STARTSWITH 'HUM' OR uid %STARTSWITH 'EXP-' OR uid %STARTSWITH 'DO-' OR uid %STARTSWITH 'CALL-')")
    while rs.%Next() {
        do $$$AssertTrue(##class(%File).Exists("/opt/packline/kpi/"_rs.kpi_".json"), rs.kpi_" is a KPI in kpi/")
    }
}

ClassMethod PythonNext(item As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import lots, scdata
    data = scdata.load(iris)
    return json.dumps(lots.next_lot(data["productInventory"], item, "2026-12-11", 21))
}

}

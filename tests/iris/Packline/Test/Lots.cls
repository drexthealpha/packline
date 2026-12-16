/// The lot API in IRIS (Packline.Lots.Next) runs the one set of lot rules, packline.lots,
/// through Embedded Python. Checked here against plain SQL on SC_Data, on every item of the
/// loaded data. Run with scripts/test-iris.sh.
Class Packline.Test.Lots Extends Packline.Test.Case
{

/// For each item: the next lot is the stock row with the earliest expiry that still has more
/// than 21 days left (then by id), and the lots skipped are the rows before it.
Method TestNextLotMatchesSQL()
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT productId AS item FROM SC_Data.ProductInventory")
    set n = 0
    while rs.%Next() {
        set res = ##class(Packline.Lots).Next(rs.item, "2026-12-11", 21)
        set q = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, quantity, DATEDIFF('dd', '2026-12-11', CAST(expirationDate AS DATE)) AS d FROM SC_Data.ProductInventory"
            _" WHERE productId = ? ORDER BY CASE WHEN expirationDate IS NULL THEN 1 ELSE 0 END, expirationDate, uid", rs.item)
        set want = "", skipped = 0
        while q.%Next() {
            if (q.quantity > 0) && ((q.d = "") || (q.d > 21)) { set want = q.uid quit }
            set skipped = skipped + 1
        }
        do $$$AssertEquals(res.lot.lotId, want, rs.item_": the next lot")
        do $$$AssertEquals(res.skipped.%Size(), skipped, rs.item_": the lots skipped")
        set n = n + 1
    }
    do $$$AssertEquals(n, 16, "16 items with stock rows")
}

/// One source: the IRIS method answers exactly what packline.lots.next_answer answers on the
/// rows scdata.load reads.
Method TestNextIsThePythonRules()
{
    do $$$AssertEquals(##class(Packline.Lots).Next("PART004", "2026-12-11", 21, 150).%ToJSON(), ..PythonNext("PART004", 150))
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
        set ^||PacklineSetting("Day21Ships") = 0     // this process only: the live rule stays
        do $$$AssertEquals(##class(Packline.Lots).Window(), 21)
        do $$$AssertEquals(##class(Packline.Lots).Next("PART004", "2026-12-11").lot.expirationDate, "2027-01-04")
        do $$$AssertEquals(##class(Packline.Cube.Util).ExpiryBand("2027-01-01", 5), "TooLate")
        set ^||PacklineSetting("Day21Ships") = 1
        do $$$AssertEquals(##class(Packline.Lots).Window(), 20)
        do $$$AssertEquals(##class(Packline.Lots).Next("PART004", "2026-12-11").lot.expirationDate, "2027-01-01")
        do $$$AssertEquals(##class(Packline.Cube.Util).ExpiryBand("2027-01-01", 5), "PackFirst")
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""day21Ships"": 1}", "application/json", .v), "day21Ships must be true or false")
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""day21Ships"": true}", "application/json", .v), "")
        do $$$AssertEquals(v("Day21Ships"), 1)
    } catch ex {
        do $$$AssertStatusOK(ex.AsStatus())
    }
    kill ^||PacklineSetting("Day21Ships")
    do $$$AssertEquals($get(^Packline("Day21Ships")), was, "the live rule never moved")
}

/// A lot's lastShipDate (what the Lots page prints as "ships until") is the last day Next
/// offers it: not skipped on that day, skipped the day after. Every lot with stock.
Method TestLastShipDateIsLastDayOffered()
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, productId, TO_CHAR(expirationDate,'YYYY-MM-DD') AS exp FROM SC_Data.ProductInventory WHERE quantity > 0 AND expirationDate IS NOT NULL")
    set n = 0
    while rs.%Next() {
        // Removal date = expiry - 21 days; the last day to ship is the day before it.
        set last = $zdate($zdateh(rs.exp, 3) - 22, 3)
        set on = ##class(Packline.Lots).Next(rs.productId, last, 21), after = ##class(Packline.Lots).Next(rs.productId, $zdate($zdateh(last, 3) + 1, 3), 21)
        do $$$AssertNotTrue(..Skips(on, rs.uid), rs.uid_" is offered on "_last)
        do $$$AssertTrue(..Skips(after, rs.uid), rs.uid_" is skipped the day after "_last)
        if on.lot.lotId = rs.uid do $$$AssertEquals(on.lot.lastShipDate, last, rs.uid_": lastShipDate")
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
    // Each pick says how the floor finds it: its lot number and bin, which setup wrote into
    // SCO's inventory from Packline's own dataset (sample-data/lot-locations.csv).
    set p = res.plan.%Get(0)
    do $$$AssertEquals(p.find, "lot "_p.lotNumber_" in bin "_p.place, "found by lot number and bin")
    do $$$AssertEquals($extract(p.place, 1, 7), "COOKIE-", "gingerbread is in the cookie aisle")
    do $$$AssertTrue(res.findBy [ "sample data", "said in words")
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
    do $$$AssertEquals(##class(Packline.Lots).ItemId("part004"), "PART004", "any case: the stored id")
    do $$$AssertEquals(##class(Packline.Lots).ItemId(" PART004 "), "PART004", "spaces trimmed")
    do $$$AssertEquals(##class(Packline.Lots).ItemId("NOPE"), "", "unknown: empty")
}

/// Every issue Packline files under triggerType KPI names a Business KPI SCO has. The lot
/// issues are SCO's own (issueKpi on StockExpiringRate and StockPackFirst), one per lot of
/// each KPI's band, and each says its item, units, expiry and next step, not the KPI's text.
Method TestLotIssuesComeFromKpisWithTheirOwnWords()
{
    do $$$AssertStatusOK(##class(Packline.LotIssues).RunKpiTask())
    do $$$AssertStatusOK(##class(Packline.LotIssues).Describe())
    for kpi = "StockExpiringRate", "StockPackFirst" {
        set band = $case(kpi, "StockPackFirst":"PackFirst", :"TooLate")
        set lots = 0, rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT quantity, expirationDate FROM SC_Data.ProductInventory WHERE quantity > 0")
        while rs.%Next() { set:##class(Packline.Cube.Util).ExpiryBand(rs.expirationDate, rs.quantity)=band lots = lots + 1 }
        // Each lot's issue, open or closed by Sam (Done on the plan, as the README walk does):
        // the same rule as LotIssues.Missing, so the test holds whatever the reviewer ticked off.
        &sql(SELECT COUNT(DISTINCT impactedObjectId), COUNT(DISTINCT description) INTO :n, :texts FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = :kpi AND (status <> 'closed' OR ISNULL(resolutionType, '') <> 'noLongerValid'))
        do $$$AssertTrue(lots > 0, kpi_": "_lots_" lots in band "_band)
        do $$$AssertEquals(n, lots, kpi_": one issue per lot")
        &sql(SELECT description INTO :generic FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = :kpi)
        &sql(SELECT COUNT(*) INTO :same FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = :kpi AND (status <> 'closed' OR ISNULL(resolutionType, '') <> 'noLongerValid') AND description = :generic)
        do $$$AssertEquals(same, 0, kpi_": no issue keeps the KPI's general text")
        do $$$AssertTrue(texts > (n / 2), kpi_": "_texts_" different texts for "_n_" issues")
    }
    &sql(SELECT TOP 1 description, issueData INTO :d, :x FROM SC_Data.Issue WHERE triggerObjectId = 'StockPackFirst' AND (status <> 'closed' OR ISNULL(resolutionType, '') <> 'noLongerValid'))
    do $$$AssertTrue(d [ "Ship first: ", d)
    set data = ##class(%DynamicObject).%FromJSON(x)
    do $$$AssertEquals(data.owner, "Pickers")
    do $$$AssertTrue(data.productId '= "" && (data.quantity > 0) && (data.expirationDate '= ""), "the lot is in issueData")
    // SCO's KPI task keeps the words on its next run.
    do $$$AssertStatusOK(##class(Packline.LotIssues).RunKpiTask())
    &sql(SELECT COUNT(*) INTO :same FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = 'StockPackFirst' AND (status <> 'closed' OR ISNULL(resolutionType, '') <> 'noLongerValid') AND NOT (description %STARTSWITH 'Ship first: '))
    do $$$AssertEquals(same, 0, "SCO's next KPI run keeps the words")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT %EXACT(triggerObjectId) AS kpi FROM SC_Data.Issue WHERE triggerType = 'KPI'")
    while rs.%Next() {
        do $$$AssertTrue(##class(%File).Exists("/opt/packline/kpi/"_rs.kpi_".json"), rs.kpi_" is a KPI in kpi/")
    }
}

/// Two runs of SCO's KPI task at once close lot issues whose lot is still in the KPI, as
/// "noLongerValid"; Packline's run (LotIssues.RunKpiTask, then Lots.ReopenBack) opens such an
/// issue again, so after a run no lot is without its open issue. Checked on the live issues
/// without closing any: the issues are the reviewer's, not the test's.
Method TestEveryLotKeepsItsIssue()
{
    do $$$AssertStatusOK(##class(Packline.LotIssues).RunKpiTask())
    do $$$AssertEquals(##class(Packline.LotIssues).Missing("StockExpiringRate", "TooLate"), 0, "every lot too late for stores has its issue")
    do $$$AssertEquals(##class(Packline.LotIssues).Missing("StockPackFirst", "PackFirst"), 0, "every pack-first lot too")
}

ClassMethod PythonNext(item As %String, qty As %Numeric = 0) As %String [ Language = python ]
{
    import iris, json
    from packline import lots, scdata
    data = scdata.load(iris)
    names = {p["uid"]: p["Name"] for p in data["products"]}
    rows = [r for r in data["productInventory"] if r["ProductId"] == item]
    return json.dumps(lots.next_answer(rows, item, "2026-12-11", 21, float(qty), names.get(item, item)), separators=(",", ":"))
}

}

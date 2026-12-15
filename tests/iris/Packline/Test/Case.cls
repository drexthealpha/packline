/// The base of every Packline test. The tests run in the live SC namespace, beside what a
/// reviewer has done on the pages (a call logged, a card ticked off, a setting changed), so
/// each test puts back what it found:
///   before each test, the Packline settings (^Packline) and the state of every Packline
///   issue in SCO (DO-, CALL-, HUM-, HUMO-, and the lot issues SCO's KPIs raise) are noted;
///   after it, the settings are set back, a DO- or CALL- issue the test made is deleted, and
///   every noted issue the test changed gets its old status, note and text back, and a date
///   a test wrote into a purchase order or shipment (a call's new date) is put back.
///   Zone readings a sensor sent outside the sample week (POST /zones/readings, as the README
///   walk does) are set aside during the test, so it meets the sample alone, and put back.
/// A test that needs a starting state (a call line still open) sets it itself, and this
/// puts the reviewer's state back after.
Class Packline.Test.Case Extends %UnitTest.TestCase
{

/// The settings a test may change.
Parameter SETTINGS = "WeatherBase,OutdoorIssue,HumidityThreshold,WarehouseTempC,Day21Ships,BasketNearDated,AsOf";

/// The dates a supplier call writes into SCO, put back as they were.
Parameter DATES = "PurchaseOrder.committedDeliveryDate,SupplyShipment.updatedEta";

/// The issue columns a test may change, put back as they were.
Parameter COLUMNS = "status,resolutionNote,resolutionType,resolutionUser,closeTime,lastUpdatedTime,description,severity,issueData";

Method OnBeforeOneTest(testname As %String) As %Status
{
    kill ^||PacklineTest
    // The answers the reviewer's calls have had (Packline.Actions.Answer).
    merge ^||PacklineTest("answers") = ^Packline("Answers")
    for i = 1:1:$length(..#SETTINGS, ",") {
        set g = $piece(..#SETTINGS, ",", i)
        if $data(^Packline(g)) # 10 set ^||PacklineTest("set", g) = ^Packline(g)
    }
    // Dates from supplier calls (Packline.SCO.Redate), as the reviewer left them.
    for i = 1:1:$length(..#DATES, ",") {
        set $lb(table, col) = $listfromstring($piece(..#DATES, ",", i), ".")
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_col_" AS d FROM SC_Data."_table_" WHERE "_col_" IS NOT NULL")
        while rs.%Next() { set ^||PacklineTest("date", table, rs.uid) = rs.d }
    }
    do ..SetAsideReadings()
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_..#COLUMNS_" FROM SC_Data.Issue WHERE "_..Where())
    while rs.%Next() {
        set row = ""
        for i = 1:1:$length(..#COLUMNS, ",") set row = row_$lb(rs.%GetData(i + 1))
        set ^||PacklineTest("issue", rs.uid) = row
    }
    quit $$$OK
}

Method OnAfterOneTest(testname As %String) As %Status
{
    kill ^Packline("Answers")
    merge ^Packline("Answers") = ^||PacklineTest("answers")
    for i = 1:1:$length(..#SETTINGS, ",") {
        set g = $piece(..#SETTINGS, ",", i)
        if $data(^||PacklineTest("set", g)) { set ^Packline(g) = ^||PacklineTest("set", g) } else { kill ^Packline(g) }
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_..#COLUMNS_" FROM SC_Data.Issue WHERE "_..Where())
    while rs.%Next() {
        set uid = rs.uid
        if '$data(^||PacklineTest("issue", uid), was) {
            // Made by the test: a "Do first" line or a call. (Other new issues, such as the
            // hourly check's, are not the test's to delete.)
            if ($extract(uid, 1, 3) = "DO-") || ($extract(uid, 1, 5) = "CALL-") set gone(uid) = ""
            continue
        }
        set now = ""
        for c = 1:1:$length(..#COLUMNS, ",") set now = now_$lb(rs.%GetData(c + 1))
        if now '= was set back(uid) = was
    }
    set uid = ""
    for { set uid = $order(gone(uid)) quit:uid=""  &sql(DELETE FROM SC_Data.Issue WHERE uid = :uid) }
    set sets = ""
    for c = 1:1:$length(..#COLUMNS, ",") set sets = sets_$select(c > 1: ", ", 1: "")_$piece(..#COLUMNS, ",", c)_" = ?"
    set st = ##class(%SQL.Statement).%New()
    $$$QuitOnError(st.%Prepare("UPDATE SC_Data.Issue SET "_sets_" WHERE uid = ?"))
    set uid = ""
    for {
        set uid = $order(back(uid), 1, was) quit:uid=""
        set args = $listlength(was) + 1
        for c = 1:1:$listlength(was) set args(c) = $listget(was, c)
        set args(args) = uid
        set res = st.%Execute(args...)
        if res.%SQLCODE < 0 do $$$AssertTrue(0, "could not put back "_uid_": "_res.%Message)
    }
    // A date a test wrote into a PO or shipment is put back (or cleared).
    for i = 1:1:$length(..#DATES, ",") {
        set $lb(table, col) = $listfromstring($piece(..#DATES, ",", i), ".")
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_col_" AS d FROM SC_Data."_table_" WHERE "_col_" IS NOT NULL")
        while rs.%Next() { set was = $get(^||PacklineTest("date", table, rs.uid)) if was '= rs.d set fix(table, rs.uid) = was }
        set uid = ""
        for {
            set uid = $order(^||PacklineTest("date", table, uid), 1, was) quit:uid=""
            set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT "_col_" AS d FROM SC_Data."_table_" WHERE uid = ?", uid)
            if rs.%Next() && (rs.d '= was) set fix(table, uid) = was
        }
        set uid = ""
        for {
            set uid = $order(fix(table, uid), 1, was) quit:uid=""
            set res = ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data."_table_" SET "_col_" = ? WHERE uid = ?", $select(was = "": "", 1: was), uid)
            if res.%SQLCODE < 0 do $$$AssertTrue(0, "could not put back "_table_" "_uid_": "_res.%Message)
        }
    }
    // What the reviewer did on the pages reads as before the test.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, status FROM SC_Data.Issue WHERE uid %STARTSWITH 'DO-' OR uid %STARTSWITH 'CALL-'")
    while rs.%Next() {
        if '$data(^||PacklineTest("issue", rs.uid), was) { do $$$AssertFailure(testname_" left "_rs.uid_" behind") continue }
        if $listget(was, 1) '= rs.status do $$$AssertTrue(0, testname_" left "_rs.uid_" "_rs.status_", was "_$listget(was, 1))
    }
    do ..PutBackReadings()
    kill ^||PacklineTest
    // The answers the reviewer's calls have had (Packline.Actions.Answer).
    merge ^||PacklineTest("answers") = ^Packline("Answers")
    quit $$$OK
}

/// The issues the tests can touch.
ClassMethod Where() As %String
{
    quit "uid %STARTSWITH 'DO-' OR uid %STARTSWITH 'CALL-' OR uid %STARTSWITH 'HUM-' OR uid %STARTSWITH 'HUMO-'"
        _" OR (triggerType = 'KPI' AND triggerObjectId IN ('StockExpiringRate', 'StockPackFirst'))"
}


/// The columns of a zone reading (SC_Data.ZoneReading), as Packline.Zones defines them.
Parameter READING = "uid,zoneId,zoneName,locationId,readingTime,relativeHumidity,temperatureC";

/// Sets aside every zone reading outside the sample (packline.zones: four zones, the 168
/// hours to Fri 11 Dec 06:00), such as the README walk's CANDY reading for 11 Dec 07:00.
ClassMethod SetAsideReadings()
{
    quit:'##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.ZoneReading")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT "_..#READING_" FROM SC_Data.ZoneReading"
        _" WHERE readingTime > '2026-12-11 06:00:00' OR readingTime < '2026-12-04 07:00:00' OR zoneId NOT IN ('DOCK', 'CANDY', 'COOKIE', 'CHOC')")
    while rs.%Next() {
        set row = ""
        for c = 1:1:$length(..#READING, ",") set row = row_$lb(rs.%GetData(c))
        set ^||PacklineTest("reading", rs.uid) = row
    }
    set uid = ""
    for { set uid = $order(^||PacklineTest("reading", uid)) quit:uid=""  &sql(DELETE FROM SC_Data.ZoneReading WHERE uid = :uid) }
}

/// Puts back the readings SetAsideReadings set aside (one the test wrote with that uid goes).
Method PutBackReadings()
{
    set uid = ""
    for {
        set uid = $order(^||PacklineTest("reading", uid), 1, row) quit:uid=""
        &sql(DELETE FROM SC_Data.ZoneReading WHERE uid = :uid)
        set args = $listlength(row)
        for c = 1:1:args set args(c) = $listget(row, c)
        set res = ##class(%SQL.Statement).%ExecDirect(, "INSERT INTO SC_Data.ZoneReading ("_..#READING_") VALUES (?, ?, ?, ?, ?, ?, ?)", args...)
        if res.%SQLCODE < 0 do $$$AssertTrue(0, "could not put back zone reading "_uid_": "_res.%Message)
    }
}

}

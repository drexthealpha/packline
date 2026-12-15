/// The base of every Packline test. The tests run in the live SC namespace, beside what a
/// reviewer has done on the pages (sensor readings sent, a call logged, a card ticked off),
/// so they keep to records of their own and never hide or change the reviewer's:
///   each test runs in a sandbox (Packline.Actions.Sandbox): the plan lines it files, ticks
///   or calls about are its own "DOTEST-" issues, and a call's answers are kept in a
///   process-private global, so the reviewer's "DO-" lines and answers are not touched;
///   the damp-air and weather tests use locations of their own (LOC-TEST-HUM, ...);
///   before each test, every SCO issue, the Packline settings (^Packline), the call answers
///   and the dates a call writes into SCO are noted; after it, the test's own issues
///   (DOTEST-, and the CALL- issues it logged) are deleted, a setting or date it changed is
///   put back, and an issue it did not create that has changed fails the test (and is put
///   back). scripts/test-iris.sh checks the whole run the same way from outside.
/// A test that needs a starting state (a call line still open) gets it from the sandbox,
/// which starts empty: no line ticked, no answer yet, as on a fresh install.
Class Packline.Test.Case Extends %UnitTest.TestCase
{

/// The settings a test may change.
Parameter SETTINGS = "WeatherBase,OutdoorIssue,HumidityThreshold,SetPointC,Day21Ships,BasketNearDated,AsOf";

/// The dates a supplier call writes into SCO, put back as they were.
Parameter DATES = "PurchaseOrder.committedDeliveryDate,SupplyShipment.updatedEta";

/// The issue columns noted before each test, compared and put back after it.
Parameter COLUMNS = "status,resolutionNote,resolutionType,resolutionUser,closeTime,lastUpdatedTime,description,severity,issueData";

Method OnBeforeOneTest(testname As %String) As %Status
{
    kill ^||PacklineTest
    do ##class(Packline.Actions).Sandbox(1)
    // The answers the reviewer's calls have had (Packline.Actions.Answer): compared after.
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
    set ^||PacklineTest("start") = $zdatetime($ztimestamp, 3)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_..#COLUMNS_" FROM SC_Data.Issue")
    while rs.%Next() {
        set row = ""
        for i = 1:1:$length(..#COLUMNS, ",") set row = row_$lb(rs.%GetData(i + 1))
        set ^||PacklineTest("issue", rs.uid) = row
    }
    quit $$$OK
}

Method OnAfterOneTest(testname As %String) As %Status
{
    do ##class(Packline.Actions).Sandbox(0)
    // The reviewer's call answers: a test keeps its own in the sandbox.
    if ..Differ() {
        do $$$AssertFailure(testname_" changed the call answers in ^Packline(""Answers"")")
        kill ^Packline("Answers") merge ^Packline("Answers") = ^||PacklineTest("answers")
    }
    for i = 1:1:$length(..#SETTINGS, ",") {
        set g = $piece(..#SETTINGS, ",", i)
        if $data(^||PacklineTest("set", g)) { set ^Packline(g) = ^||PacklineTest("set", g) } else { kill ^Packline(g) }
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, "_..#COLUMNS_" FROM SC_Data.Issue")
    while rs.%Next() {
        set uid = rs.uid
        if '$data(^||PacklineTest("issue", uid), was) {
            // The test's own: its sandbox lines, and the calls it logged (closed by this user).
            if $extract(uid, 1, 7) = "DOTEST-" set gone(uid) = "" continue
            if ($extract(uid, 1, 5) = "CALL-") && (rs.resolutionNote [ ("by "_$username)) set gone(uid) = "" continue
            // Anything else is not the test's to delete (an hourly check's issue, say).
            do $$$LogMessage("new issue during "_testname_", left as it is: "_uid)
            continue
        }
        // What a reviewer sees of an issue: open or closed, how, when, how severe, its text.
        // (SCO's own workflow may update the rest of a live issue while the tests run.)
        set now = $lb(rs.status, rs.resolutionType, rs.closeTime, rs.severity, rs.description)
        if now '= $lb($list(was, 1), $list(was, 3), $list(was, 5), $list(was, 8), $list(was, 7)) {
            set back(uid) = was
            do $$$AssertFailure(testname_" changed issue "_uid_" ("_$listget(was, 1)_" -> "_rs.status_"), which it did not create")
        }
    }
    set uid = ""
    for { set uid = $order(gone(uid)) quit:uid=""  do ##class(Packline.Test.Workflow).DeleteIssue(uid) }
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
    kill ^||PacklineTest
    quit $$$OK
}

/// 1 when the call answers differ from those noted before the test.
ClassMethod Differ() As %Boolean
{
    kill a, b
    merge a = ^Packline("Answers"), b = ^||PacklineTest("answers")
    set x = "a", y = "b"
    for {
        set x = $query(@x), y = $query(@y)
        quit:(x = "")||(y = "")
        return:($piece(x, "(", 2, *) '= $piece(y, "(", 2, *))||(@x '= @y) 1
    }
    quit (x '= "") || (y '= "")
}

/// How many zone readings a sensor sent to the warehouse (POST /zones/readings, as the
/// README walk does). The tests leave them where they are; a check that needs the generated
/// sample week alone says so and checks what it can.
ClassMethod SentReadings() As %Integer
{
    set n = 0, rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ZoneReading WHERE locationId = 'LOC-WARE-001'")
    while rs.%Next() { set:$data(^Packline("ZoneFeed", rs.uid)) n = n + 1 }
    quit n
}

/// The sample spell starting at `start` among a zone's spells (GET /zones), or "".
ClassMethod Spell(zone As %DynamicObject, start As %String) As %DynamicObject
{
    set it = zone.spells.%GetIterator()
    while it.%GetNext(, .s) { return:s.start=start s }
    quit ""
}

}

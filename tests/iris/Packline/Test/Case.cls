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
/// Each test also runs on the fixture data of a fresh install, whatever a reviewer did first
/// (the README walk, the reviewer commands): every PO or shipment date a supplier call
/// changed is set back to its value at install for the test and to the reviewer's after it;
/// calls logged in the sandbox are its own CALLTEST- issues, so the reviewer's CALL- issues
/// are not counted; Packline's today is the contest's Fri 11 Dec in the test's process; and
/// the date changes a test's calls note (Packline_Data.DateChange) are deleted after it.
Class Packline.Test.Case Extends %UnitTest.TestCase
{

/// The settings a test may change.
Parameter SETTINGS = "OutdoorIssue,Dehumidifier,HumidityThreshold,SetPointC,Day21Ships,BasketNearDated,AsOf";

/// The dates a supplier call writes into SCO, put back as they were.
Parameter DATES = "PurchaseOrder.committedDeliveryDate,SupplyShipment.updatedEta";

/// The issue columns noted before each test, compared and put back after it.
Parameter COLUMNS = "status,resolutionNote,resolutionType,resolutionUser,closeTime,lastUpdatedTime,description,severity,issueData";

Method OnBeforeOneTest(testname As %String) As %Status
{
    kill ^||PacklineTest, ^||PacklineSetting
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
    // The fixture: each record a supplier call has redated gets its value at install (the
    // first change's old value) for this test; the dates noted above go back after it.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT objectName, field, recordUid, oldValue FROM Packline_Data.DateChange WHERE ID IN (SELECT MIN(ID) FROM Packline_Data.DateChange GROUP BY recordUid, field)")
    while rs.%Next() {
        continue:'$listfind($listfromstring(..#DATES), rs.objectName_"."_rs.field)
        // Through SCO's data API, as an Undo writes it (Packline.SCO.UndoDate).
        set sc = ##class(Packline.SCO).WriteDate($select(rs.objectName = "PurchaseOrder": "PO", 1: "shipment"), rs.recordUid, rs.field, rs.oldValue)
        if $$$ISERR(sc) do $$$LogMessage("could not set "_rs.recordUid_" to its install date: "_$system.Status.GetErrorText(sc))
    }
    &sql(SELECT MAX(ID) INTO :lastChange FROM Packline_Data.DateChange)
    set ^||PacklineTest("dateChange") = +$get(lastChange)
    // Packline's today, as on a fresh install (./setup.sh --today moves the live one).
    set ^||PacklineSetting("AsOf") = ##class(Packline.Today).#SNAPSHOT
    set ^||PacklineTest("start") = $zdatetime($ztimestamp, 3)
    // SCO's workflow runs (issue analyses) from here on: a run for an issue the test deletes
    // is the test's own (SettleWorkflows).
    &sql(SELECT MAX(ID) INTO :lastRun FROM SC_Core_Data_Internal.IssueAnalysis)
    set ^||PacklineTest("analysis") = +$get(lastRun)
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
    kill ^||PacklineSetting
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
            if ($extract(uid, 1, 7) = "DOTEST-") || ($extract(uid, 1, 9) = "CALLTEST-") set gone(uid) = "" continue
            if ($extract(uid, 1, 5) = "CALL-") && (rs.resolutionNote [ ("by "_$username)) set gone(uid) = "" continue
            // Anything else is not the test's to delete (an hourly check's issue, say).
            do $$$LogMessage("new issue during "_testname_", left as it is: "_uid)
            continue
        }
        // What a reviewer sees of an issue: open or closed, how, when, how severe, its text.
        // (SCO's own workflow may update the rest of a live issue while the tests run.)
        // SCO's own workflow moves a new issue from open to workflow on its own, while a test
        // runs: both are open to Sam (the Issues page shows "open"), so that is no change.
        set now = $lb(..SamStatus(rs.status), rs.resolutionType, rs.closeTime, rs.severity, rs.description)
        if now '= $lb(..SamStatus($list(was, 1)), $list(was, 3), $list(was, 5), $list(was, 8), $list(was, 7)) {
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
    // The date changes the test's calls noted: the reviewer's Undo list stays their own.
    set lastChange = ^||PacklineTest("dateChange")
    &sql(DELETE FROM Packline_Data.DateChange WHERE ID > :lastChange)
    do ..SettleWorkflows(^||PacklineTest("analysis"))
    kill ^||PacklineTest
    quit $$$OK
}

/// A last sweep after each test (and after the whole run): SCO analysis runs after id `after`
/// whose issue no longer exists. DeleteIssue leaves none; this catches one SCO's own minute
/// task (AnalyzeAllNewIssues) might add in the instant an issue is deleted. A queued run
/// ("created") of a missing issue can never finish: SCO's "Queue Issue Analysis" service would
/// hand it to "Run Issue Analysis" every 3 seconds, and each try logs two production errors
/// ("Object to Load not found, class 'SC.Data.Issue'"). So it is deleted at once, never waited
/// for. Only a run already executing is waited for (up to 90 s) before it goes.
/// Runs of issues that still exist (the reviewer's) are left alone.
ClassMethod SettleWorkflows(after As %Integer)
{
    set orphans = "FROM SC_Core_Data_Internal.IssueAnalysis a WHERE a.ID > ? AND NOT EXISTS (SELECT 1 FROM SC_Data.Issue i WHERE i.ID = a.issueId)"
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT a.ID AS id "_orphans_" AND a.status = 'created'", after)
    while rs.%Next() { do ##class(Packline.Test.Workflow).DeleteAnalysis(rs.id) }
    set end = $zh + 90
    for {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n "_orphans_" AND a.status IN ('in progress', 'running custom bp')", after)
        quit:'(rs.%Next() && rs.n)||($zh > end)
        hang 1
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT a.ID AS id "_orphans, after)
    while rs.%Next() { do ##class(Packline.Test.Workflow).DeleteAnalysis(rs.id) }
}

/// Deletes a test's issue so that SCO never runs an analysis on it once it is gone. An issue a
/// KPI raised carries the KPI's analysis process (processName), and SCO's own minute task
/// (AnalyzeAllNewIssues) queues a run for every open issue that has one and no run yet; the
/// queue service then picks queued runs every 3 seconds. A queued run whose issue is gone is
/// retried every 3 seconds, two production errors each time, until someone deletes it; a run
/// that is executing when its issue goes fails with the same errors. So, in this order:
///   1 the issue loses its process name: SCO's minute task starts nothing new for it;
///   2 its queued runs are marked "terminated" (SCO's status for a run that will not run; the
///     queue service skips them), as Packline.Workflow.Stop does when Sam closes an issue;
///   3 a run already executing is let finish (up to 120 s), and one waiting for Sam's choice is
///     ended by closing the issue through SCO, as Sam would;
///   4 the runs, their options and their workflow tasks go, then the issue, then any run that
///     appeared meanwhile.
ClassMethod DeleteIssue(uid As %String)
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.Issue WHERE uid = ?", uid)
    quit:'rs.%Next()
    set id = rs.ID, runs = "FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = ?"
    do ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Data.Issue SET processName = NULL WHERE ID = ?", id)
    do ##class(%SQL.Statement).%ExecDirect(, "UPDATE SC_Core_Data_Internal.IssueAnalysis SET status = 'terminated', statusMessage = 'Test issue deleted before its run started.' WHERE issueId = ? AND status = 'created'", id)
    set end = $zh + 120
    for {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n "_runs_" AND status IN ('in progress', 'running custom bp')", id)
        quit:'(rs.%Next() && rs.n)||($zh > end)
        hang 1
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n "_runs_" AND status = 'workflow'", id)
    if rs.%Next() && rs.n {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE ID = ?", id)
        do:rs.%Next()&&(rs.status '= "closed") ##class(Packline.SCO).CloseIssue(uid, "unit test")
    }
    for pass = 1, 2 {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, workflowId "_runs, id)
        while rs.%Next() {
            do:rs.workflowId'="" ##class(EnsLib.Workflow.TaskResponse).%DeleteId(rs.workflowId)
            do ##class(Packline.Test.Workflow).DeleteAnalysis(rs.ID)
        }
        do:pass=1 ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.Issue WHERE ID = ?", id)
    }
}

/// DeleteIssue for every issue a query picks: sql selects the uids, args its arguments.
ClassMethod DeleteIssues(sql As %String, args...)
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, args...)
    while rs.%Next() { set uids(rs.%GetData(1)) = "" }
    set uid = ""
    for { set uid = $order(uids(uid)) quit:uid=""  do ..DeleteIssue(uid) }
}

/// An issue's status as Sam reads it: "workflow" (SCO's analysis running) is still open.
ClassMethod SamStatus(status As %String) As %String
{
    quit $select(status = "workflow": "open", 1: status)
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
/// README walk does). The tests leave them where they are; a check that needs a fresh
/// install's empty feed says so and checks what it can.
ClassMethod SentReadings() As %Integer
{
    // Not Packline's generated sample readings (source "sample"), which setup loads.
    set n = 0, rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ZoneReading WHERE locationId = 'LOC-WARE-001' AND (source IS NULL OR source <> 'sample')")
    while rs.%Next() { set n = n + 1 }
    quit n
}

/// 1 when all the connections Community Edition's licence allows (8) are in use, by signed-in
/// browsers say. scripts/test-iris.sh runs the tests in an emergency terminal session
/// (iris session -B), which needs none, so the run never waits for them; only the two checks
/// below that need one more connection are then skipped, and say why.
ClassMethod AllConnectionsInUse() As %Boolean
{
    quit $System.License.InstanceConnections() >= $System.License.KeyEnforcedUnits()
}

/// 1 when this process can start a background job, as a production update does to restart a
/// business host. At the licence limit a job started from the emergency session gets no
/// connection and does not start.
ClassMethod CanStartJob() As %Boolean
{
    job ##class(Packline.Test.Case).Noop()::5
    quit $test
}

ClassMethod Noop()
{
    quit
}

/// Ends the IRIS web session that a test's request object holds (its session cookie for the
/// web application of path), with IRIS's own IRISLogout=end. Community Edition serves at
/// most 8 web connections at once, and a session left open keeps one until it times out
/// (15 minutes), so every test that goes through the web gateway ends what it opened.
ClassMethod EndSession(req As %Net.HttpRequest, path As %String)
{
    set req.Username = "", req.Password = "", req.ContentType = ""
    do req.EntityBody.Clear()
    do req.Get($piece(path, "?")_"?IRISLogout=end")
}

}

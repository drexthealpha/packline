/// Task 3 in SCO's own terms: the forecast goes into SCO's data model through SCO's bulk
/// upload (Data Integration), and each damp-air issue gets its SOP, an SCO issue-analysis
/// business process. Both are run by SCO's production, so the tests wait for it (its queue
/// service picks up work every 30 s). Each test works on its own rows (location
/// LOC-PACKLINE-TEST, issue HUM-LOC-PACKLINE-TEST-...) and deletes them again by id, so the
/// warehouse's rows in SCO are never touched. Run with scripts/test-iris.sh.
Class Packline.Test.Workflow Extends Packline.Test.Case
{

Parameter LOC = "LOC-PACKLINE-TEST";

/// The readings sent through SCO's bulk upload land in SC_Data.WeatherReading, every row.
Method TestForecastThroughSCOBulkUpload()
{
    set rows = ##class(Packline.Humidity).Rows(), loc = ..#LOC
    set n = ##class(%DynamicArray).%FromJSON(rows).%Size()
    do $$$AssertTrue(n > 0, n_" readings to send")
    do $$$AssertStatusOK(##class(Packline.WeatherUpload).Send(rows, loc, "test", .id, 0))
    do $$$AssertTrue(id '= "", "SCO gave an upload id")
    // SCO reports Received, then "in progress", then complete: wait for the end, not a step.
    set st = ##class(Packline.WeatherUpload).Wait(id)
    do $$$AssertEquals($select($isobject(st): st.status, 1: ""), "complete", "SCO's production loaded the file")
    if $isobject(st) {
        do $$$AssertEquals(+st.uploadDetails.totalRecords, n, "every reading")
        do $$$AssertEquals(+st.uploadDetails.failedRecords, 0, "no row refused")
    }
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = :loc AND source = 'test')
    do $$$AssertEquals(m, n, "SC_Data.WeatherReading holds the same hours")
    do ..DeleteUpload(id)
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = :loc)
    do $$$AssertEquals(m, 0, "the test's rows are gone again")
}

/// Deletes the test's readings (uid: location-time) and SCO's record of the upload (uid: the
/// upload id) once SCO is done with it.
ClassMethod DeleteUpload(id As %String)
{
    set like = ..#LOC_"-"
    &sql(DELETE FROM SC_Data.WeatherReading WHERE uid %STARTSWITH :like)
    quit:id=""
    for t = "BulkUpload", "BulkUploadRequests", "BulkUploadDetails", "BulkUploadErrors" {
        do ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Core_Data_Internal."_t_" WHERE uid = ?", id)
    }
}

/// The SOP's words for a spell: why, the risk, and three options, the first recommended.
Method TestSopText()
{
    set sop = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).Text("{""start"":""2030-01-07T12:00"",""end"":""2030-01-07T15:00"",""peak"":82}"))
    do $$$AssertTrue(sop.rootCause [ "82%", "root cause names the peak")
    do $$$AssertEquals(sop.options.%Size(), 3, "three options")
    do $$$AssertEquals(sop.options.%Get(0).name, "Seal the dock")
    do $$$AssertEquals(sop.options.%Get(0).recommended, 1, "the first is recommended")
}

/// A damp-air issue gets its SOP in SCO: SCO's issue analysis runs Packline.DampAirSOP and
/// keeps the root cause, recommendation and options on the issue. The test files its own
/// damp-air issue (a spell in 2030), so the warehouse's issues get no extra analysis.
Method TestDampIssueGetsItsSop()
{
    set uid = "HUM-"_..#LOC_"-20300107T1200"
    do ..DeleteIssue(uid)
    do $$$AssertStatusOK(##class(Packline.Humidity).NewIssue(uid, "Damp air Mon 7 Jan 2030, 12:00-16:00: unit test", 2, "Location", "LOC-WARE-001", "PacklineUnitTest", "Warehouse floor", "test", "{""start"":""2030-01-07T12:00"",""end"":""2030-01-07T15:00"",""peak"":82}", "API"))
    do $$$AssertStatusOK(##class(Packline.Workflow).Start(uid))
    // SCO's own jobs pick the analysis up and later mark it completed on their schedule:
    // measured from 30 s to about 4 minutes, so this waits up to 6.
    for i = 1:1:180 {
        set a = ##class(Packline.Workflow).Latest(uid)
        quit:$isobject(a)&&$listfind($lb("completed", "failed", "terminated"), a.status)
        hang 2
    }
    do $$$AssertEquals($select($isobject(a): a.status, 1: ""), "completed", "SCO ran the SOP for "_uid)
    if $isobject(a) {
        do $$$AssertEquals(a.process, "Packline.DampAirSOP")
        do $$$AssertEquals(a.options.%Size(), 3, "three options kept on the issue")
        do $$$AssertTrue(a.rootCause [ "82%", "a root cause from the spell")
    }
    do ..DeleteIssue(uid)
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(n, 0, "the test's issue is gone again")
}

/// Deletes an issue with its analyses and their options (by id).
ClassMethod DeleteIssue(uid As %String)
{
    &sql(SELECT ID INTO :issueId FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = ?", issueId)
    while rs.%Next() { do ..DeleteAnalysis(rs.ID) }
    &sql(DELETE FROM SC_Data.Issue WHERE ID = :issueId)
}

/// The SOP runs a test set off on the warehouse's own issues (changing a setting re-checks
/// them): waits until SCO's production has finished each analysis after id `afterId` (up to
/// 90 s), then deletes them, so each issue's latest analysis is the one from before the test.
ClassMethod DeleteAnalysesAfter(afterId As %Integer)
{
    set end = $zh + 90
    for {
        &sql(SELECT COUNT(*) INTO :busy FROM SC_Core_Data_Internal.IssueAnalysis WHERE ID > :afterId AND status IN ('created', 'in progress', 'running custom bp'))
        quit:'busy||($zh>end)
        hang 1
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Core_Data_Internal.IssueAnalysis WHERE ID > ?", afterId)
    while rs.%Next() { do ..DeleteAnalysis(rs.ID) }
}

/// Deletes one analysis and its options.
ClassMethod DeleteAnalysis(id As %Integer)
{
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(id)
    if $isobject(a) {
        for i = 1:1:a.scenarios.Count() {
            set s = a.scenarios.GetAt(i)
            do:$isobject(s) s.%DeleteId(s.%Id())
        }
    }
    kill a
    do ##class(SC.Core.Data.Internal.IssueAnalysis).%DeleteId(id)
}

}

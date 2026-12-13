/// Task 3 in SCO's own terms: the forecast goes into SCO's data model through SCO's bulk
/// upload (Data Integration), and each damp-air issue gets its SOP, an SCO issue-analysis
/// business process. Both are run by SCO's production, so the tests wait for it (up to a
/// minute and a half). Run with scripts/test-iris.sh.
Class Packline.Test.Workflow Extends %UnitTest.TestCase
{

/// The readings sent through SCO's bulk upload land in SC_Data.WeatherReading, every row.
Method TestForecastThroughSCOBulkUpload()
{
    set rows = ##class(Packline.Humidity).Rows()
    set n = ##class(%DynamicArray).%FromJSON(rows).%Size()
    do $$$AssertTrue(n > 0, n_" readings to send")
    do $$$AssertStatusOK(##class(Packline.WeatherUpload).Send(rows, "LOC-WARE-001", "test", .id))
    do $$$AssertTrue(id '= "", "SCO gave an upload id")
    for i = 1:1:45 {
        set st = ##class(Packline.WeatherUpload).LastStatus()
        quit:$isobject(st)&&(st.status'="Received")&&(st.status'="")&&(st.status'="processing")
        hang 2
    }
    do $$$AssertEquals(st.status, "complete", "SCO's production loaded the file")
    do $$$AssertEquals(+st.uploadDetails.totalRecords, n, "every reading")
    do $$$AssertEquals(+st.uploadDetails.failedRecords, 0, "no row refused")
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = 'LOC-WARE-001' AND source = 'test')
    do $$$AssertEquals(m, n, "SC_Data.WeatherReading holds the same hours")
    // Put the warehouse's own source back.
    do ##class(Packline.Humidity).Ingest()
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
/// keeps the root cause, recommendation and options on the issue.
Method TestDampIssueGetsItsSop()
{
    &sql(SELECT TOP 1 uid INTO :uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'HUM-LOC-WARE-001-' AND status <> 'closed')
    if SQLCODE {
        do $$$AssertSkipped("no open damp-air issue in this forecast")
        quit
    }
    do $$$AssertStatusOK(##class(Packline.Workflow).Start(uid))
    for i = 1:1:45 {
        set a = ##class(Packline.Workflow).Latest(uid)
        quit:$isobject(a)&&$listfind($lb("completed", "failed"), a.status)
        hang 2
    }
    do $$$AssertEquals(a.status, "completed", "SCO ran the SOP for "_uid)
    do $$$AssertEquals(a.process, "Packline.DampAirSOP")
    do $$$AssertEquals(a.options.%Size(), 3, "three options kept on the issue")
    do $$$AssertTrue(a.rootCause '= "", "a root cause")
}

}

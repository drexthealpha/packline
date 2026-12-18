/// Task 3 in SCO's own terms: the forecast goes into SCO's data model through an SCO Data
/// Integration pipeline in SCO's production (Packline.Integration: business service, business
/// operation with the HTTP outbound adapter, message, DTL, business process), and each issue
/// Packline words gets its SOP, an SCO issue-analysis business process. Both are run by SCO's
/// production, so the tests wait for it. Each test works on its own rows (location
/// LOC-PACKLINE-TEST, issue HUM-LOC-PACKLINE-TEST-...) and deletes them again by id, so the
/// warehouse's rows in SCO are never touched. Run with scripts/test-iris.sh.
Class Packline.Test.Workflow Extends Packline.Test.Case
{

Parameter LOC = "LOC-PACKLINE-TEST";

/// The pipeline is in SCO's production, enabled: its service, its file source, its HTTP
/// operation, its process; the operation fetches with the standard HTTP outbound adapter and the
/// file source loads with the standard File inbound adapter.
Method TestPipelineIsInTheProduction()
{
    set prod = ##class(Ens.Config.Production).%OpenId(##class(Ens.Director).GetActiveProductionName())
    for name = "Packline.Integration.BS.WeatherService", "Packline.Integration.BS.WeatherFileService", "Packline.Integration.BO.WeatherOperation", "Packline.Integration.BP.WeatherProcess" {
        set found = 0
        for i = 1:1:prod.Items.Count() { if (prod.Items.GetAt(i).Name = name) && prod.Items.GetAt(i).Enabled { set found = 1 } }
        do $$$AssertTrue(found, name_" is enabled in the production")
    }
    do $$$AssertEquals($parameter("Packline.Integration.BO.WeatherOperation", "ADAPTER"), "EnsLib.HTTP.OutboundAdapter", "the fetch uses the HTTP outbound adapter")
    do $$$AssertEquals($parameter("Packline.Integration.BS.WeatherFileService", "ADAPTER"), "EnsLib.File.InboundAdapter", "the load goes through a Data Integration file source")
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("Packline.Integration.DTL.WeatherTransformation"), "the DTL is compiled")
}

/// The forecast in use is the operation's production setting; choosing the one in use again
/// changes nothing and keeps it.
Method TestForecastIsAProductionSetting()
{
    set now = ##class(Packline.Humidity).Forecast()
    do $$$AssertTrue($listfind($lb("live", "recorded"), now), "live or recorded: "_now)
    do $$$AssertEquals(##class(Packline.WeatherIntegration).Setting("Forecast"), $select(now = "live": "Live", 1: "Recorded"), "read from the production's setting")
    do $$$AssertStatusOK(##class(Packline.WeatherIntegration).UseForecast(now), "the choice goes through the pipeline")
    do $$$AssertEquals(##class(Packline.Humidity).Forecast(), now, "and stays")
}

/// One run of the pipeline for a location of its own: the operation fetches the forecast (the
/// one in use), every hour lands in SC_Data.WeatherReading, and a second run updates the same
/// hours in place (the process upserts by uid).
Method TestForecastThroughSCODataIntegration()
{
    set loc = ..#LOC
    set w = ##class(%DynamicArray).%FromJSON(##class(Packline.Humidity).Warehouses()).%Get(0)
    do $$$AssertStatusOK(##class(Packline.WeatherIntegration).Load(loc, w.lat, w.lon, 0, 0, .out))
    do $$$AssertTrue($isobject(out) && (out.fetchError = "") && (out.loadError = ""), "fetched and loaded: "_$select($isobject(out): out.fetchError_out.loadError, 1: "no answer"))
    set n = $select($isobject(out): out.hours, 1: 0)
    do $$$AssertTrue(n > 100, n_" hours fetched")
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = :loc)
    do $$$AssertEquals(m, n, "SC_Data.WeatherReading holds the same hours")
    do $$$AssertStatusOK(##class(Packline.WeatherIntegration).Load(loc, w.lat, w.lon, 0, 0, .out))
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = :loc)
    do $$$AssertEquals(m, n, "a second run updates the same hours")
    // Each fetch is a message in the production's trace, from the service to the operation.
    &sql(SELECT COUNT(*) INTO :msgs FROM Ens.MessageHeader WHERE SourceConfigName = 'Packline.Integration.BS.WeatherService' AND TargetConfigName = 'Packline.Integration.BO.WeatherOperation')
    do $$$AssertTrue(msgs >= 2, msgs_" fetch messages in the trace")
    // Each load comes from the file source: hour messages from it to the business process.
    &sql(SELECT COUNT(*) INTO :hrs FROM Ens.MessageHeader WHERE SourceConfigName = 'Packline.Integration.BS.WeatherFileService' AND TargetConfigName = 'Packline.Integration.BP.WeatherProcess')
    do $$$AssertTrue(hrs >= (2 * n), hrs_" hour messages from the file source")
    // The weather folder is empty again: each file is deleted once loaded.
    set rs = ##class(%ResultSet).%New("%File:FileSet") do rs.Execute(^Packline("WeatherDir"), "*.json*")
    set left = 0 while rs.Next() { set left = left + 1 }
    do $$$AssertEquals(left, 0, "no forecast file left in "_^Packline("WeatherDir"))
    do ..DeleteRows()
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.WeatherReading WHERE locationId = :loc)
    do $$$AssertEquals(m, 0, "the test's rows are gone again")
}

/// The hours of a recorded payload, as the service reads them, moved by whole days on demand.
Method TestHoursFromPayload()
{
    set f = ##class(%Stream.FileCharacter).%New()
    do f.LinkToFile("/opt/packline/tests/fixtures/nws-hourly-ctp-109-38-2026-12-10.json")
    set h = ##class(%DynamicObject).%FromJSON(##class(Packline.WeatherIntegration).Hours(f.Read(f.Size + 1), 1))
    do $$$AssertEquals(h.rows.%Size(), 156, "156 hours")
    do $$$AssertEquals($extract(h.rows.%Get(0).time, 1, 10), "2026-12-11", "moved one day")
    do $$$AssertTrue(h.issued '= "", "when it was issued")
    set none = ##class(%DynamicObject).%FromJSON(##class(Packline.WeatherIntegration).Hours("not json"))
    do $$$AssertEquals(none.rows.%Size(), 0, "not a forecast: no hours")
}

/// Deletes the test's readings (uid: location-time).
ClassMethod DeleteRows()
{
    set like = ..#LOC_"-"
    &sql(DELETE FROM SC_Data.WeatherReading WHERE uid %STARTSWITH :like)
}

/// The SOP's words for a spell: why, the risk, and three options. 82% at the 12 °C set point
/// is 56% at 18 °C, under the damp line, so warming the room (option 2) is the one recommended.
Method TestSopText()
{
    set sop = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).Text("{""start"":""2030-01-07T12:00"",""end"":""2030-01-07T15:00"",""peak"":82}"))
    do $$$AssertTrue(sop.rootCause [ "82%", "root cause names the peak")
    do $$$AssertEquals(sop.options.%Size(), 3, "three options")
    do $$$AssertEquals(sop.options.%Get(0).name, "Seal the dock")
    do $$$AssertEquals(sop.options.%Get(0).recommended, 0, "sealing the dock alone is not the recommended one")
    do $$$AssertEquals(sop.options.%Get(1).recommended, 1, "warming the room is recommended: it brings 82% under the line")
    do $$$AssertTrue(sop.options.%Get(1).description [ "56%", sop.options.%Get(1).description)
}

/// The lot and late-supplier issues get their own SOPs: each is an SCO issue-analysis business
/// process in the production, the issue kinds map onto them, and the words have three options.
Method TestLotAndSupplierSops()
{
    set prod = ##class(Ens.Config.Production).%OpenId(##class(Ens.Director).GetActiveProductionName())
    for name = "Packline.DampAirSOP", "Packline.ExpiringLotSOP", "Packline.LateSupplierSOP" {
        do $$$AssertTrue($isobject(prod.FindItemByConfigName(name)), name_" is in the production")
    }
    do $$$AssertEquals(##class(Packline.Workflow).ProcessFor("X", "StockExpiringRate"), "Packline.ExpiringLotSOP")
    do $$$AssertEquals(##class(Packline.Workflow).ProcessFor("X", "StockPackFirst"), "Packline.ExpiringLotSOP")
    do $$$AssertEquals(##class(Packline.Workflow).ProcessFor("DO-2026-12-11-call-SUP-0005"), "Packline.LateSupplierSOP")
    do $$$AssertEquals(##class(Packline.Workflow).ProcessFor("DO-2026-12-11-chase"), "Packline.LateSupplierSOP")
    do $$$AssertEquals(##class(Packline.Workflow).ProcessFor("DO-2026-12-11-pull"), "", "pulling expired stock has no SOP")
    set lot = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("lot", "X", "{""productId"":""PART004"",""quantity"":150,""expirationDate"":""2026-12-15""}", "", "StockExpiringRate"))
    do $$$AssertEquals(lot.options.%Size(), 3, "three options for a lot")
    do $$$AssertEquals(lot.options.%Get(0).name, "Mark it down")
    do $$$AssertTrue(lot.rootCause [ "150 Gingerbread", "the why names the lot: "_lot.rootCause)
    set call = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("supplier", "DO-2026-12-11-call-SUP-0005", "{}", "Call Prairie Crunch Snacks (Very poor): 11 POs due."))
    do $$$AssertEquals(call.options.%Get(0).name, "Call and log the dates")
    do $$$AssertTrue(call.rootCause [ "Prairie Crunch", "the why is the issue's own text")
}

/// The SOPs make their decisions in steps of their own, which SCO's process editor and each
/// run's trace show: the lot process switches on the KPI and the days left, the supplier
/// process on chase or call, the damp process on zone or forecast, and each sets the urgency
/// from the severity. The words then follow the path the process chose.
Method TestSopDecisionsAreProcessSteps()
{
    for name = "Packline.DampAirSOP", "Packline.ExpiringLotSOP", "Packline.LateSupplierSOP" {
        set x = ##class(%Dictionary.CompiledXData).%OpenId(name_"||BPL")
        do $$$AssertTrue($isobject(x), name_" has its BPL")
        continue:'$isobject(x)
        set bpl = x.Data.Read(100000)
        do $$$AssertTrue((bpl [ "<if ") || (bpl [ "<switch"), name_" decides in its own steps")
        do $$$AssertTrue(bpl [ "context.analysis.urgency", name_" sets the urgency itself")
        do $$$AssertTrue(bpl [ "context.path", name_" passes the path it chose to the words")
    }
    set data = "{""productId"":""PART004"",""quantity"":150,""expirationDate"":""2026-12-30""}"
    set now = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("lot", "X", data, "", "StockExpiringRate", "", "markDownNow"))
    set later = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("lot", "X", data, "", "StockExpiringRate", "", "markDown"))
    do $$$AssertTrue(now.recommendation [ "this week", "the mark-down-now path: "_now.recommendation)
    do $$$AssertTrue(later.recommendation '[ "this week", "the later path: "_later.recommendation)
    set first = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("lot", "X", data, "", "StockExpiringRate", "", "packFirst"))
    do $$$AssertEquals(first.options.%Get(0).name, "Pick this lot first")
    set chase = ##class(%DynamicObject).%FromJSON(##class(Packline.Workflow).TextFor("supplier", "X", "{}", "Three shipments overdue.", "", "", "chase"))
    do $$$AssertEquals(chase.options.%Get(0).name, "Ask for dates and tracking")
    set issue = ##class(SC.Data.Issue).%New(), issue.issueData = data
    do $$$AssertEquals(##class(Packline.Workflow).DaysLeft(issue), $zdateh("2026-12-30", 3) - $zdateh(##class(Packline.Today).Date(), 3))
    set issue.issueData = "{""zoneId"":""CANDY""}"
    do $$$AssertEquals(##class(Packline.Workflow).Zone(issue), "CANDY")
    set issue.issueData = ""
    do $$$AssertEquals(##class(Packline.Workflow).Zone(issue), "", "a forecast spell has no zone")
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
    // SCO's own jobs pick the analysis up; the run then sends Sam's task and waits, and SCO's
    // task CheckIssueAnalysisStatus links it (run here too, as SCO runs it each minute).
    for i = 1:1:180 {
        set a = ##class(Packline.Workflow).Latest(uid)
        quit:$isobject(a)&&$listfind($lb("workflow", "completed", "failed", "terminated"), a.status)
        hang 2
        do ##class(SC.Core.Tasks.CheckIssueAnalysisStatus).%New().OnTask()
    }
    do $$$AssertEquals($select($isobject(a): a.status, 1: ""), "workflow", "SCO ran the SOP for "_uid_", which waits for Sam's choice")
    if $isobject(a) {
        do $$$AssertEquals(a.process, "Packline.DampAirSOP")
        do $$$AssertEquals(a.options.%Size(), 3, "three options kept on the issue")
        do $$$AssertTrue(a.rootCause [ "82%", "a root cause from the spell")
        do $$$AssertTrue(a.waiting, "linked to its workflow task")
    }
    // Sam's choice, as the Issues page sends it: SCO's completeissueworkflow completes the
    // task, records the option, and the issue closes with who chose.
    set w = ##class(Packline.Workflow).Waiting(uid)
    do $$$AssertEquals($select($isobject(w): w.actions, 1: ""), "1,2,3", "the task offers the three options")
    do $$$AssertStatusOK(##class(Packline.Actions).Done(uid, "unit test", "2"))
    set a = ##class(Packline.Workflow).Latest(uid)
    do $$$AssertEquals($select($isobject(a): a.status_" "_a.chosen, 1: ""), "completed 2", "SCO recorded option 2 and the run ended")
    &sql(SELECT status, resolutionUser, resolutionNote INTO :st, :who, :note FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals($get(st)_" "_$get(who), "closed "_$username, "closed, with who chose")
    do $$$AssertTrue($get(note) [ "Option 2: Warm the air", $get(note))
    // Undo, then Done again: the issue is open, not in workflow status, so the old run's task
    // no longer counts and Done closes it directly (SCO takes no choice for it).
    do $$$AssertStatusOK(##class(Packline.Actions).Undo(uid))
    do $$$AssertEquals(##class(Packline.Workflow).Waiting(uid), "", "no choice waits once it is open again")
    do $$$AssertStatusOK(##class(Packline.Actions).Done(uid, "unit test again"))
    &sql(SELECT status INTO :st FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals($get(st), "closed", "Done after Undo closes it")
    if $isobject(w) do ##class(EnsLib.Workflow.TaskResponse).%DeleteId(w.taskId)
    do ..DeleteIssue(uid)
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(n, 0, "the test's issue is gone again")
}

/// Deletes an issue with its analyses, safely for SCO's queue (Packline.Test.Case.DeleteIssue).
ClassMethod DeleteIssue(uid As %String)
{
    do ##class(Packline.Test.Case).DeleteIssue(uid)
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

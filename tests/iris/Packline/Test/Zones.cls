/// The zone sensors in SCO's data model (Packline.Zones, docs/DATASET.md), through the REST API. Run with scripts/test-iris.sh.
Class Packline.Test.Zones Extends Packline.Test.Case
{

/// Setup defined the custom object and loaded Packline's own dataset into it: the generated
/// sample readings (sample-data/zone-readings.csv), and no real reading. The plan has no zone
/// line and SCO no zone issue on a fresh install: the samples count for nothing.
Method TestNoSensorReadingsShipped()
{
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.ZoneReading"), "ZoneReading is in SCO's data model")
    // Every real reading there is one a sensor sent (POST /zones/readings keeps its time): none from setup.
    set n = 0, rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ZoneReading WHERE locationId = 'LOC-WARE-001' AND (source IS NULL OR source <> 'sample')")
    while rs.%Next() { set:'$data(^Packline("ZoneFeed", rs.uid)) n = n + 1 }
    do $$$AssertEquals(n, 0, "no real reading loaded by setup")
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), k = 0
    while it.%GetNext(, .a) { if a.kind = "zone" set k = k + 1 }
    do $$$AssertEquals(k, 0, "no zone line on the plan")
}

/// The generated sample readings: 3 zones x 156 forecast hours in SC_Data.ZoneReading, the same
/// rows as the file in the repo; GET /zones shows them apart, labelled; none of them is in
/// InsideHumidity (what SCO's damp-air KPI reads), so none can raise an issue.
Method TestSampleReadingsLoaded()
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.ZoneReading WHERE source = 'sample' AND locationId = 'LOC-WARE-001')
    do $$$AssertEquals(n, 468, "468 sample readings loaded")
    &sql(SELECT relativeHumidity, temperatureC INTO :rh, :tc FROM SC_Data.ZoneReading WHERE uid = 'SAMPLE-CANDY-2026121106')
    do $$$AssertEquals(rh_" "_tc, "26 18", "the first row of sample-data/zone-readings.csv")
    set z = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(z.sample.rows, 468)
    do $$$AssertEquals(z.sample.label, "Generated sample readings, not a real site's sensors. They raise no issue.")
    do $$$AssertTrue($isobject(z.sample.check), "the chocolate room's sample beside the estimate")
    &sql(SELECT COUNT(*) INTO :m FROM SC_Data.InsideHumidity WHERE uid %STARTSWITH 'SAMPLE-' OR source = 'sample')
    do $$$AssertEquals(m, 0, "no sample in what the damp-air KPI reads")
}

/// GET /zones with no sensor connected: one plain line, no zone rows.
Method TestZonesRoute()
{
    set out = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(status, 200)
    if ..SentReadings() do $$$LogMessage("sensor readings were sent (the README walk): the empty answer is checked on a fresh install") quit
    do $$$AssertEquals(out.zones.%Size(), 0)
    do $$$AssertEquals(out.text, "No readings yet. Damp-air alerts use the forecast estimate.")
    do $$$AssertEquals(out.feed.state, "none")
}

/// POST /zones/readings: a real sensor's readings go into SC_Data.ZoneReading, by zone and
/// hour, so a second reading for the same hour replaces the first; a bad reading is a 400 and writes nothing. A test zone, deleted again.
Method TestSensorReadingsRoute()
{
    set type = "application/json"
    set yours = ##class(Packline.Test.API).Call("GET", "/zones", "", .status).feed.yours
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"TESTZONE","time":"2026-12-11 07:00","humidity":71,"temperatureC":14.8}.%ToJSON(), .status, , type)
    do $$$AssertEquals(status, 201)
    do $$$AssertEquals(out.saved_"/"_out.replaced, "1/0", "one new reading")
    do $$$AssertEquals(out.uids.%Get(0), "TESTZONE-2026121107", "its uid is zone and hour")
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", [{"zone":"testzone","time":"2026-12-11T07:40","humidity":64},{"zone":"TESTZONE","time":"2026-12-11 08:00","humidity":66,"temperatureC":15.1}].%ToJSON(), .status, , type)
    do $$$AssertEquals(status, 201)
    do $$$AssertEquals(out.saved_"/"_out.replaced, "2/1", "the 07:00 hour replaced, 08:00 added")
    &sql(SELECT relativeHumidity, temperatureC INTO :rh, :tc FROM SC_Data.ZoneReading WHERE uid = 'TESTZONE-2026121107')
    do $$$AssertEquals(rh_"/"_tc, "64/", "the later reading for the hour is the one kept")
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"TESTZONE","time":"2026-12-11 09:00","humidity":140}.%ToJSON(), .status, , type)
    do $$$AssertEquals(status, 400)
    do $$$AssertTrue(out.error [ "humidity must be a number from 0 to 100", out.error)
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", "zone=TESTZONE", .status, , "application/x-www-form-urlencoded")
    do $$$AssertEquals(status, 400, "not JSON")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.ZoneReading WHERE zoneId = 'TESTZONE')
    do $$$AssertEquals(n, 2, "the bad readings wrote nothing")
    // A handheld meter reading typed in on the Weather page takes the same path, marked as such.
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"TESTZONE","time":"2026-12-11 08:00","humidity":67,"source":"meter"}.%ToJSON(), .status, , type)
    do $$$AssertEquals(status_"/"_out.replaced, "201/1", "the meter reading replaces the 08:00 hour")
    &sql(SELECT relativeHumidity, source INTO :rh, :src FROM SC_Data.ZoneReading WHERE uid = 'TESTZONE-2026121108')
    do $$$AssertEquals(rh_"/"_src, "67/meter", "kept with how it was taken")
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"TESTZONE","time":"2026-12-11 08:00","humidity":67,"source":"guess"}.%ToJSON(), .status, , type)
    do $$$AssertEquals(status, 400, "an unknown source")
    // GET /zones counts them (the Weather page's sensor card).
    set z = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(z.feed.state, "yours", "your readings")
    do $$$AssertEquals(z.feed.yours, yours + 2, "the two sent here beside any sent before")
    set it = z.zones.%GetIterator(), last = ""
    while it.%GetNext(, .zz) { set:zz.zoneId="TESTZONE" last = zz.last }
    do $$$AssertEquals($select($isobject(last):last.from, 1:""), "your meter reading", "the page says where the number comes from")
    &sql(DELETE FROM SC_Data.ZoneReading WHERE zoneId = 'TESTZONE')
    kill ^Packline("ZoneFeed", "TESTZONE-2026121107"), ^Packline("ZoneFeed", "TESTZONE-2026121108"), ^Packline("Fit")
    set z = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(z.feed.yours, yours, "deleted again: the readings sent before the test are still there")
}

/// GET /zones sets a storage zone's reading beside the forecast estimate for the same hour
/// (zones.estimate_check): one chocolate room reading at an hour the forecast covers, deleted
/// again. An hour a reviewer has already sent a reading for is left alone.
Method TestEstimateCheckedAgainstAReading()
{
    set uid = "CHOC-2026121205"
    if ##class(Packline.Test.API).Call("GET", "/zones", "", .status).check = "" {
        do $$$AssertEquals(..SentReadings(), 0, "no check without readings")
    }
    &sql(SELECT COUNT(*) INTO :had FROM SC_Data.ZoneReading WHERE uid = :uid)
    if had do $$$LogMessage(uid_" was sent before the test: left as it is") quit
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"CHOC","time":"2026-12-12 05:00","humidity":50}.%ToJSON(), .status, , "application/json")
    do $$$AssertEquals(status, 201)
    set c = ##class(Packline.Test.API).Call("GET", "/zones", "", .status).check
    do $$$AssertTrue($isobject(c) && (c.hours >= 1), "the estimate checked against the reading")
    do $$$AssertTrue($select($isobject(c): $extract(c.text, 1, 15) = "Estimate check,", 1: 0), $select($isobject(c): c.text, 1: "no check"))
    &sql(DELETE FROM SC_Data.ZoneReading WHERE uid = :uid)
    kill ^Packline("ZoneFeed", uid), ^Packline("Fit")
}

/// Readings beat the estimate: once real readings come in for a zone, the plan's
/// damp-air card leads with the measured figure, says what the estimate assumes and that the
/// readings replace it, rates the card by them, and the Weather answer keeps the spell's
/// estimated peak; readings with temperatures also calibrate the zone (packline.fit).
/// Sixteen hours in the chocolate room on Sat 12 Dec (the walk uses none of them), sent as a
/// sensor sends them, deleted again after.
Method TestDampCardUsesReadings()
{
    set zone = "CHOC", body = []
    &sql(SELECT COUNT(*) INTO :had FROM SC_Data.ZoneReading WHERE zoneId = 'CHOC' AND readingTime >= '2026-12-12 00:00:00' AND readingTime <= '2026-12-12 15:00:00' AND (source IS NULL OR source <> 'sample'))
    if had do $$$LogMessage("the chocolate room has readings on 12 Dec already: left as they are") quit
    for h = 0:1:15 { do body.%Push({"zone":(zone), "time":("2026-12-12 "_$translate($justify(h, 2), " ", "0")_":00"), "humidity":99, "temperatureC":(13 + (h # 4 * 0.5))}) }
    // While the test's readings are in, no damp-air check may run (the hourly service would
    // raise an SCO issue for them): it holds the check's own lock (Packline.Humidity Check).
    lock +^Packline("Check"):120
    if '$test { do $$$AssertFailure("a damp-air check held its lock for 2 minutes") quit }
    try {
        set before = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json())
        set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", body.%ToJSON(), .status, , "application/json")
        do $$$AssertEquals(status, 201, "16 readings sent")
        set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json()), card = ""
        set it = b.cards.%GetIterator()
        while it.%GetNext(, .c) { set:c.kind="damp" card = c }
        do $$$AssertTrue($isobject(card), "a damp-air card")
        if $isobject(card) {
            do $$$AssertEquals(card.figure.qualifier_" "_card.figure.value_" "_card.figure.label, "Measured 99% in the chocolate room", "the face is the reading")
            set all = "", d = card.details.%GetIterator()
            while d.%GetNext(, .x) { set all = all_x_" | " }
            // The reading's line: the why line, or, while a forecast spell is still ahead (the why
            // line then keeps that warning), the first line of the Details.
            do $$$AssertTrue(($extract(card.why, 1, 27) = "Measured: chocolate room 99") || (($extract(card.why, 1, 6) = "Ahead ") && ($extract(all, 1, 27) = "Measured: chocolate room 99")), "the reading's line: "_card.why_" / "_all)
            do $$$AssertTrue(all [ "A damp reading replaces it", "what the estimate assumes, and that a reading replaces it: "_all)
            do $$$AssertEquals(card.severity, 1, "rated by the reading: high")
            do $$$AssertTrue(card.details.%Size() <= 3, "Details: three lines at most")
        }
        set h = ##class(Packline.Test.API).Call("GET", "/humidity", "", .status)
        do $$$AssertEquals($select($isobject(h.fromReadings): h.fromReadings.top, 1: ""), zone, "the Weather answer leads with the zone")
        if $isobject(h.spells) && h.spells.%Size() {
            // The readings never move the forecast's figure: it stays the labelled estimate.
            set sp = h.spells.%Get(0)
            do $$$AssertTrue((sp.peak <= 100) && (sp.%Get("correctedPeak") = ""), "the spell keeps the forecast's estimate: "_sp.peak)
        }
        do $$$AssertTrue(h.fit.fitted, "the chocolate room is calibrated on the readings")
    } catch ex {
        do $$$AssertTrue(0, ex.DisplayString())
    }
    for h = 0:1:15 {
        set uid = zone_"-20261212"_$translate($justify(h, 2), " ", "0")
        &sql(DELETE FROM SC_Data.ZoneReading WHERE uid = :uid)
        kill ^Packline("ZoneFeed", uid)
    }
    kill ^Packline("Fit")
    lock -^Packline("Check")
    set after = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json()), was = "", now = ""
    for x = before, after { set it = x.cards.%GetIterator() while it.%GetNext(, .c) { if c.kind = "damp" { if x = before { set was = c.figure.qualifier } else { set now = c.figure.qualifier } } } }
    do $$$AssertEquals(now, was, "the card as it was once the readings are gone")
}

/// The README's own-dataset step, exactly as a reviewer runs it: as Packline's own sign-in
/// (sam, Basic auth through the web gateway, as curl -u), three damp readings in one zone,
/// then POST /humidity/check: 200 with "issuesRaised": 1, and SCO runs the damp-air SOP on the
/// new issue, which then waits for Sam's choice. (A sam check once answered 502: SCO's own REST
/// application refused sam's SOP start.) Three evening hours in the candy aisle, apart from the
/// README's morning hours (left alone if it has readings there); the readings, their
/// records, the issue and its SOP run are deleted again, and the warehouse's hours fed again.
Method TestReadmeOwnDatasetStepAsSam()
{
    set loc = "LOC-WARE-001", zone = "CANDY", hours = $lb("2026121120", "2026121121", "2026121122")
    &sql(SELECT COUNT(*) INTO :had FROM SC_Data.ZoneReading WHERE zoneId = 'CANDY' AND readingTime >= '2026-12-11 19:00:00' AND readingTime <= '2026-12-11 23:00:00')
    if had do $$$LogMessage("the candy aisle has readings near those hours already: left as they are") quit
    do ##class(Packline.Test.SignIn).Env(.user, .pw)
    set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80)
    set http.Username = user, http.Password = pw, http.ContentType = "application/json"
    set body = [], issues = ""
    for h = 20:1:22 { do body.%Push({"zone":(zone), "time":("2026-12-11T"_h_":00"), "humidity":72}) }
    try {
        do http.EntityBody.Write(body.%ToJSON())
        do http.Post("/packline/zones/readings")
        do $$$AssertEquals(http.HttpResponse.StatusCode, 201, "the readings, as sam")
        do http.EntityBody.Clear()
        set http.ContentType = ""
        do http.Post("/packline/humidity/check")
        set code = http.HttpResponse.StatusCode, text = http.HttpResponse.Data.Read(32000)
        do $$$AssertEquals(code, 200, "POST /humidity/check as sam: "_text)
        try { set out = {}.%FromJSON(text) } catch { set out = {} }
        do $$$AssertEquals(out.issuesRaised, 1, "issuesRaised 1, as the README says")
        // The new issue, on the zone's first damp hour, and SCO's run of the SOP on it.
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT i.ID AS id FROM SC_Data.Issue i JOIN SC_Data.InsideHumidity h ON h.uid = i.impactedObjectId WHERE h.zoneId = ? AND h.readingTime >= '2026-12-11 20:00:00' AND h.readingTime <= '2026-12-11 22:00:00'", zone)
        while rs.%Next() { set issues = issues_$lb(rs.id) }
        do $$$AssertEquals($listlength(issues), 1, "one SCO issue for the zone's spell")
        set status = "", end = $zh + 90
        if $listlength(issues) {
            set id = $list(issues, 1)
            for {
                &sql(SELECT TOP 1 status INTO :status FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :id ORDER BY ID DESC)
                quit:(status = "workflow")||(status = "completed")||(status = "failed")||($zh > end)
                hang 2
                do ##class(SC.Core.Tasks.CheckIssueAnalysisStatus).%New().OnTask()
            }
        }
        do $$$AssertEquals(status, "workflow", "SCO ran the damp-air SOP on it, which waits for Sam's choice")
        do ..EndSession(http, "/packline/me")
    } catch ex {
        do $$$AssertTrue(0, ex.DisplayString())
    }
    // Put back: the readings, the warehouse's hours fed again without them, the issue and its run.
    for i = 1:1:$listlength(hours) {
        set uid = zone_"-"_$list(hours, i)
        &sql(DELETE FROM SC_Data.ZoneReading WHERE uid = :uid)
        kill ^Packline("ZoneFeed", uid)
    }
    for i = 1:1:$listlength(issues) {
        set id = $list(issues, i)
        // Its run ends first (closed through SCO if it waits for Sam), then it goes (DeleteIssue).
        &sql(SELECT uid INTO :iuid FROM SC_Data.Issue WHERE ID = :id)
        do:'SQLCODE ..DeleteIssue(iuid)
    }
    do ##class(Packline.Humidity).Feed(loc)
    kill ^Packline("Fit")
    do ##class(%DeepSee.Utils).%BuildCube("PacklineDampAir", 0, 0)
}

/// The file source of SCO's Data Integration pipeline Readings: a CSV put in the readings folder
/// is loaded into SC_Data.ZoneReading within seconds, by the production's file business service,
/// message, DTL and business process; the file moves to loaded/. A file with a bad row loads
/// nothing and says which row. A test zone, deleted again.
Method TestReadingsFileSource()
{
    set dir = ##class(Packline.Zones).Folder()
    do $$$AssertTrue(dir '= "" && ##class(%File).DirectoryExists(dir), "setup made the readings folder "_dir)
    quit:dir=""
    set was = $get(^Packline("ReadingsFile"))
    for name = "unit-test-good", "unit-test-bad" {
        set f = ##class(%Stream.FileCharacter).%New()
        set f.Filename = dir_name_".tmp"
        do f.WriteLine("zone,time,humidity,temperatureC")
        do f.WriteLine("TESTZONE,2026-12-11 08:00,66,15.2")
        do f.WriteLine("TESTZONE,2026-12-11 09:00,"_$select(name [ "bad": "wet", 1: "67"))
        do f.%Save()
        kill f
        // Renamed when whole, so the service never reads half a file.
        do ##class(%File).Rename(dir_name_".tmp", dir_name_".csv")
        set end = $zh + 30, out = ""
        for { set out = $get(^Packline("ReadingsFile")) quit:(out '= was)&&(out [ name)  quit:($zh > end)  hang 1 }
        set was = out
        do $$$AssertTrue(out [ name, "the file was read: "_out)
        set r = ##class(%DynamicObject).%FromJSON($select(out = "": "{}", 1: out))
        if name [ "bad" {
            do $$$AssertEquals(r.saved, 0, "a bad row loads nothing")
            do $$$AssertTrue(r.error [ "row 3", r.error)
        } else {
            do $$$AssertEquals(r.saved_"/"_r.error, "2/", "both readings saved")
        }
        do $$$AssertNotTrue(##class(%File).Exists(dir_name_".csv"), "moved to loaded/")
    }
    &sql(SELECT relativeHumidity, temperatureC, source INTO :rh, :tc, :src FROM SC_Data.ZoneReading WHERE uid = 'TESTZONE-2026121108')
    do $$$AssertEquals(rh_"/"_tc_"/"_src, "66/15.2/sensor", "the first row, by the DTL onto ZoneReading")
    // Put back.
    &sql(DELETE FROM SC_Data.ZoneReading WHERE zoneId = 'TESTZONE')
    for h = "08", "09" { kill ^Packline("ZoneFeed", "TESTZONE-20261211"_h) }
    set rs = ##class(%ResultSet).%New("%File:FileSet")
    do rs.Execute(dir_"loaded/", "unit-test-*")
    while rs.Next() { do ##class(%File).Delete(rs.Get("Name")) }
    // The bad file's line in the production's event log is the test's own (scripts/test-iris.sh
    // compares the log's errors before and after).
    do ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM Ens_Util.Log WHERE Text LIKE '%unit-test-bad%'")
    kill ^Packline("ReadingsFile"), ^Packline("Fit")
}

}

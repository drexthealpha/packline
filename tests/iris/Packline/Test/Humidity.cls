/// SCO's own KPI engine raises the damp-air issues: WarehouseHumidityHigh is an issue KPI on
/// the cube PacklineDampAir, whose facts are the InsideHumidity records Packline feeds. One
/// spell is one issue, also when the forecast moves by an hour; SCO closes it when the spell
/// is over; a zone's sensor reading beats the estimate for its hour. Runs on a location of its
/// own, so the warehouse's records and issues are not touched (the last test only reads them).
/// Run with scripts/test-iris.sh.
Class Packline.Test.Humidity Extends Packline.Test.Case
{

Parameter LOC = "LOC-TEST-HUM";

Parameter KPI = "WarehouseHumidityHigh";

/// Eight hourly readings from start ("2030-01-07 10:00:00") in SCO's WeatherReading, the
/// copy the rules read: dry, then four damp hours (dew point 12 C: 100% inside at the
/// 12 C set point), then dry again.
Method Forecast(start As %String)
{
    set loc = ..#LOC
    &sql(DELETE FROM SC_Data.WeatherReading WHERE locationId = :loc)
    for i = 0:1:7 {
        set dew = $select((i >= 2) && (i <= 5): 12, 1: -5)
        set t = $system.SQL.Functions.DATEADD("hh", i, start), uid = loc_"-"_$translate($extract(t, 1, 16), "-: ", "--T")
        &sql(INSERT INTO SC_Data.WeatherReading (uid, locationId, readingTime, relativeHumidity, dewPointC, temperatureC, rainPct, source)
             VALUES (:uid, :loc, :t, 95, :dew, 13, 50, 'test'))
        do $$$AssertEquals(SQLCODE, 0, "reading "_t)
    }
}

/// A zone sensor reading for the test location (SCO's custom object ZoneReading), as
/// POST /zones/readings writes it (with its time in ^Packline("ZoneFeed")).
Method Sensor(zone As %String, time As %String, rh As %Integer)
{
    set loc = ..#LOC, uid = loc_"-S-"_zone_"-"_$translate(time, "-: ")
    &sql(INSERT OR UPDATE INTO SC_Data.ZoneReading (uid, zoneId, zoneName, locationId, readingTime, relativeHumidity, temperatureC)
         VALUES (:uid, :zone, :zone, :loc, :time, :rh, 15))
    do $$$AssertEquals(SQLCODE, 0, "sensor "_uid)
    set ^Packline("ZoneFeed", uid) = "test"
}

/// The open issues SCO's KPI raised on the test location's records.
Method Open(Output list) As %Integer
{
    set kpi = ..#KPI, like = ..#LOC_"-", n = 0
    kill list
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, impactedObjectId, issueData FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = ? AND impactedObjectId %STARTSWITH ? AND status <> 'closed'", kpi, like)
    while rs.%Next() { set n = n + 1, list(n) = $lb(rs.uid, rs.impactedObjectId, rs.issueData) }
    quit n
}

Method Raise(now As %String) As %DynamicObject
{
    quit {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, now))
}

Method TestSCORaisesOneIssuePerSpell()
{
    do ..Clean()
    do ..Forecast("2030-01-07 10:00:00")
    set r = ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(r.raised, 1, "first check: SCO raised one issue for the one spell, Packline worded it")
    do $$$AssertEquals(..Open(.l), 1)
    set uid = $list(l(1)), data = {}.%FromJSON($list(l(1), 3))
    do $$$AssertEquals($list(l(1), 2), ..#LOC_"-ALL-2030010712", "on the record of the spell's first hour")
    do $$$AssertEquals(data.raisedBy, "SCO KPI WarehouseHumidityHigh")
    do $$$AssertEquals(data.start, "2030-01-07T12:00")
    &sql(SELECT triggerType INTO :tt FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(tt, "KPI")

    // An hour later the same front comes an hour later: the same issue, its window moved.
    do ..Forecast("2030-01-07 11:00:00")
    set r = ..Raise("2030-01-07T07:00")
    do $$$AssertEquals(r.raised, 0, "an hour later: no second issue")
    do $$$AssertEquals(r.updated, 1, "the spell's issue is worded with the new hours")
    do $$$AssertEquals(..Open(.l), 1, "one open issue for the one spell")
    do $$$AssertEquals($list(l(1)), uid, "the same issue")
    do $$$AssertEquals({}.%FromJSON($list(l(1), 3)).start, "2030-01-07T13:00", "window moved with the forecast")

    set r = ..Raise("2030-01-07T07:00")
    do $$$AssertEquals(r.raised + r.updated + r.closed, 0, "same forecast again: no change")
    do $$$AssertEquals(r.open, 1, "and it says the spell's issue is already open")
    // POST /humidity/check's answer says what the zeros mean (weather.check_reply).
    set reply = {}.%FromJSON(##class(Packline.Humidity).Reply(r.%ToJSON()))
    do $$$AssertEquals(reply.issuesRaised_"/"_reply.dampIssuesOpen, "0/1", "nothing new, one open")
    do $$$AssertTrue(reply.summary [ "nothing new. The 1 damp-air issue open in SCO already covers", reply.summary)

    // The front leaves the forecast: SCO's engine closes the issue.
    set loc = ..#LOC
    &sql(UPDATE SC_Data.WeatherReading SET dewPointC = -5 WHERE locationId = :loc)
    set r = ..Raise("2030-01-07T08:00")
    do $$$AssertEquals(r.closed, 1, "spell gone: SCO closed its issue")
    do $$$AssertEquals(..Open(), 0)
    &sql(SELECT resolutionType INTO :how FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(how, "noLongerValid", "closed by SCO's KPI engine")

    // The front comes back on the hours it first had (a setting moved back): the same issue
    // opens again, as SCO raises no second issue on the same record.
    do ..Forecast("2030-01-07 10:00:00")
    set r = ..Raise("2030-01-07T08:00")
    do $$$AssertEquals(..Open(.l), 1, "spell back: its issue is open again")
    do $$$AssertEquals($select($data(l(1)): $list(l(1)), 1: ""), uid, "the same issue, reopened")
    do $$$AssertEquals(r.open, 1, "and the check says one is open")
    do ..Clean()
}

/// A new set point (Settings) reaches the words of a damp-air issue: the hours are judged at
/// it. On the test location, so the warehouse's issues keep their words.
Method TestSetPointReachesTheWords()
{
    do ..Clean()
    do ..Forecast("2030-01-07 10:00:00")
    set ^||PacklineSetting("SetPointC") = 12.5      // this process only (Packline.Test.Case)
    set r = ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(..Open(.l), 1, "one spell, one issue")
    if $data(l(1)) {
        set uid = $list(l(1)), inside = ##class(Packline.Humidity).TempC(..#LOC)
        &sql(SELECT description INTO :desc FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(inside, 12.5, "judged at the new set point")
        do $$$AssertTrue(desc [ ("at "_inside_" °C"), desc)
    }
    do ..Clean()
}

/// Where a zone has a reading for an hour, the reading counts, not the estimate: dry readings
/// in every storage zone over a damp forecast raise nothing; damp readings with no forecast
/// raise the zone's own issue, on its first sensor hour.
Method TestSensorReadingBeatsEstimate()
{
    do ..Clean()
    do ..Forecast("2030-01-07 10:00:00")
    for h = 12:1:15 { for z = "CANDY", "COOKIE", "CHOC" { do ..Sensor(z, "2030-01-07 "_h_":00:00", 45) } }
    set r = ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(r.raised, 0, "dry readings beat a damp estimate: no issue")
    do $$$AssertEquals(..Open(), 0)

    do ..Clean()
    for h = 2:1:4 { do ..Sensor("CANDY", "2030-01-07 0"_h_":00:00", 66) }
    set r = ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(r.raised, 1, "three damp sensor hours: one issue")
    do $$$AssertEquals(..Open(.l), 1)
    do $$$AssertEquals($list(l(1), 2), ..#LOC_"-CANDY-2030010702", "on the zone's first damp hour")
    set data = {}.%FromJSON($list(l(1), 3))
    do $$$AssertEquals(data.source, "sensor")
    do $$$AssertEquals(data.zoneId, "CANDY")
    set uid = $list(l(1), 1)
    &sql(SELECT description INTO :desc FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertTrue($extract(desc, 1, 28) = "Damp air measured in the can", desc)

}

/// A spell only the forecast shows is a watch (severity 2), one level under High. Sam's setting
/// "The chocolate room has a dehumidifier or air conditioning" lowers it one more level and its
/// next step is a meter reading; a spell a meter or sensor measured stays High, whatever the setting.
Method TestDehumidifierLowersOnlyTheEstimate()
{
    do ..Clean()
    do ..Forecast("2030-01-07 10:00:00")
    set ^||PacklineSetting("Dehumidifier") = 0      // the default: off, this process only
    do ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(..Open(.l), 1, "one spell, one issue")
    quit:'$data(l(1))
    set uid = $list(l(1))
    &sql(SELECT severity INTO :sev FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(sev, 2, "100% estimated inside, no dehumidifier: a watch, as only a reading makes it high")
    set ^||PacklineSetting("Dehumidifier") = 1
    set r = ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(r.updated, 1, "the setting rewords the open issue")
    &sql(SELECT severity, issueData INTO :sev, :data FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(sev, 3, "with a dehumidifier the estimate alone is one level lower again")
    set step = ##class(%DynamicObject).%FromJSON(data).nextStep
    do $$$AssertTrue(step [ "type the reading in on Weather", "its step asks for a meter reading first: "_step)
    // A measured spell: three hours at 85% from the candy aisle's sensor.
    do ..Clean()
    for h = 2:1:4 { do ..Sensor("CANDY", "2030-01-07 0"_h_":00:00", 85) }
    do ..Raise("2030-01-07T06:00")
    do $$$AssertEquals(..Open(.l), 1, "the zone's own issue")
    if $data(l(1)) {
        set uid = $list(l(1))
        &sql(SELECT severity INTO :sev FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(sev, 1, "a measured 85% stays high with the dehumidifier setting on")
    }
    do ..Clean()
}

/// No sensor is connected on a fresh install: SCO's damp-air KPI reads forecast estimates
/// only, and the plan's damp-air card says its figure is the worst case in the 12 °C room, what
/// the estimate assumes and that a reading replaces it.
Method TestDampCardRestsOnTheForecast()
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.InsideHumidity WHERE source NOT IN ('estimate', 'sensor'))
    do $$$AssertEquals(n, 0, "SCO's InsideHumidity holds forecast estimates and sensor readings only")
    if ..SentReadings() do $$$LogMessage("sensor readings were sent (the README walk): the no-sensor wording is checked on a fresh install") quit
    // The plan's damp-air card: which hours come from where, and its figure an estimate.
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json()), card = ""
    set it = b.cards.%GetIterator()
    while it.%GetNext(, .c) { set:c.kind="damp" card = c }
    do $$$AssertTrue($isobject(card), "a damp-air card")
    quit:'$isobject(card)
    do $$$AssertEquals(card.figure.qualifier, "Worst case", "the face says Worst case as large as the number")
    do $$$AssertTrue(card.figure.label [ "the 12 °C chocolate room", card.figure.label)
    set all = "", it = card.details.%GetIterator()
    while it.%GetNext(, .d) { set all = all_d_" | " }
    // The card's one line of why says what the estimate assumes; the 12 °C set point and where
    // it comes from are in Settings (weather.setting_line), the card names the 12 °C room.
    do $$$AssertEquals(card.why, "No dehumidifier, outdoor air coming in. A damp reading replaces it.")
    do $$$AssertTrue(all [ "Warmer aisles stay at 64% or less.", all)
    do $$$AssertEquals(card.severity, 2, "the estimate alone is a watch, one level under High")
    do $$$AssertTrue(all '[ "fitted on", all)
    do $$$AssertTrue(all '[ "Candy aisle damp", all)
}

/// The warehouses come from SCO's location data, each with its own coordinates: the contest
/// dataset has one, LOC-WARE-001 at 40.26407, -76.79541, and the pages show it.
Method TestWarehousesFromSCOLocations()
{
    set list = ##class(%DynamicArray).%FromJSON(##class(Packline.Humidity).Warehouses())
    do $$$AssertEquals(list.%Size(), 1, "one warehouse in the contest's locations")
    set w = list.%Get(0)
    do $$$AssertEquals(w.id_" "_w.lat_" "_w.lon, "LOC-WARE-001 40.26407 -76.79541")
    do $$$AssertEquals(##class(Packline.Humidity).Home(), "LOC-WARE-001")
    // The rules read the hours SCO holds for it (SC_Data.WeatherReading).
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.WeatherReading WHERE locationId = 'LOC-WARE-001')
    do $$$AssertEquals(##class(%DynamicArray).%FromJSON(##class(Packline.Humidity).Rows()).%Size(), n, "Rows reads SCO's copy")
}

/// A forecast SCO's Data Integration pipeline did not load is an SCO issue on the location,
/// with the reason; the next file that loads closes it.
Method TestUploadErrorIsAnIssue()
{
    set loc = ..#LOC, uid = "WXUP-"_loc
    do ..DeleteIssue(uid)
    do $$$AssertStatusOK(##class(Packline.Humidity).UploadIssue(loc, "SCO's Data Integration pipeline loaded 0 of 156 hours"))
    &sql(SELECT status, description INTO :st, :desc FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(SQLCODE, 0, "the issue is in SCO")
    do $$$AssertTrue(st '= "closed", "open")
    do $$$AssertTrue(desc [ "loaded 0 of 156 hours", desc)
    set i = ##class(Packline.Test.API).Call("GET", "/issues", "", .code), kind = ""
    set it = i.issues.%GetIterator()
    while it.%GetNext(, .row) { set:row.uid=uid kind = row.kind }
    do $$$AssertEquals(kind, "upload", "on the Issues page")
    do $$$AssertStatusOK(##class(Packline.Humidity).UploadIssue(loc, ""))
    &sql(SELECT status INTO :st FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(st, "closed", "closed once an upload loads")
    do ..DeleteIssue(uid)
}

/// The test location's records, readings, marks and issues go.
Method Clean()
{
    set loc = ..#LOC, like = loc_"-"
    &sql(DELETE FROM SC_Data.WeatherReading WHERE locationId = :loc)
    &sql(DELETE FROM SC_Data.ZoneReading WHERE locationId = :loc)
    &sql(DELETE FROM SC_Data.InsideHumidity WHERE locationId = :loc)
    do ..DeleteIssues("SELECT uid FROM SC_Data.Issue WHERE impactedObjectId %STARTSWITH ? OR uid %STARTSWITH 'HUMO-LOC-TEST-HUM-'", like)
    kill ^Packline("DampKey", loc), ^Packline("Fit", loc), ^Packline("InRH", loc)
    set k = like for { set k = $order(^Packline("ZoneFeed", k)) quit:k=""  quit:$extract(k, 1, $length(like))'=like  kill ^Packline("ZoneFeed", k) }
    // The cube forgets the deleted records at once: otherwise SCO's own run of its KPI task
    // (each minute) can meet a spell's first hour still marked Open in the cube, whose issue
    // was just deleted, and raise it again in the middle of the next test.
    do ##class(%DeepSee.Utils).%BuildCube("PacklineDampAir", 0, 0)
}

/// With no sensor readings there is no calibration: every zone keeps the chocolate room set
/// point, and each hour SCO holds carries it (inC). Readings a real sensor sent, with
/// temperatures, calibrate their zone once it has 12 hours (here 16 at 13 C in the test
/// location's chocolate room, against the outdoor hours SCO holds).
Method TestSetPointUntilRealReadingsCalibrate()
{
    set fits = ##class(%DynamicObject).%FromJSON(##class(Packline.Humidity).Fits("LOC-WARE-001", 1))
    for z = "CANDY", "COOKIE", "CHOC" {
        set f = fits.%Get(z)
        do $$$AssertTrue($isobject(f) && (f.offset = ""), z_" not fitted without readings: "_$select($isobject(f): f.%ToJSON(), 1: "none"))
    }
    do $$$AssertEquals(##class(Packline.Humidity).TempC("LOC-WARE-001"), ##class(Packline.Humidity).InsideC(), "the set point")
    do $$$AssertEquals(##class(Packline.Humidity).InsideC(), 12, "12 C by default")
    set rows = ##class(%DynamicArray).%FromJSON(##class(Packline.Humidity).Rows("LOC-WARE-001"))
    do $$$AssertTrue(rows.%Size() && (rows.%Get(0).inC = 12), "each hour at the set point")
    // Real readings with temperatures: the zone is calibrated.
    do ..Clean()
    set loc = ..#LOC, ^Packline("Fit", loc) = ""
    for h = 0:1:15 {
        set t = "2026-12-20 "_$translate($justify(h + 6, 2), " ", "0")_":00:00", out = 3 + (h # 5)
        set wid = loc_"-W-"_h, uid = loc_"-C-"_h
        &sql(INSERT INTO SC_Data.WeatherReading (uid, locationId, readingTime, relativeHumidity, dewPointC, temperatureC, rainPct, source)
             VALUES (:wid, :loc, :t, 80, 0, :out, 0, 'test'))
        &sql(INSERT INTO SC_Data.ZoneReading (uid, zoneId, zoneName, locationId, readingTime, relativeHumidity, temperatureC) VALUES (:uid, 'CHOC', 'Chocolate room', :loc, :t, 50, 13))
        do $$$AssertEquals(SQLCODE, 0, "reading "_t)
        set ^Packline("ZoneFeed", uid) = "2026-12-20 08:00"
    }
    set f = ##class(%DynamicObject).%FromJSON(##class(Packline.Humidity).Fits(loc, 1)).%Get("CHOC")
    do $$$AssertTrue($isobject(f) && (f.offset '= "") && (f.hours = 12) && (f.held = 4), "calibrated on the sent readings: "_$select($isobject(f): f.%ToJSON(), 1: "none"))
    do $$$AssertEquals(##class(Packline.Humidity).TempC(loc), 12, "the set point is still the coolest (13 C measured)")
    do ..Clean()
}

/// Outdoor humidity at 85% or more (all eight test hours are at 95%). By default it raises no
/// issue: cold air that damp outdoors is dry once inside, and Sam cannot act on it. The real
/// alert, damp air inside, is raised all the same. With the setting on: one low-severity watch
/// issue per spell, kept one per spell as the forecast moves, closed when the setting is off.
Method TestOutdoorWatchIssuePerSpell()
{
    set like = "HUMO-"_..#LOC_"-"
    do ..Clean()
    try {
        set ^||PacklineSetting("OutdoorIssue") = 0      // the default: off, this process only
        do $$$AssertNotTrue(##class(Packline.Humidity).OutdoorIssue(), "watch issues are off by default")
        do ..Forecast("2030-01-07 10:00:00")
        set r = ..Raise("2030-01-07T06:00")
        do $$$AssertEquals(r.outdoor.raised, 0, "default: no watch issue for outdoor humidity")
        do $$$AssertEquals(r.raised, 1, "default: the damp-air issue is still raised")
        &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid %STARTSWITH :like)
        do $$$AssertEquals(n, 0, "no HUMO- issue in SCO")

        set ^||PacklineSetting("OutdoorIssue") = 1
        set r = ..Raise("2030-01-07T06:00")
        do $$$AssertEquals(r.outdoor.raised, 1, "setting on: one outdoor spell, one watch issue")
        set uid = like_"2030-01-07T1000"
        &sql(SELECT severity, triggerObjectId INTO :sev, :kpi FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(sev, 3, "low severity")
        do $$$AssertEquals(kpi, "OutdoorHumidityHigh", "names the outdoor KPI")

        do ..Forecast("2030-01-07 11:00:00")
        set r = ..Raise("2030-01-07T07:00")
        do $$$AssertEquals(r.outdoor.raised, 0, "an hour later: no second watch issue")
        do $$$AssertEquals(r.outdoor.updated, 1, "the watch issue moves with its spell")

        set ^||PacklineSetting("OutdoorIssue") = 0
        set r = ..Raise("2030-01-07T07:00")
        do $$$AssertEquals(r.outdoor.closed, 1, "setting off: the watch issue is closed")
        &sql(SELECT status, resolutionNote INTO :st, :note FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(st, "closed")
        do $$$AssertTrue(note [ "switched off", note)
        do $$$AssertEquals(..Open(), 1, "the damp-air issue stays open")
    } catch ex {
        do $$$AssertStatusOK(ex.AsStatus(), "outdoor watch issue")
    }
    do ..Clean()
}

Method OnAfterAllTests() As %Status
{
    do ..Clean()
    set loc = ..#LOC
    &sql(DELETE FROM SC_Data.Location WHERE uid = :loc)
    // The cube forgets the test records, so SCO's engine meets none of them again.
    quit ##class(%DeepSee.Utils).%BuildCube("PacklineDampAir", 0, 0)
}

/// SCO raises the outdoor watch issue only on an object it knows: a test location.
Method OnBeforeAllTests() As %Status
{
    do ..Clean()
    set loc = ..#LOC
    &sql(DELETE FROM SC_Data.Location WHERE uid = :loc)
    &sql(INSERT INTO SC_Data.Location (uid, name) VALUES (:loc, 'Packline unit test'))
    quit $select(SQLCODE = 0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg)))
}

}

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

}

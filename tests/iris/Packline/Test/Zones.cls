/// Packline's own dataset in SCO's data model (Packline.Zones, docs/DATASET.md), through
/// the REST API. Run with scripts/test-iris.sh.
Class Packline.Test.Zones Extends Packline.Test.Case
{

/// Setup defined the custom object and loaded the 672 readings; a second load adds none.
Method TestReadingsLoaded()
{
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.ZoneReading"), "ZoneReading is in SCO's data model")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.ZoneReading WHERE locationId = 'LOC-WARE-001' AND zoneId IN ('DOCK', 'CANDY', 'COOKIE', 'CHOC') AND readingTime BETWEEN '2026-12-04 07:00:00' AND '2026-12-11 06:00:00')
    do $$$AssertEquals(n, 672, "4 zones x 168 hours")
    set all = ##class(Packline.Loader).Count("ZoneReading")
    do $$$AssertStatusOK(##class(Packline.Zones).Load($system.Util.ManagerDirectory()_"packline-test-zones"))
    do $$$AssertEquals(##class(Packline.Loader).Count("ZoneReading"), all, "loading again adds nothing")
}

/// The zone readings are sample data: a check on the Weather page, not a card. The plan
/// has no zone line and SCO no zone issue for it.
Method TestNoCardFromSampleData()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), n = 0
    while it.%GetNext(, .a) { if a.kind = "zone" set n = n + 1 }
    do $$$AssertEquals(n, 0, "no zone line on the plan")
    do $$$AssertStatusOK(##class(Packline.Actions).Raise("2026-12-11"))
    // An install from before this change had one: the hourly re-check closes it.
    do $$$AssertStatusOK(##class(Packline.Actions).Reconcile("2026-12-11"))
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Issue WHERE uid %STARTSWITH ? AND status <> 'closed'", ##class(Packline.Actions).Line()_"2026-12-11-zone")
    do rs.%Next()
    do $$$AssertEquals(rs.n, 0, "and no open zone issue in SCO")
}

/// GET /zones: the candy aisle's damp spell on Wed 9 Dec, the dock's receiving hours.
Method TestZonesRoute()
{
    set out = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals(out.zones.%Size(), 4)
    do $$$AssertEquals(out.zones.%Get(1).zoneId, "CANDY")
    set candy = out.zones.%Get(1), dock = out.zones.%Get(0)
    do $$$AssertTrue($isobject(..Spell(candy, "2026-12-09T10:00")), "the candy aisle's sample damp spell")
    if '..SentReadings() {
        do $$$AssertEquals(candy.spells.%Size(), 1, "one damp spell in the candy aisle")
        do $$$AssertEquals(dock.spells.%Size(), 5, "the dock: five weekdays of receiving")
    } else {
        do $$$LogMessage("sensor readings were sent (the README walk): the spell counts are checked on a fresh install")
        do $$$AssertTrue(dock.spells.%Size() >= 5, "the dock: five weekdays of receiving")
    }
}

/// POST /zones/readings: a real sensor's readings go into SC_Data.ZoneReading, by zone and
/// hour, so a second reading for the same hour replaces the first (as a real one replaces a
/// sample one); a bad reading is a 400 and writes nothing. A test zone, deleted again.
Method TestSensorReadingsRoute()
{
    set type = "application/json"
    set yours = ##class(Packline.Test.API).Call("GET", "/zones", "", .status).feed.yours
    set out = ##class(Packline.Test.API).Call("POST", "/zones/readings", {"zone":"TESTZONE","time":"2026-12-11 07:00","humidity":71,"temperatureC":14.8}.%ToJSON(), .status, , type)
    do $$$AssertEquals(status, 201)
    do $$$AssertEquals(out.saved_"/"_out.replaced, "1/0", "one new reading")
    do $$$AssertEquals(out.uids.%Get(0), "TESTZONE-2026121107", "its uid is zone and hour, as the sample's")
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
    // GET /zones tells the user's readings from the sample's (the Weather page's label).
    set z = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(z.feed.state, "mixed", "your readings beside the sample")
    do $$$AssertEquals(z.feed.yours, yours + 2, "the two sent here beside any sent before")
    &sql(DELETE FROM SC_Data.ZoneReading WHERE zoneId = 'TESTZONE')
    kill ^Packline("ZoneFeed", "TESTZONE-2026121107"), ^Packline("ZoneFeed", "TESTZONE-2026121108")
    set z = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(z.feed.yours, yours, "deleted again: the readings sent before the test are still there")
}

}

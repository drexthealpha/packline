/// The warehouse's zone readings (docs/DATASET.md): setup defines the custom object
/// ZoneReading in SCO's data model (SCO's data model API) and loads Packline's own dataset
/// into it, generated sample readings (LoadSamples, source "sample"), which are shown apart and
/// count for nothing. A real sensor, or Sam typing in a handheld meter's reading on the Weather
/// page, sends readings to POST /packline/zones/readings (Save); the Weather page reads them
/// back (GET /packline/zones).
Class Packline.Zones
{

Parameter OBJECT = "ZoneReading";

/// Defines the custom object in SCO's data model once (SCO's CreateCustomObject).
ClassMethod Define() As %Status
{
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    set attr = []
    // SCO checks each description with a pattern: plain words only, no brackets.
    for spec = $lb("zoneId", "String", 1, "Zone of the warehouse"),
               $lb("zoneName", "String", 0, "Name of the zone"),
               $lb("locationId", "String", 1, "Warehouse location"),
               $lb("readingTime", "DateTime", 1, "Hour of the reading in warehouse local time"),
               $lb("relativeHumidity", "Integer", 1, "Relative humidity percent measured in the zone"),
               $lb("temperatureC", "Numeric", 0, "Air temperature in degrees C measured in the zone"),
               $lb("source", "String", 0, "How the reading was taken sensor or meter for a handheld meter reading typed in or sample for a generated sample reading") {
        set a = {"name":($list(spec)), "dataType":($list(spec, 2)), "required":($list(spec, 3)), "description":($list(spec, 4))}
        do:$list(spec, 2)="String" a.%Set("maxLength", 64)
        do attr.%Push(a)
    }
    set block = {"objectName":(..#OBJECT), "description":"Hourly humidity reading in a warehouse zone from a sensor or a handheld meter, Packline's own dataset.", "attributes":(attr)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.CustomObjectApiImpl).CreateCustomDataObject(block)
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not define "_..#OBJECT_": "_$select($isobject(res):res.%ToJSON(), 1:res))
}

/// Readings (POST /packline/zones/readings) from a real sensor, or typed in on the Weather page
/// from a handheld meter (source "meter"), written into SC_Data.ZoneReading the same way:
/// checked by zones.readings_from; a reading for a zone and hour that is there already
/// replaces it. Returns JSON {"saved", "replaced", "uids"},
/// or {"error"} with nothing written.
ClassMethod Save(body As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    try:
        data = json.loads(body)
    except ValueError:
        return json.dumps({"error": "the body is not JSON, e.g. " + zones.READING_EXAMPLE})
    rows, err = zones.readings_from(data, iris.cls("Packline.Humidity").Home() or zones.LOCATION)
    if err:
        return json.dumps({"error": err})
    if not iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        sc = iris.cls("Packline.Zones").Define()
        if not iris.cls("%SYSTEM.Status").IsOK(sc):
            return json.dumps({"error": iris.cls("%SYSTEM.Status").GetErrorText(sc)})
    cols = ("zoneId", "zoneName", "locationId", "readingTime", "relativeHumidity", "temperatureC")
    # How each reading was taken (a sensor, or a handheld meter typed in on the Weather page):
    # kept where the object has the column (an install from before it had none).
    if iris.cls("%Dictionary.CompiledProperty")._ExistsId("SC.Data.ZoneReading||source"):
        cols += ("source",)
    replaced = 0
    for r in rows:
        # A value left out (temperatureC) is SQL NULL, written in the statement, not passed.
        given = [c for c in cols if r[c] is not None]
        vals = [r[c] for c in given]
        if list(iris.sql.exec("SELECT ID FROM SC_Data.ZoneReading WHERE uid = ?", r["uid"])):
            sets = [c + (" = ?" if c in given else " = NULL") for c in cols]
            iris.sql.exec("UPDATE SC_Data.ZoneReading SET " + ", ".join(sets) + " WHERE uid = ?", *vals, r["uid"])
            replaced += 1
        else:
            # SCO stamps recordCreatedTime and lastUpdatedTime itself.
            iris.sql.exec("INSERT INTO SC_Data.ZoneReading (uid, " + ", ".join(given) + ") VALUES (?, "
                          + ", ".join("?" for _ in given) + ")", r["uid"], *vals)
    # When each hour was sent (the Weather page says when the last one came).
    feed = iris.gref("^Packline")
    for r in rows:
        feed.set(["ZoneFeed", r["uid"]], str(iris.cls("%Library.UTC").NowLocal())[:16])
    # Real readings arrived: the calibration (Packline.Humidity.Fits) is worked out again.
    feed.kill(["Fit"])
    return json.dumps({"saved": len(rows), "replaced": replaced, "uids": [r["uid"] for r in rows]})
}

/// Packline's own dataset into SC_Data.ZoneReading: the generated sample readings
/// (sample-data/zone-readings.csv, made by packline.samples at the default set point with no
/// dehumidifier; at another set point or with the dehumidifier setting on, the same method is
/// run again with them). The earlier samples go first, so a
/// rerun or a new set point leaves one set. Real readings are never touched. Returns the count.
ClassMethod LoadSamples(appDir As %String = "/opt/packline/") As %Integer [ Language = python ]
{
    import iris, os
    from packline import samples
    if not iris.cls("%Dictionary.CompiledProperty")._ExistsId("SC.Data.ZoneReading||source"):
        return 0
    me = iris.cls("Packline.Humidity")
    loc = me.Home() or samples.weather.HOME
    rows = samples.zone_rows(samples.for_setting(float(me.InsideC()), bool(me.Dehumidifier()),
                                                 os.path.join(appDir, "sample-data", "zone-readings.csv")), loc)
    # A DELETE that finds nothing (SQLCODE 100) raises here: only when there are some.
    if list(iris.sql.exec("SELECT TOP 1 ID FROM SC_Data.ZoneReading WHERE source = ?", samples.SOURCE)):
        iris.sql.exec("DELETE FROM SC_Data.ZoneReading WHERE source = ?", samples.SOURCE)
    cols = ("uid", "zoneId", "zoneName", "locationId", "readingTime", "relativeHumidity", "temperatureC", "source")
    sql = "INSERT INTO SC_Data.ZoneReading (" + ", ".join(cols) + ") VALUES (" + ", ".join("?" for _ in cols) + ")"
    for r in rows:
        iris.sql.exec(sql, *[r[c] for c in cols])
    return len(rows)
}

/// Packline's own dataset into SCO's own inventory: each lot's number and place (zone and bin,
/// sample-data/lot-locations.csv) into SC_Data.ProductInventory's lotNumber and locationNumber,
/// which the contest data leaves empty. A lot that has its own values already keeps them.
/// Returns the count written.
ClassMethod LoadLots(appDir As %String = "/opt/packline/") As %Integer [ Language = python ]
{
    import iris, os
    from packline import samples
    table = samples.lot_table(os.path.join(appDir, "sample-data", "lot-locations.csv"))
    n = 0
    for uid, num, loc in list(iris.sql.exec("SELECT uid, lotNumber, locationNumber FROM SC_Data.ProductInventory")):
        t = table.get(uid)
        if not t or (num or loc):
            continue
        iris.sql.exec("UPDATE SC_Data.ProductInventory SET lotNumber = ?, locationNumber = ? WHERE uid = ?",
                      t["lotNumber"], t["locationNumber"], uid)
        n += 1
    return n
}

ClassMethod Example() As %String [ Language = python ]
{
    from packline import zones
    return zones.READING_EXAMPLE
}

/// The readings from SC_Data.ZoneReading, summed up per zone (zones.summary), with the
/// forecast estimate checked against them (zones.estimate_check), as JSON.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    me = iris.cls("Packline.Humidity")
    threshold = int(me.Threshold())
    loc = me.Home() or zones.LOCATION
    rows = []
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        how = "source" if iris.cls("%Dictionary.CompiledProperty")._ExistsId("SC.Data.ZoneReading||source") else "''"
        rows = [{"zoneId": r[0], "zoneName": r[1], "readingTime": r[2], "relativeHumidity": r[3], "temperatureC": r[4], "uid": r[5],
                 "source": r[6] or "sensor"}
                for r in iris.sql.exec("SELECT zoneId, zoneName, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), "
                                       "relativeHumidity, temperatureC, uid, " + how + " FROM SC_Data.ZoneReading WHERE locationId = ?", loc)]
    # When the last of them was sent (Save keeps the time per hour).
    feed, here = iris.gref("^Packline"), {r["uid"] for r in rows}
    last, key = None, ""
    while True:
        key = feed.order(["ZoneFeed", key])
        if key is None:
            break
        if key in here:
            last = max(last or "", feed.get(["ZoneFeed", key]) or "")
    # The forecast estimate for the same hours, to check it against the readings.
    estimate = json.loads(me.Rows(loc)) if rows else []
    return json.dumps(zones.summary(rows, threshold, last=last, estimate=estimate, dehumidifier=bool(me.Dehumidifier())))
}

}

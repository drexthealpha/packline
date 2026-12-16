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
/// from a handheld meter (source "meter"), checked by zones.readings_from, then written into
/// SC_Data.ZoneReading by SCO's Data Integration pipeline Readings (Pipeline): a reading for a
/// zone and hour that is there already replaces it. Returns JSON {"saved", "replaced", "uids"},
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
    # Through SCO's Data Integration pipeline Readings (src/di): message, DTL, business process.
    replaced = sum(1 for r in rows if list(iris.sql.exec("SELECT ID FROM SC_Data.ZoneReading WHERE uid = ?", r["uid"])))
    out = json.loads(iris.cls("Packline.Zones").Pipeline(json.dumps(rows)))
    if out.get("error"):
        return json.dumps({"error": out["error"]})
    iris.cls("Packline.Zones").Fed(json.dumps(out["uids"]))
    return json.dumps({"saved": len(rows), "replaced": replaced, "uids": [r["uid"] for r in rows]})
}

/// Sends checked readings (a JSON list of ZoneReading rows) through SCO's Data Integration
/// pipeline Readings, by its adapterless business service in the production, and returns its
/// answer: JSON {"saved", "uids", "error"}.
ClassMethod Pipeline(rowsJson As %String) As %String
{
    set sc = ##class(Ens.Director).CreateBusinessService("Packline.Integration.BS.ReadingsService", .svc)
    quit:$$$ISERR(sc) {"error":("SCO's Data Integration pipeline Readings is not running in the production: "_$system.Status.GetErrorText(sc))}.%ToJSON()
    set sc = svc.ProcessInput(##class(Ens.StringContainer).%New(rowsJson), .out)
    kill svc
    quit:$$$ISERR(sc) {"error":($system.Status.GetErrorText(sc))}.%ToJSON()
    quit $select($isobject($get(out)): out.StringValue, 1: {"error":"SCO's Data Integration pipeline Readings gave no answer"}.%ToJSON())
}

/// A CSV file of readings (the pipeline's file source), checked: JSON {"rows"} or {"error"}.
ClassMethod FromCsv(text As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    rows, err = zones.readings_from_csv(text, iris.cls("Packline.Humidity").Home() or zones.LOCATION)
    return json.dumps({"rows": rows or [], "error": err or ""})
}

/// Readings that came in (their uids, JSON): when each hour was sent, for the Weather page's
/// "last" line; and the calibration (Packline.Humidity.Fits) is worked out again.
ClassMethod Fed(uidsJson As %String) [ Language = python ]
{
    import iris, json
    feed = iris.gref("^Packline")
    now = str(iris.cls("%Library.UTC").NowLocal())[:16]
    for uid in json.loads(uidsJson or "[]"):
        feed.set(["ZoneFeed", uid], now)
    feed.kill(["Fit"])
}

/// The readings folder the pipeline's file source polls (setup makes it).
ClassMethod Folder() As %String
{
    quit $get(^Packline("ReadingsDir"))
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
    out = zones.summary(rows, threshold, last=last, estimate=estimate, dehumidifier=bool(me.Dehumidifier()))
    # The file source of SCO's Data Integration pipeline Readings: its folder and its last file.
    try:
        lastfile = json.loads(feed.get(["ReadingsFile"]) or "null")
    except ValueError:
        lastfile = None
    out["files"] = {"folder": feed.get(["ReadingsDir"]) or "", "last": lastfile}
    return json.dumps(out)
}

}

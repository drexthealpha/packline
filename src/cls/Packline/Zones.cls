/// Packline's own dataset (docs/DATASET.md): a week of hourly readings from four humidity
/// sensors inside the warehouse, made by src/python/packline/zones.py from a fixed seed.
/// Setup defines the custom object ZoneReading in SCO's data model (SCO's data model API),
/// writes the CSV file next to the remapped contest files and loads it into
/// SC_Data.ZoneReading with Packline.Loader, like the contest files. The Weather page reads
/// it back (GET /packline/zones): damp spells measured in each zone, and what to check.
/// A real sensor feed replaces the sample: POST /packline/zones/readings (Save).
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
               $lb("temperatureC", "Numeric", 0, "Air temperature in degrees C measured in the zone") {
        set a = {"name":($list(spec)), "dataType":($list(spec, 2)), "required":($list(spec, 3)), "description":($list(spec, 4))}
        do:$list(spec, 2)="String" a.%Set("maxLength", 64)
        do attr.%Push(a)
    }
    set block = {"objectName":(..#OBJECT), "description":"Hourly humidity sensor reading in a warehouse zone, Packline's own dataset.", "attributes":(attr)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.CustomObjectApiImpl).CreateCustomDataObject(block)
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not define "_..#OBJECT_": "_$select($isobject(res):res.%ToJSON(), 1:res))
}

/// Defines the object, writes dataDir/zoneReadings.csv and loads it (skipped when loaded).
ClassMethod Load(dataDir As %String) As %Status
{
    $$$QuitOnError(..Define())
    set file = ..Write(##class(%File).NormalizeDirectory(dataDir))
    quit:file="" $$$ERROR($$$GeneralError, "could not write the zone readings in "_dataDir)
    quit ##class(Packline.Loader).LoadFile(file, ..#OBJECT)
}

ClassMethod Write(dataDir As %String) As %String [ Language = python ]
{
    import iris
    from packline import zones
    return zones.write_csv(dataDir, location=iris.cls("Packline.Humidity").Home() or zones.LOCATION)
}

/// A real sensor's readings (POST /packline/zones/readings), written into SC_Data.ZoneReading:
/// checked by zones.readings_from; a reading for a zone and hour that is there already (a
/// sample one, or one sent before) replaces it. Returns JSON {"saved", "replaced", "uids"},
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
    # Which hours are the user's own readings, not the sample's (the Weather page says so).
    feed = iris.gref("^Packline")
    for r in rows:
        feed.set(["ZoneFeed", r["uid"]], str(iris.cls("%Library.UTC").NowLocal())[:16])
    # Real readings arrived: the calibration (Packline.Humidity.Fits) is worked out again.
    feed.kill(["Fit"])
    return json.dumps({"saved": len(rows), "replaced": replaced, "uids": [r["uid"] for r in rows]})
}

ClassMethod Example() As %String [ Language = python ]
{
    from packline import zones
    return zones.READING_EXAMPLE
}

/// The readings from SC_Data.ZoneReading, summed up per zone (zones.summary), as JSON.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    me = iris.cls("Packline.Humidity")
    threshold = int(me.Threshold())
    loc = me.Home() or zones.LOCATION
    rows = []
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        rows = [{"zoneId": r[0], "zoneName": r[1], "readingTime": r[2], "relativeHumidity": r[3], "temperatureC": r[4], "uid": r[5]}
                for r in iris.sql.exec("SELECT zoneId, zoneName, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), "
                                       "relativeHumidity, temperatureC, uid FROM SC_Data.ZoneReading WHERE locationId = ?", loc)]
    # The hours a real sensor sent (Save) that are still there; the rest are the sample's.
    feed, here = iris.gref("^Packline"), {r["uid"] for r in rows}
    yours, last, key = 0, None, ""
    while True:
        key = feed.order(["ZoneFeed", key])
        if key is None:
            break
        if key in here:
            yours += 1
            last = max(last or "", feed.get(["ZoneFeed", key]) or "")
    return json.dumps(zones.summary(rows, threshold, yours=yours, last=last))
}

}

/// Packline's own dataset (docs/DATASET.md): a week of hourly readings from four humidity
/// sensors inside the warehouse, made by src/python/packline/zones.py from a fixed seed.
/// Setup defines the custom object ZoneReading in SCO's data model (SCO's data model API),
/// writes the CSV file next to the remapped contest files and loads it into
/// SC_Data.ZoneReading with Packline.Loader, like the contest files. The Weather page reads
/// it back (GET /packline/zones): damp spells measured in each zone, and what to check.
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
    from packline import zones
    return zones.write_csv(dataDir)
}

/// The readings from SC_Data.ZoneReading, summed up per zone (zones.summary), as JSON.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    threshold = int(iris.cls("Packline.Humidity").Threshold())
    rows = []
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        rows = [{"zoneId": r[0], "zoneName": r[1], "readingTime": r[2], "relativeHumidity": r[3], "temperatureC": r[4]}
                for r in iris.sql.exec("SELECT zoneId, zoneName, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), "
                                       "relativeHumidity, temperatureC FROM SC_Data.ZoneReading WHERE locationId = ?",
                                       zones.LOCATION)]
    return json.dumps(zones.summary(rows, threshold))
}

}

/// The forecast into SCO's own data model through an SCO Data Integration pipeline, in the shape
/// SCO's Data Integration wizard generates: a CSV file source, a request message, a business
/// service that reads the file (file inbound adapter, source kept, each file read once), a DTL
/// that maps each column onto SCO's class, and a business process that upserts the record.
/// SCO Community Edition ships no generator for these (none of its SC.* classes builds a
/// pipeline), and the wizard's sources are CSV files and SQL, not HTTP: so Load writes the
/// fetched forecast as the CSV file the service polls. The pipeline (src/di, package
/// Packline.Integration) runs in SCO's own production; its target is the custom object
/// WeatherReading (SC_Data.WeatherReading, defined through SCO's data model API, Define).
/// Load writes each fetch as that CSV file and waits until the pipeline has taken it in.
/// Packline's damp-air rules read SCO's copy (Packline.Humidity.Rows). A file the pipeline
/// did not load in full is an SCO issue (Packline.Humidity.UploadIssue).
Class Packline.WeatherIntegration
{

Parameter OBJECT = "WeatherReading";

/// The pipeline's source file, as SCO's Data Integration file source reads it: one CSV in a
/// folder of the IRIS data directory (durable), written again for each fetch.
Parameter FILE = "packline-weather.csv";

/// The pipeline's source folder (Packline.Integration.BS.WeatherService polls it).
ClassMethod Folder() As %String
{
    quit ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"packline-weather")
}

/// Makes the source folder, before the pipeline's service first polls it.
ClassMethod MakeFolder() As %Status
{
    set dir = ..Folder()
    quit:##class(%File).DirectoryExists(dir) $$$OK
    quit:##class(%File).CreateDirectoryChain(dir) $$$OK
    quit $$$ERROR($$$GeneralError, "cannot make the pipeline's folder "_dir)
}

/// The CSV columns, in order: the source fields of the pipeline's request message.
Parameter COLUMNS = "uid,locationId,readingTime,relativeHumidity,temperatureC,dewPointC,rainPct,source";

/// Defines the custom object in SCO's data model once (SCO's CreateCustomObject).
ClassMethod Define() As %Status
{
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    set attr = []
    // SCO checks each description with a pattern: plain words only, no brackets.
    for spec = $lb("locationId", "String", 1, "Warehouse location"),
               $lb("readingTime", "DateTime", 1, "Forecast hour in warehouse local time"),
               $lb("relativeHumidity", "Integer", 0, "Outdoor relative humidity percent"),
               $lb("temperatureC", "Numeric", 0, "Outdoor temperature in degrees C"),
               $lb("dewPointC", "Numeric", 0, "Outdoor dew point in degrees C"),
               $lb("rainPct", "Integer", 0, "Chance of rain percent"),
               $lb("source", "String", 0, "nws for live or mock for recorded") {
        set a = {"name":($list(spec)), "dataType":($list(spec, 2)), "required":($list(spec, 3)), "description":($list(spec, 4))}
        do:$list(spec, 2)="String" a.%Set("maxLength", 64)
        do attr.%Push(a)
    }
    set block = {"objectName":(..#OBJECT), "description":"Hourly weather forecast for a location (National Weather Service), loaded by an SCO Data Integration pipeline.", "attributes":(attr)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.CustomObjectApiImpl).CreateCustomDataObject(block)
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not define "_..#OBJECT_": "_$select($isobject(res):res.%ToJSON(), 1:res))
}

/// Writes the readings (JSON rows: time, rh, tempC, dewC, rainPct) as the pipeline's CSV
/// source file, then waits until the pipeline's business service has read it and checks that
/// every row is in SC_Data.WeatherReading. An error says what is missing. rows returns how
/// many hours the file held.
ClassMethod Load(rowsJson As %String, location As %String, source As %String, Output rows As %Integer) As %Status
{
    set rows = 0
    $$$QuitOnError(..Define())
    $$$QuitOnError(..MakeFolder())
    set dir = ..Folder()
    // Written beside the file first and then renamed, so the adapter never reads half a file.
    set tmp = dir_"packline-weather.tmp", file = ##class(%Stream.FileCharacter).%New()
    $$$QuitOnError(file.LinkToFile(tmp))
    do file.WriteLine(..#COLUMNS)
    set it = ##class(%DynamicArray).%FromJSON(rowsJson).%GetIterator(), first = "", last = ""
    while it.%GetNext(, .r) {
        set t = $translate(r.time, "T", " ")_":00"
        set:first="" first = t
        set last = t
        do file.WriteLine(location_"-"_$translate(r.time, "-:")_","_location_","_t_","_r.rh_","_r.tempC_","_r.dewC_","_r.rainPct_","_source)
        set rows = rows + 1
    }
    quit:rows=0 $$$OK
    $$$QuitOnError(file.%Save())
    kill file
    // The file's number: the business service records it once it has read the file (Wait).
    set seq = $increment(^Packline("WeatherDI", "sent"))
    set target = dir_..#FILE
    do ##class(%File).Delete(target)
    if '##class(%File).Rename(tmp, target) quit $$$ERROR($$$GeneralError, "cannot write the pipeline's file "_target)
    if '..Wait(seq, 45) quit $$$ERROR($$$GeneralError, "SCO's Data Integration pipeline (Packline.Integration.BS.WeatherService) had not read the forecast file after 45 s: is it running in the production?")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.WeatherReading WHERE locationId = :location AND source = :source AND readingTime BETWEEN :first AND :last)
    set n = $select(SQLCODE = 0: +n, 1: 0)
    quit:n>=rows $$$OK
    quit $$$ERROR($$$GeneralError, "SCO's Data Integration pipeline loaded "_n_" of "_rows_" hours; the production's event log says why")
}

/// Waits until the pipeline's business service has read file number seq, up to `seconds`.
/// The service polls its folder every 2 s.
ClassMethod Wait(seq As %Integer, seconds As %Integer = 45) As %Boolean
{
    set end = $zh + seconds
    for {
        quit:$get(^Packline("WeatherDI", "done"))>=seq
        quit:$zh>end
        hang 0.5
    }
    quit $get(^Packline("WeatherDI", "done")) >= seq
}

}

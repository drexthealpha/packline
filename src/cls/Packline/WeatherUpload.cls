/// The forecast into SCO's own data model through SCO's Data Integration: each fetch is
/// written as a CSV file and sent through SCO's bulk upload (POST
/// /api/SC/scdata/v1/bulkupload, fileSource "attached", upsert on uid) into the custom
/// object WeatherReading (SC_Data.WeatherReading, defined through SCO's data model API).
/// SCO's own production loads it (Bulk Upload Queue Uploads, then Bulk Upload Process Job).
/// Load waits for that, and Packline's damp-air rules read SCO's copy (Packline.Humidity.Rows):
/// SCO holds the one copy of the forecast. An upload SCO refuses or fails is an SCO issue.
Class Packline.WeatherUpload
{

Parameter OBJECT = "WeatherReading";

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
    set block = {"objectName":(..#OBJECT), "description":"Hourly weather forecast for a location (National Weather Service), loaded by Packline through SCO bulk upload.", "attributes":(attr)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.CustomObjectApiImpl).CreateCustomDataObject(block)
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not define "_..#OBJECT_": "_$select($isobject(res):res.%ToJSON(), 1:res))
}

/// Sends the readings (JSON rows: time, rh, tempC, dewC, rainPct) through SCO's bulk upload.
/// Returns SCO's upload id; SCO's production picks the file up within half a minute (its
/// queue service polls every 30 s) and loads it (see Wait). record=0 (the unit test) leaves
/// the warehouse's last upload, which LastStatus reports, as it was.
ClassMethod Send(rowsJson As %String, location As %String, source As %String, Output uploadId As %String, record As %Boolean = 1) As %Status
{
    set uploadId = ""
    $$$QuitOnError(..Define())
    set file = ##class(%Stream.TmpCharacter).%New()
    do file.WriteLine("uid,locationId,readingTime,relativeHumidity,temperatureC,dewPointC,rainPct,source")
    set it = ##class(%DynamicArray).%FromJSON(rowsJson).%GetIterator(), n = 0
    while it.%GetNext(, .r) {
        set t = $translate(r.time, "T", " ")_":00"
        do file.WriteLine(location_"-"_$translate(r.time, "-:")_","_location_","_t_","_r.rh_","_r.tempC_","_r.dewC_","_r.rainPct_","_source)
        set n = n + 1
    }
    quit:n=0 $$$OK
    do file.Rewind()
    set map = []
    for col = "uid", "locationId", "readingTime", "relativeHumidity", "temperatureC", "dewPointC", "rainPct", "source" {
        set m = {"attributeName":(col), "mappingType":"direct", "csvColumnHeader":(col)}
        do:col="readingTime" m.%Set("datetimeFormat", "YYYY-MM-DD HH:MM:SS")
        do map.%Push(m)
    }
    set body = {"targetObject":(..#OBJECT), "uploadType":"upsert", "priority":"high", "uidAutoGeneration":"false",
                "file":{"fileSource":"attached", "fileName":"packline-weather", "fileType":"csv", "csvSpec":{"delimiter":",", "hasHeaderRow":"true"}},
                "mapping":(map)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    // This release prints a line while it takes the file: to the null device, so that the
    // print cannot end up in an answer of Packline's API.
    set io = $io, null = ##class(%Device).GetNullDevice()
    open null use null
    try { set res = ##class(SC.Core.API.Data.BulkUploadApiImpl).UploadData(file, body.%ToJSON()) } catch ex { }
    use io close null
    if $isobject($get(ex)) quit ex.AsStatus()
    if '$isobject(res) set res = ##class(%DynamicObject).%FromJSON(res)
    set uploadId = res.uploadId
    if res.Status '= "Succeeded" quit $$$ERROR($$$GeneralError, "SCO bulk upload refused the forecast: "_res.Message)
    set:record ^Packline("WeatherUpload") = uploadId
    quit $$$OK
}

/// Sends the readings (Send) and waits until SCO's production has loaded them (Wait). An
/// error when SCO refused the file, its upload did not end complete, or a row failed, with
/// SCO's own words for it.
ClassMethod Load(rowsJson As %String, location As %String, source As %String, Output uploadId As %String) As %Status
{
    $$$QuitOnError(..Send(rowsJson, location, source, .uploadId))
    quit:uploadId="" $$$OK
    set st = ..Wait(uploadId, 45)
    set s = $select($isobject(st): st.status, 1: "")
    set failed = $select($isobject(st) && $isobject(st.uploadDetails): +st.uploadDetails.failedRecords, 1: 0)
    quit:(s = "complete")&&('failed) $$$OK
    set why = $case(s, "": "SCO did not report on it", "complete": failed_" rows failed", :"it ended "_s_$select(failed: ", "_failed_" rows failed", 1: ""))
    if (s '= "") && ('$listfind($lb("complete", "failed", "partial"), $zconvert(s, "L"))) set why = "SCO's production had not loaded it after 45 s (status "_s_")"
    quit $$$ERROR($$$GeneralError, "SCO bulk upload "_uploadId_": "_why)
}

/// The state of an upload as SCO reports it (GET /bulkupload/:id), by default the last one
/// Send recorded, or "". SCO's status goes Received, then "in progress", then complete
/// (or failed, partial).
ClassMethod LastStatus(id As %String = {$get(^Packline("WeatherUpload"))}) As %DynamicObject
{
    quit:id="" ""
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    // This release prints a line here too: to the null device, as in Send.
    set io = $io, null = ##class(%Device).GetNullDevice(), res = ""
    open null use null
    try { set res = ##class(SC.Core.API.Data.BulkUploadApiImpl).GetUploadStatus(id) } catch ex { }
    use io close null
    if $isobject($get(ex)) throw ex
    quit $select($isobject(res): res, 1: ##class(%DynamicObject).%FromJSON(res))
}

/// Waits until SCO's production has finished with an upload (status complete, failed or
/// partial, in any case), up to `seconds`, and returns SCO's last answer for it. A file waits
/// for the next run of SCO's queue service (every 30 s), then loads in well under a second.
ClassMethod Wait(id As %String, seconds As %Integer = 90) As %DynamicObject
{
    set end = $zh + seconds
    for {
        set st = ..LastStatus(id)
        set s = $select($isobject(st): $zconvert(st.status, "L"), 1: "")
        quit:$listfind($lb("complete", "failed", "partial"), s)
        quit:$zh>end
        hang 1
    }
    quit st
}

}

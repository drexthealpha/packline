/// The forecast into SCO's own data model through an SCO Data Integration pipeline in SCO's
/// interoperability production (src/di, package Packline.Integration). The weather source is an
/// external web API, so the pipeline is the standard pull-then-load shape: a business operation
/// with IRIS's HTTP outbound adapter fetches the forecast and saves it in the weather folder, and
/// the pipeline's file source loads it through a request message, a DTL field mapping and a BPL
/// process that saves the SCO object. The zone readings use the same file source shape
/// (pipeline Readings, Packline.Integration.BS.ReadingsFileService), so a site with a weather
/// feed already landing as files only points the file source at it.
///   business service  Packline.Integration.BS.WeatherService: the entry point, one request
///                     per warehouse (Load calls it); saves the fetched forecast in the weather
///                     folder and waits for the file source's load
///   file source       Packline.Integration.BS.WeatherFileService: the File inbound adapter on
///                     the weather folder, one message per hour to the business process
///   business operation Packline.Integration.BO.WeatherOperation: fetches the hourly forecast
///                     with the standard HTTP outbound adapter, from api.weather.gov (Live) or
///                     the weather-mock container's recorded 10 Dec forecast (Recorded), as its
///                     production setting Forecast says (UseForecast)
///   request message   Packline.Integration.Message.WeatherRequest, one per hour
///   DTL               Packline.Integration.DTL.WeatherTransformation, each field onto SCO's class
///   business process  Packline.Integration.BP.WeatherProcess, upserts the record by uid
/// The target is the custom object WeatherReading (SC_Data.WeatherReading, defined through
/// SCO's data model API, Define). Packline's damp-air rules read SCO's copy
/// (Packline.Humidity.Rows). A forecast the pipeline did not load in full is an SCO issue
/// (Packline.Humidity.UploadIssue).
Class Packline.WeatherIntegration
{

Parameter OBJECT = "WeatherReading";

/// The pipeline's entry point and its fetching operation, by their names in the production.
Parameter SERVICE = "Packline.Integration.BS.WeatherService";

Parameter OPERATION = "Packline.Integration.BO.WeatherOperation";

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

/// Runs the pipeline for one warehouse: the business service has the operation fetch the
/// forecast at lat, lon over HTTP, sends each hour through the DTL into SC_Data.WeatherReading
/// and answers how many hours it fetched and loaded (result, a ForecastLoaded). shift moves a
/// live forecast onto the contest's week; replace drops the warehouse's old hours first. The
/// status is an error only when the pipeline could not be run at all; a failed fetch or load
/// is said in result.fetchError or result.loadError.
ClassMethod Load(loc As %String, lat As %String, lon As %String, shift As %Integer = 0, replace As %Boolean = 0, Output result As %RegisteredObject) As %Status
{
    set result = ""
    $$$QuitOnError(..Define())
    set sc = ##class(Ens.Director).CreateBusinessService(..#SERVICE, .svc)
    quit:$$$ISERR(sc) $$$ERROR($$$GeneralError, "SCO's Data Integration pipeline Weather is not running in the production ("_..#SERVICE_"): "_$system.Status.GetErrorText(sc))
    set req = ##class(Packline.Integration.Message.ForecastRequest).%New()
    set req.locationId = loc, req.latitude = lat, req.longitude = lon, req.shiftDays = +shift, req.replace = +replace
    set sc = svc.ProcessInput(req, .result)
    kill svc
    quit:$$$ISERR(sc) sc
    quit:'$isobject(result) $$$ERROR($$$GeneralError, "SCO's Data Integration pipeline Weather gave no answer")
    quit $$$OK
}

/// The hours of a forecast payload (GeoJSON text) as the request message's fields, moved by
/// shift whole days (packline.weather.readings, to_contest), with when it was issued:
/// {"rows": [{"time", "rh", "tempC", "dewC", "rainPct"}], "issued"}.
ClassMethod Hours(payload As %String, shift As %Integer = 0) As %String [ Language = python ]
{
    import json
    from packline import weather
    try:
        data = json.loads(payload or "{}")
    except ValueError:
        return json.dumps({"rows": [], "issued": ""})
    rows = weather.readings(data) if (data.get("properties") or {}).get("periods") else []
    if int(shift or 0):
        rows = weather.to_contest(rows, int(shift))
    keep = ("time", "rh", "tempC", "dewC", "rainPct")
    return json.dumps({"rows": [{k: r.get(k) for k in keep} for r in rows],
                       "issued": (data.get("properties") or {}).get("generatedAt") or ""})
}

/// The production's setting that chooses the forecast: "live" or "recorded" (the business
/// operation's Forecast; "recorded" until the operation is in the production).
ClassMethod Forecast() As %String
{
    set v = ..Setting("Forecast")
    quit $select(v = "Live": "live", 1: "recorded")
}

/// One Host setting of the business operation as the running production has it ("" when unset
/// or not running: the operation's default then applies).
ClassMethod Setting(name As %String) As %String
{
    set prod = ##class(Ens.Director).GetActiveProductionName()
    quit:prod="" ""
    set v = ##class(Ens.Director).GetItemSettingValue(prod_"||"_..#OPERATION, "Host", name, .sc)
    quit $select($$$ISOK(sc): v, 1: "")
}

/// A Host setting of the business operation as the production's definition holds it: ""
/// when the item does not set it (its default applies). Needs rights on the production.
ClassMethod Explicit(name As %String) As %String
{
    set prod = ##class(Ens.Config.Production).%OpenId(##class(Ens.Director).GetActiveProductionName())
    quit:'$isobject(prod) ""
    set item = prod.FindItemByConfigName(..#OPERATION)
    quit:'$isobject(item) ""
    set s = item.FindSettingByName(name, "Host")
    quit $select($isobject(s): s.Value, 1: "")
}

/// Switches the forecast in the production's settings: to "live" or "recorded". The choice
/// goes through the pipeline as a message: the business service hands it to the business
/// operation, which points its HTTP adapter at the other server at once and records the
/// setting in the production's definition (SaveSettings), so it holds after a restart and
/// shows on the production's configuration page. The operation runs as the production, so
/// this works from Packline's page, whose user has no rights on the production itself.
ClassMethod UseForecast(to As %String) As %Status
{
    set sc = ##class(Ens.Director).CreateBusinessService(..#SERVICE, .svc)
    quit:$$$ISERR(sc) $$$ERROR($$$GeneralError, "SCO's Data Integration pipeline Weather is not running in the production ("_..#SERVICE_"): "_$system.Status.GetErrorText(sc))
    set req = ##class(Packline.Integration.Message.ForecastChoice).%New()
    set req.forecast = $select(to = "live": "Live", 1: "Recorded")
    set sc = svc.ProcessInput(req, .out)
    kill svc
    quit:$$$ISERR(sc) sc
    quit:..Forecast()'=to $$$ERROR($$$GeneralError, "the production's setting Forecast did not change to "_req.forecast)
    quit $$$OK
}

/// Records Host settings of the business operation in the production's definition (pairs of
/// name, value; a value of "" removes the setting, so its default applies), as an edit on the
/// production's configuration page does. changed returns whether anything changed.
ClassMethod SaveSettings(Output changed As %Boolean, args...) As %Status
{
    set changed = 0
    set prodName = ##class(Ens.Director).GetActiveProductionName()
    quit:prodName="" $$$ERROR($$$GeneralError, "no production is running in "_$namespace)
    set prod = ##class(Ens.Config.Production).%OpenId(prodName)
    quit:'$isobject(prod) $$$ERROR($$$GeneralError, "cannot open production "_prodName)
    set item = prod.FindItemByConfigName(..#OPERATION)
    quit:'$isobject(item) $$$ERROR($$$GeneralError, ..#OPERATION_" is not in the production")
    for i = 1:2:$get(args) {
        set name = args(i), value = $get(args(i + 1))
        set s = item.FindSettingByName(name, "Host")
        if value = "" {
            continue:'$isobject(s)
            for j = 1:1:item.Settings.Count() { if item.Settings.GetAt(j) = s { do item.Settings.RemoveAt(j) quit } }
            set changed = 1
            continue
        }
        if '$isobject(s) {
            set s = ##class(Ens.Config.Setting).%New(), s.Name = name, s.Target = "Host"
            do item.Settings.Insert(s)
        }
        continue:s.Value=value
        set s.Value = value, changed = 1
    }
    quit:'changed $$$OK
    $$$QuitOnError(item.%Save())
    quit prod.SaveToClass(item)
}

/// SaveSettings, then an update of the production, which restarts the business operation
/// with the new settings (setup and the tests; they run with rights on the production).
ClassMethod SetSettings(args...) As %Status
{
    $$$QuitOnError(..SaveSettings(.changed, args...))
    quit:'changed $$$OK
    quit ##class(Ens.Director).UpdateProduction(30)
}

/// Makes the TLS client configuration "Packline" in %SYS, used for the live forecast
/// (https://api.weather.gov): peers checked against the container's CA bundle.
ClassMethod MakeTLS() As %Status
{
    new $namespace
    set $namespace = "%SYS"
    quit:##class(Security.SSLConfigs).Exists("Packline") $$$OK
    set p("Description") = "Packline: the live weather forecast (api.weather.gov)"
    set p("Type") = 0, p("Enabled") = 1
    if ##class(%File).Exists("/etc/ssl/certs/ca-certificates.crt") {
        set p("VerifyPeer") = 1, p("CAFile") = "/etc/ssl/certs/ca-certificates.crt"
    }
    quit ##class(Security.SSLConfigs).Create("Packline", .p)
}

}

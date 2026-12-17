/// SCO Data Integration pipeline "Weather", file source: polls the weather folder (setup makes
/// it: /external/weather-in in the SCO container, ^Packline("WeatherDir")) every second for the
/// forecasts WeatherService fetched and saved there, one JSON file each: the forecast as the
/// weather server sent it and what to do with it (location, day shift, replace). Each hour goes
/// through the pipeline's message, DTL and business process into SCO's custom object
/// WeatherReading (WeatherService.LoadPayload). The file is deleted once read; what happened to
/// it is handed back to the waiting WeatherService (^Packline("WeatherFile", file)) and, if it
/// failed, logged in the production's event log.
Class Packline.Integration.BS.WeatherFileService Extends Packline.Integration.BS.WeatherService
{

Parameter ADAPTER = "EnsLib.File.InboundAdapter";

Method OnInit() As %Status
{
    set dir = $get(^Packline("WeatherDir"))
    set:dir'="" ..Adapter.FilePath = dir
    set ..Adapter.FileSpec = "*.json", ..Adapter.ArchivePath = "", ..Adapter.DeleteFromServer = 1
    quit $$$OK
}

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    // pInput: the file, as the File inbound adapter hands it (a character stream).
    set name = ##class(%File).GetFilename(pInput.Attributes("Filename"))
    set out = ##class(Packline.Integration.Message.ForecastLoaded).%New()
    try {
        do pInput.Rewind()
        set file = ##class(%DynamicObject).%FromJSON(pInput)
        set sc = ..LoadPayload(file.locationId, +file.shiftDays, +file.replace, file.source, file.payload, out)
        set:$$$ISERR(sc) out.loadError = $system.Status.GetErrorText(sc)
    } catch e {
        set out.loadError = "the forecast file could not be read: "_e.DisplayString()
    }
    do:out.loadError'="" ##class(Ens.Util.Log).LogError($classname(), "OnProcessInput", name_": "_out.loadError)
    set ^Packline("WeatherFile", name) = {"hours":(out.hours), "loaded":(out.loaded), "issued":(out.issued), "source":(out.source), "fetchError":(out.fetchError), "loadError":(out.loadError)}.%ToJSON()
    quit $$$OK
}

}

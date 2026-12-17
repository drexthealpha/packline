/// SCO Data Integration pipeline "Weather", business service: the pipeline's entry point.
/// For one warehouse (a ForecastRequest) it has the business operation fetch the forecast
/// over HTTP (Packline.Integration.BO.WeatherOperation), the one step SCO's Data Integration
/// sources lack, and saves the answer as a file in the weather folder (^Packline("WeatherDir")).
/// The pipeline's file source, WeatherFileService (a File inbound adapter, as the Data
/// Integration wizard generates), picks the file up and turns each hour into a request message
/// for the pipeline's business process, which maps it onto SCO's custom object WeatherReading
/// through the DTL and saves it. This service waits for that load and answers with a
/// ForecastLoaded. No adapter: Packline.WeatherIntegration.Load calls it
/// (Ens.Director.CreateBusinessService) from the hourly service, POST /humidity/check, the
/// Settings switch and setup, so every fetch is a message in the production's trace. It also
/// passes on Sam's Live / Recorded choice (a ForecastChoice) to the operation.
Class Packline.Integration.BS.WeatherService Extends Ens.BusinessService
{

/// The pipeline's business operation and business process.
Parameter OPERATION = "Packline.Integration.BO.WeatherOperation";

Parameter PROCESS = "Packline.Integration.BP.WeatherProcess";

/// How long the service waits for the file source to load a forecast (seconds).
Parameter WAIT = 60;

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    // Sam's Live / Recorded switch: to the operation, which owns the setting.
    if pInput.%IsA("Packline.Integration.Message.ForecastChoice") quit ..SendRequestSync(..#OPERATION, pInput, .pOutput, 30)
    set pOutput = ##class(Packline.Integration.Message.ForecastLoaded).%New()
    // 1. Fetch (the business operation's HTTP adapter). A failure is said in the answer and
    //    logged by the operation; nothing stored is touched.
    set sc = ..SendRequestSync(..#OPERATION, pInput, .payload, 90)
    if $$$ISERR(sc) || '$isobject($get(payload)) {
        set pOutput.fetchError = $select($$$ISERR(sc): $system.Status.GetErrorText(sc), 1: "the weather server sent nothing")
        quit $$$OK
    }
    set pOutput.source = payload.source
    // 2. Into the weather folder, for the pipeline's file source: the forecast as fetched and
    //    what to do with it. Written under a .part name and renamed, so the file source never
    //    reads half a file.
    set dir = $get(^Packline("WeatherDir"))
    if dir = "" set pOutput.loadError = "the weather folder is not set up: run ./setup.sh again" quit $$$OK
    set name = pInput.locationId_"-"_$translate($zdatetime($ztimestamp, 8, 1, 6), " :.", "")_"-"_$job_".json"
    do payload.payload.Rewind()
    set file = {"locationId":(pInput.locationId), "shiftDays":(+pInput.shiftDays), "replace":(''pInput.replace), "source":(payload.source), "payload":(payload.payload.Read(payload.payload.Size + 1))}
    set f = ##class(%Stream.FileCharacter).%New(), f.TranslateTable = "UTF8"
    $$$QuitOnError(f.LinkToFile(dir_name_".part"))
    do file.%ToJSON(f)
    $$$QuitOnError(f.%Save())
    kill f
    kill ^Packline("WeatherFile", name)
    if '##class(%File).Rename(dir_name_".part", dir_name) set pOutput.loadError = "could not put the forecast in the weather folder "_dir quit $$$OK
    // 3. Wait for the file source to load it (it polls every second).
    set until = $zhorolog + ..#WAIT
    while '$data(^Packline("WeatherFile", name)) && ($zhorolog < until) { hang 0.2 }
    set done = $get(^Packline("WeatherFile", name))
    kill ^Packline("WeatherFile", name)
    if done = "" {
        set pOutput.loadError = "SCO's Data Integration file source did not load the forecast within "_..#WAIT_" s ("_dir_name_"); the production's event log says why"
        quit $$$OK
    }
    set r = ##class(%DynamicObject).%FromJSON(done)
    set pOutput.hours = r.hours, pOutput.loaded = r.loaded, pOutput.issued = r.issued
    set:r.fetchError'="" pOutput.fetchError = r.fetchError
    set:r.loadError'="" pOutput.loadError = r.loadError
    quit $$$OK
}

/// The hours of one fetched forecast into SC_Data.WeatherReading, through the pipeline's
/// business process: what the file source does with each file. out: a ForecastLoaded.
Method LoadPayload(loc As %String, shift As %Integer, replace As %Boolean, source As %String, text As %String, out As Packline.Integration.Message.ForecastLoaded) As %Status
{
    set out.source = source
    // The hours in the answer, as the request message's fields (packline.weather.readings).
    set parsed = ##class(%DynamicObject).%FromJSON(##class(Packline.WeatherIntegration).Hours(text, shift))
    set out.issued = parsed.issued
    set rows = parsed.rows, out.hours = rows.%Size()
    if 'out.hours set out.fetchError = "the weather source answered with no hourly readings" quit $$$OK
    // A new day shift or source: the warehouse's old hours go first.
    if replace {
        &sql(DELETE FROM SC_Data.WeatherReading WHERE locationId = :loc)
    }
    // One message per hour to the business process (DTL onto WeatherReading, upsert by uid).
    set it = rows.%GetIterator(), first = "", last = "", sc = $$$OK
    while it.%GetNext(, .r) {
        set t = $translate(r.time, "T", " ")_":00"
        set:first="" first = t
        set last = t
        set m = ##class(Packline.Integration.Message.WeatherRequest).%New()
        set m.uid = loc_"-"_$translate(r.time, "-:")
        set m.locationId = loc, m.readingTime = t, m.relativeHumidity = r.rh, m.temperatureC = r.tempC
        set m.dewPointC = r.dewC, m.rainPct = r.rainPct, m.source = source
        set sc = ..SendRequestSync(..#PROCESS, m, .ignored, 30)
        quit:$$$ISERR(sc)
    }
    // What SCO holds now for those hours.
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.WeatherReading WHERE locationId = :loc AND source = :source AND readingTime BETWEEN :first AND :last)
    set out.loaded = $select(SQLCODE = 0: +n, 1: 0)
    if $$$ISERR(sc) {
        set out.loadError = "SCO's Data Integration pipeline stopped at hour "_last_": "_$system.Status.GetErrorText(sc)
    } elseif out.loaded < out.hours {
        set out.loadError = "SCO's Data Integration pipeline loaded "_out.loaded_" of "_out.hours_" hours; the production's event log says why"
    }
    quit $$$OK
}

}

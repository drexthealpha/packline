/// SCO Data Integration pipeline "Weather", business service: the pipeline's entry point.
/// For one warehouse (a ForecastRequest) it has the business operation fetch the forecast
/// over HTTP (Packline.Integration.BO.WeatherOperation), turns each hour of the answer into a
/// request message and sends it to the pipeline's business process, which maps it onto SCO's
/// custom object WeatherReading through the DTL and saves it. It then counts the hours SCO
/// holds and answers with a ForecastLoaded. No adapter: Packline.WeatherIntegration.Load calls
/// it (Ens.Director.CreateBusinessService) from the hourly service, POST /humidity/check, the
/// Settings switch and setup, so every fetch is a message in the production's trace. It also
/// passes on Sam's Live / Recorded choice (a ForecastChoice) to the operation.
Class Packline.Integration.BS.WeatherService Extends Ens.BusinessService
{

/// The pipeline's business operation and business process.
Parameter OPERATION = "Packline.Integration.BO.WeatherOperation";

Parameter PROCESS = "Packline.Integration.BP.WeatherProcess";

Method OnProcessInput(pInput As Ens.Request, Output pOutput As Ens.Response) As %Status
{
    // Sam's Live / Recorded switch: to the operation, which owns the setting.
    if pInput.%IsA("Packline.Integration.Message.ForecastChoice") quit ..SendRequestSync(..#OPERATION, pInput, .pOutput, 30)
    set pOutput = ##class(Packline.Integration.Message.ForecastLoaded).%New()
    set loc = pInput.locationId
    // 1. Fetch (the business operation's HTTP adapter). A failure is said in the answer and
    //    logged by the operation; nothing stored is touched.
    set sc = ..SendRequestSync(..#OPERATION, pInput, .payload, 90)
    if $$$ISERR(sc) || '$isobject($get(payload)) {
        set pOutput.fetchError = $select($$$ISERR(sc): $system.Status.GetErrorText(sc), 1: "the weather server sent nothing")
        quit $$$OK
    }
    set pOutput.source = payload.source
    // 2. The hours in the answer, as the request message's fields (packline.weather.readings).
    do payload.payload.Rewind()
    set parsed = ##class(%DynamicObject).%FromJSON(##class(Packline.WeatherIntegration).Hours(payload.payload.Read(payload.payload.Size + 1), pInput.shiftDays))
    set pOutput.issued = parsed.issued
    set rows = parsed.rows, pOutput.hours = rows.%Size()
    if 'pOutput.hours set pOutput.fetchError = "the weather source answered with no hourly readings" quit $$$OK
    // 3. A new day shift or source: the warehouse's old hours go first.
    if pInput.replace {
        &sql(DELETE FROM SC_Data.WeatherReading WHERE locationId = :loc)
    }
    // 4. One message per hour to the business process (DTL onto WeatherReading, upsert by uid).
    set it = rows.%GetIterator(), first = "", last = ""
    while it.%GetNext(, .r) {
        set t = $translate(r.time, "T", " ")_":00"
        set:first="" first = t
        set last = t
        set m = ##class(Packline.Integration.Message.WeatherRequest).%New()
        set m.uid = loc_"-"_$translate(r.time, "-:")
        set m.locationId = loc, m.readingTime = t, m.relativeHumidity = r.rh, m.temperatureC = r.tempC
        set m.dewPointC = r.dewC, m.rainPct = r.rainPct, m.source = payload.source
        set sc = ..SendRequestSync(..#PROCESS, m, .ignored, 30)
        quit:$$$ISERR(sc)
    }
    // 5. What SCO holds now for those hours.
    set src = payload.source
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.WeatherReading WHERE locationId = :loc AND source = :src AND readingTime BETWEEN :first AND :last)
    set pOutput.loaded = $select(SQLCODE = 0: +n, 1: 0)
    if $$$ISERR(sc) {
        set pOutput.loadError = "SCO's Data Integration pipeline stopped at hour "_last_": "_$system.Status.GetErrorText(sc)
    } elseif pOutput.loaded < pOutput.hours {
        set pOutput.loadError = "SCO's Data Integration pipeline loaded "_pOutput.loaded_" of "_pOutput.hours_" hours; the production's event log says why"
    }
    quit $$$OK
}

}

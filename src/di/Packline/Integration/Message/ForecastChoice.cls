/// SCO Data Integration pipeline "Weather", Sam's Settings switch: the forecast the business
/// operation fetches from now on, recorded as its production setting Forecast.
Class Packline.Integration.Message.ForecastChoice Extends Ens.Request
{

/// Live (api.weather.gov) or Recorded (the 10 Dec forecast, replayed by weather-mock).
Property forecast As %String(VALUELIST = ",Live,Recorded");

}

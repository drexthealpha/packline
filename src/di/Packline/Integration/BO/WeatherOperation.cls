/// SCO Data Integration pipeline "Weather", business operation: fetches one warehouse's hourly
/// forecast over HTTP with the standard HTTP outbound adapter. It asks the weather server for
/// the point at the warehouse's coordinates (/points/{lat},{lon}), then reads the hourly
/// forecast that point names. Which server is a setting of this item in the production
/// (Settings panel: Live or Recorded):
///   Forecast = Recorded (default)  RecordedURL, the weather-mock container: the National
///                                  Weather Service forecast recorded 10 Dec, on the same paths
///   Forecast = Live                LiveURL, https://api.weather.gov
/// Sam's Settings switch sends a ForecastChoice (Packline.WeatherIntegration.UseForecast): the
/// operation points its adapter at the other server at once and records the setting in the
/// production's definition. An edit on the production's configuration page works too (the
/// update restarts this item with the new server). The adapter's own settings
/// (timeouts, proxy) stay available on the production's configuration page.
Class Packline.Integration.BO.WeatherOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Parameter INVOCATION = "Queue";

Property Adapter As EnsLib.HTTP.OutboundAdapter;

/// Live (api.weather.gov) or Recorded (the 10 Dec forecast, replayed by weather-mock).
Property Forecast As %String(VALUELIST = ",Live,Recorded") [ InitialExpression = "Recorded" ];

/// The live forecast's server.
Property LiveURL As %String(MAXLEN = 200) [ InitialExpression = "https://api.weather.gov" ];

/// The recorded forecast's server (a path after the port is kept: /later/1 moves it an hour).
Property RecordedURL As %String(MAXLEN = 200) [ InitialExpression = "http://weather-mock:8080" ];

/// The TLS client configuration for an https server (setup makes it in %SYS).
Property TLSConfig As %String [ InitialExpression = "Packline" ];

Parameter SETTINGS = "Forecast:Basic,LiveURL:Basic,RecordedURL:Basic,TLSConfig:Connection:sslConfigSelector";

/// The weather service asks every client to name itself.
Parameter USERAGENT = "packline-weather-client";

/// The path the chosen server's URL starts with ("" or e.g. /later/1).
Property Prefix As %String(MAXLEN = 200) [ Private ];

/// Points the adapter at the server the Forecast setting chooses.
Method OnInit() As %Status
{
    quit ..Point($select(..Forecast = "Live": ..LiveURL, 1: ..RecordedURL))
}

/// Sets the adapter's server, port and TLS from a URL; keeps its path as the prefix.
Method Point(url As %String) As %Status [ Private ]
{
    do ##class(%Net.URLParser).Decompose(url, .p)
    quit:$get(p("host"))="" $$$ERROR($$$GeneralError, "the forecast server's address is not a URL: "_url)
    set https = ($zconvert($get(p("scheme")), "L") = "https")
    set ..Adapter.HTTPServer = p("host")
    set ..Adapter.HTTPPort = $select($get(p("port"))'="": p("port"), https: 443, 1: 80)
    set ..Adapter.SSLConfig = $select(https: ..TLSConfig, 1: "")
    set ..Prefix = $zstrip($get(p("path")), ">", "/")
    quit $$$OK
}

/// The point, then its hourly forecast: the payload as the server sent it.
Method Fetch(pRequest As Packline.Integration.Message.ForecastRequest, Output pResponse As Packline.Integration.Message.ForecastPayload) As %Status
{
    set pResponse = ##class(Packline.Integration.Message.ForecastPayload).%New()
    set pResponse.source = $select(..Forecast = "Live": "nws", 1: "mock")
    set where = $fnumber(pRequest.latitude, "", 4)_","_$fnumber(pRequest.longitude, "", 4)
    $$$QuitOnError(..Get(..Prefix_"/points/"_where, .point))
    set hourly = ##class(%DynamicObject).%FromJSON(point).%Get("properties").%Get("forecastHourly")
    quit:hourly="" $$$ERROR($$$GeneralError, "the weather server named no hourly forecast for "_where)
    // The hourly forecast's path, read from the same server (the recorded one answers on the
    // same paths as the live one).
    do ##class(%Net.URLParser).Decompose(hourly, .h)
    set path = ..Prefix_$get(h("path"))
    set pResponse.url = $select(..Forecast = "Live": ..LiveURL, 1: ..RecordedURL)_$get(h("path"))
    $$$QuitOnError(..Get(path, .body))
    quit:'$isobject(body) pResponse.payload.Write(body)
    quit pResponse.payload.CopyFrom(body)
}

/// One GET through the adapter, with the headers the weather service asks for. body returns
/// the response body as a stream; any status but 200 is an error that names it.
Method Get(path As %String, Output body) As %Status [ Private ]
{
    set req = ##class(%Net.HttpRequest).%New()
    set req.UserAgent = ..#USERAGENT
    do req.SetHeader("Accept", "application/geo+json")
    set sc = ..Adapter.SendFormDataArray(.resp, "GET", req, , , path)
    quit:$$$ISERR(sc) sc
    quit:'$isobject($get(resp)) $$$ERROR($$$GeneralError, "no answer from "_..Adapter.HTTPServer)
    quit:resp.StatusCode'=200 $$$ERROR($$$GeneralError, "HTTP "_resp.StatusCode_" from "_..Adapter.HTTPServer_path)
    set body = resp.Data
    quit $$$OK
}

/// Sam's switch: the other server from now on, and the setting recorded in the production's
/// definition (it runs as the production, which may change its own definition).
Method Choose(pRequest As Packline.Integration.Message.ForecastChoice, Output pResponse As Ens.StringResponse) As %Status
{
    set to = $select(pRequest.forecast = "Live": "Live", 1: "Recorded")
    set pResponse = ##class(Ens.StringResponse).%New(to)
    $$$QuitOnError(##class(Packline.WeatherIntegration).SaveSettings(.changed, "Forecast", to))
    quit:to=..Forecast $$$OK
    set ..Forecast = to
    $$$LOGINFO("Forecast switched to "_to)
    quit ..Point($select(to = "Live": ..LiveURL, 1: ..RecordedURL))
}

XData MessageMap
{
<MapItems>
  <MapItem MessageType="Packline.Integration.Message.ForecastChoice">
    <Method>Choose</Method>
  </MapItem>
  <MapItem MessageType="Packline.Integration.Message.ForecastRequest">
    <Method>Fetch</Method>
  </MapItem>
</MapItems>
}

}

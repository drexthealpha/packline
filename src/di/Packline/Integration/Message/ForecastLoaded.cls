/// SCO Data Integration pipeline "Weather", the business service's answer to its caller
/// (Packline.WeatherIntegration.Load): how many hours were fetched and loaded into
/// SC_Data.WeatherReading, or, in plain words, what went wrong and at which step.
Class Packline.Integration.Message.ForecastLoaded Extends Ens.Response
{

/// Hours the forecast held.
Property hours As %Integer [ InitialExpression = 0 ];

/// Hours found in SC_Data.WeatherReading afterwards.
Property loaded As %Integer [ InitialExpression = 0 ];

/// When the weather service issued the forecast (its generatedAt).
Property issued As %String;

/// "nws" (live) or "mock" (recorded).
Property source As %String;

/// Set when the fetch failed (the weather server did not answer, or answered with no hours).
Property fetchError As %String(MAXLEN = 2000);

/// Set when the forecast was fetched but not every hour reached SC_Data.WeatherReading.
Property loadError As %String(MAXLEN = 2000);

}

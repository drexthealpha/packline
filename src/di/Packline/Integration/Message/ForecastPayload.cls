/// SCO Data Integration pipeline "Weather", fetch response: the hourly forecast as the
/// weather server sent it (GeoJSON), and where it came from.
Class Packline.Integration.Message.ForecastPayload Extends Ens.Response
{

/// The hourly forecast, as received.
Property payload As %Stream.GlobalCharacter;

/// "nws" for the live forecast (api.weather.gov), "mock" for the recorded one.
Property source As %String;

/// The address the hourly forecast was read from.
Property url As %String(MAXLEN = 500);

}

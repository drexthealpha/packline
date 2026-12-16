/// SCO Data Integration pipeline "Weather", request message: one hour of the forecast (the
/// business service makes one per hour of the business operation's answer), one property per
/// source field.
Class Packline.Integration.Message.WeatherRequest Extends Ens.Request
{

Property uid As %String;

Property locationId As %String;

Property readingTime As %String;

Property relativeHumidity As %String;

Property temperatureC As %String;

Property dewPointC As %String;

Property rainPct As %String;

Property source As %String;

}

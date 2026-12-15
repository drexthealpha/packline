/// SCO Data Integration pipeline "Weather", request message: one row of the forecast CSV
/// (Packline.WeatherIntegration writes it), one property per source column.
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

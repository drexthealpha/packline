/// SCO Data Integration pipeline "Readings", request message: one humidity reading taken inside
/// the warehouse (a sensor, or a handheld meter), one property per source column.
Class Packline.Integration.Message.ReadingRequest Extends Ens.Request
{

Property uid As %String;

Property zoneId As %String;

Property zoneName As %String;

Property locationId As %String;

Property readingTime As %String;

Property relativeHumidity As %String;

Property temperatureC As %String;

Property source As %String;

}

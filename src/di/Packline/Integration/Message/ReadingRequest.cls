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

Storage Default
{
<Data name="ReadingRequestDefaultData">
<Subscript>"ReadingRequest"</Subscript>
<Value name="1">
<Value>uid</Value>
</Value>
<Value name="2">
<Value>zoneId</Value>
</Value>
<Value name="3">
<Value>zoneName</Value>
</Value>
<Value name="4">
<Value>locationId</Value>
</Value>
<Value name="5">
<Value>readingTime</Value>
</Value>
<Value name="6">
<Value>relativeHumidity</Value>
</Value>
<Value name="7">
<Value>temperatureC</Value>
</Value>
<Value name="8">
<Value>source</Value>
</Value>
</Data>
<DefaultData>ReadingRequestDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}

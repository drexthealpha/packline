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

Storage Default
{
<Data name="WeatherRequestDefaultData">
<Subscript>"WeatherRequest"</Subscript>
<Value name="1">
<Value>uid</Value>
</Value>
<Value name="2">
<Value>locationId</Value>
</Value>
<Value name="3">
<Value>readingTime</Value>
</Value>
<Value name="4">
<Value>relativeHumidity</Value>
</Value>
<Value name="5">
<Value>temperatureC</Value>
</Value>
<Value name="6">
<Value>dewPointC</Value>
</Value>
<Value name="7">
<Value>rainPct</Value>
</Value>
<Value name="8">
<Value>source</Value>
</Value>
</Data>
<DefaultData>WeatherRequestDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}

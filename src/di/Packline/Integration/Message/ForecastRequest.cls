/// SCO Data Integration pipeline "Weather", fetch request: the forecast for one warehouse,
/// at its coordinates in SCO's location data. Sent by the pipeline's business service
/// (Packline.Integration.BS.WeatherService) to its business operation
/// (Packline.Integration.BO.WeatherOperation), which fetches it over HTTP.
Class Packline.Integration.Message.ForecastRequest Extends Ens.Request
{

/// The SCO location id of the warehouse (SC_Data.Location), e.g. LOC-WARE-001.
Property locationId As %String(MAXLEN = 64);

Property latitude As %Numeric(SCALE = 4);

Property longitude As %Numeric(SCALE = 4);

/// Whole days that move a live forecast onto the contest's week (0: none).
Property shiftDays As %Integer [ InitialExpression = 0 ];

/// 1: the warehouse's stored hours are dropped once the new forecast is in hand (the live
/// forecast's day shift changed at midnight, or the source was switched).
Property replace As %Boolean [ InitialExpression = 0 ];

Storage Default
{
<Data name="ForecastRequestDefaultData">
<Subscript>"ForecastRequest"</Subscript>
<Value name="1">
<Value>locationId</Value>
</Value>
<Value name="2">
<Value>latitude</Value>
</Value>
<Value name="3">
<Value>longitude</Value>
</Value>
<Value name="4">
<Value>shiftDays</Value>
</Value>
<Value name="5">
<Value>replace</Value>
</Value>
</Data>
<DefaultData>ForecastRequestDefaultData</DefaultData>
<Type>%Storage.Persistent</Type>
}

}

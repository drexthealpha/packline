/// SCO Data Integration pipeline "Weather", field mapping: each source column onto SCO's
/// custom object WeatherReading (create='existing': the business process hands it the record
/// to fill, an existing one by uid or a new one, so a new fetch updates its hours in place).
Class Packline.Integration.DTL.WeatherTransformation Extends Ens.DataTransformDTL
{

Parameter IGNOREMISSINGSOURCE = 1;

Parameter REPORTERRORS = 1;

XData DTL [ XMLNamespace = "http://www.intersystems.com/dtl" ]
{
<transform sourceClass='Packline.Integration.Message.WeatherRequest' targetClass='SC.Data.WeatherReading' create='existing' language='objectscript' >
<assign value='source.uid' property='target.uid' action='set' />
<assign value='source.locationId' property='target.locationId' action='set' />
<assign value='source.readingTime' property='target.readingTime' action='set' />
<assign value='source.relativeHumidity' property='target.relativeHumidity' action='set' />
<assign value='source.temperatureC' property='target.temperatureC' action='set' />
<assign value='source.dewPointC' property='target.dewPointC' action='set' />
<assign value='source.rainPct' property='target.rainPct' action='set' />
<assign value='source.source' property='target.source' action='set' />
</transform>
}

}

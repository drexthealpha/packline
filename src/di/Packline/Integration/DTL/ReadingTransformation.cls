/// SCO Data Integration pipeline "Readings", field mapping: each source column onto SCO's
/// custom object ZoneReading (create='existing': the business process hands it the record to
/// fill, the one already there for that zone and hour or a new one, so a second reading for an
/// hour replaces the first).
Class Packline.Integration.DTL.ReadingTransformation Extends Ens.DataTransformDTL
{

Parameter IGNOREMISSINGSOURCE = 1;

Parameter REPORTERRORS = 1;

XData DTL [ XMLNamespace = "http://www.intersystems.com/dtl" ]
{
<transform sourceClass='Packline.Integration.Message.ReadingRequest' targetClass='SC.Data.ZoneReading' create='existing' language='objectscript' >
<assign value='source.uid' property='target.uid' action='set' />
<assign value='source.zoneId' property='target.zoneId' action='set' />
<assign value='source.zoneName' property='target.zoneName' action='set' />
<assign value='source.locationId' property='target.locationId' action='set' />
<assign value='source.readingTime' property='target.readingTime' action='set' />
<assign value='source.relativeHumidity' property='target.relativeHumidity' action='set' />
<assign value='source.temperatureC' property='target.temperatureC' action='set' />
<assign value='source.source' property='target.source' action='set' />
</transform>
}

}

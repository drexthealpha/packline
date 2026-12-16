/// Task 3 cube for the IRIS BI dashboard: one fact per forecast hour SCO holds (its custom
/// object WeatherReading, loaded by SCO's Data Integration pipeline Weather). Humidity inside is the inside
/// air's, once the outdoor air has mixed in, at the warehouse's own temperature, as the damp-air
/// rules count it (Packline.Humidity InsideRH); the measured peak is the highest real reading in a
/// storage zone (MeasuredRH), and a damp hour counts by the readings where a zone has one (Damp).
/// High and the damp hours follow the threshold in
/// use (Packline.Humidity Threshold, 65 by default). Loaded by Packline.Setup after
/// the custom object exists (a cube cannot compile before its source class).
Class Packline.Cube.Humidity Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.WeatherReading ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineHumidity" displayName="Warehouse humidity" sourceClass="SC.Data.WeatherReading"
      countMeasureName="%COUNT" defaultListing="Readings">
  <dimension name="location" type="data">
    <hierarchy name="H1"><level name="id" sourceProperty="locationId"/></hierarchy>
  </dimension>
  <dimension name="humidityBand" type="data">
    <hierarchy name="H1">
      <level name="band" sourceExpression="##class(Packline.Humidity).Band(%source.locationId,%source.readingTime)"/>
    </hierarchy>
  </dimension>
  <dimension name="outdoorBand" type="data">
    <hierarchy name="H1">
      <level name="band" sourceProperty="relativeHumidity" rangeExpression="(,85):Normal;[85,):High;"/>
    </hierarchy>
  </dimension>
  <dimension name="readingTime" sourceProperty="readingTime" type="time">
    <hierarchy name="H1">
      <level name="Day" timeFunction="DayMonthYear"/>
      <level name="Hour" timeFunction="HourNumber"/>
    </hierarchy>
  </dimension>
  <measure name="maxRH" displayName="Peak outdoor humidity %" sourceProperty="relativeHumidity" aggregate="MAX" type="integer"/>
  <measure name="measuredRH" displayName="Measured peak %" sourceExpression="##class(Packline.Humidity).MeasuredRH(%source.locationId,%source.readingTime)" aggregate="MAX" type="integer"/>
  <measure name="maxInRH" displayName="Peak humidity inside %" sourceExpression="##class(Packline.Humidity).InsideRH(%source.locationId,%source.readingTime)" aggregate="MAX" type="integer"/>
  <measure name="dampHours" displayName="Damp hours" sourceExpression="##class(Packline.Humidity).Damp(%source.locationId,%source.readingTime)" aggregate="SUM" type="integer"/>
  <listing name="Readings" fieldList="locationId,readingTime,relativeHumidity,dewPointC,temperatureC,rainPct,source"/>
</cube>
}

}

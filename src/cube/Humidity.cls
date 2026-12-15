/// Task 3 cube for the IRIS BI dashboard: one fact per forecast hour SCO holds (its custom
/// object WeatherReading, loaded by SCO's Data Integration pipeline Weather). Humidity inside is the humidity the
/// outdoor air would have inside the warehouse at its own temperature (Packline.Humidity
/// InsideRH). The band edge (60) matches the default threshold. Loaded by Packline.Setup after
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
      <level name="band" sourceExpression="##class(Packline.Humidity).InsideRH(%source.dewPointC,%source.temperatureC)" rangeExpression="(,60):Normal;[60,):High;"/>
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
  <measure name="maxInRH" displayName="Peak humidity inside %" sourceExpression="##class(Packline.Humidity).InsideRH(%source.dewPointC,%source.temperatureC)" aggregate="MAX" type="integer"/>
  <measure name="dampHours" displayName="Damp hours" sourceExpression="$select(##class(Packline.Humidity).InsideRH(%source.dewPointC,%source.temperatureC)&gt;=60:1,1:0)" aggregate="SUM" type="integer"/>
  <listing name="Readings" fieldList="locationId,readingTime,relativeHumidity,dewPointC,temperatureC,rainPct,source"/>
</cube>
}

}

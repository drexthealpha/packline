/// Task 3 cube: one fact per hourly reading. inRH is the humidity the outdoor air would
/// have inside the warehouse at its own temperature (see Packline.Humidity). The
/// WarehouseHumidityHigh KPI counts hours in the High band; Packline.Humidity raises one
/// issue per damp spell under that KPI's name. The band edge (60) matches the default threshold.
Class Packline.Cube.Humidity Extends %DeepSee.CubeDefinition [ DependsOn = Packline.HumidityReading ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineHumidity" displayName="Warehouse humidity" sourceClass="Packline.HumidityReading"
      countMeasureName="%COUNT" defaultListing="Readings">
  <dimension name="location" type="data">
    <hierarchy name="H1"><level name="id" sourceProperty="locationId"/></hierarchy>
  </dimension>
  <dimension name="humidityBand" type="data">
    <hierarchy name="H1">
      <level name="band" sourceProperty="inRH" rangeExpression="(,60):Normal;[60,):High;"/>
    </hierarchy>
  </dimension>
  <dimension name="outdoorBand" type="data">
    <hierarchy name="H1">
      <level name="band" sourceProperty="rh" rangeExpression="(,85):Normal;[85,):High;"/>
    </hierarchy>
  </dimension>
  <dimension name="readingTime" sourceProperty="readingTime" type="time">
    <hierarchy name="H1">
      <level name="Day" timeFunction="DayMonthYear"/>
      <level name="Hour" timeFunction="HourNumber"/>
    </hierarchy>
  </dimension>
  <measure name="maxRH" displayName="Peak outdoor humidity %" sourceProperty="rh" aggregate="MAX" type="integer"/>
  <measure name="maxInRH" displayName="Peak humidity inside %" sourceProperty="inRH" aggregate="MAX" type="integer"/>
  <measure name="dampHours" displayName="Damp hours" sourceExpression="$select(%source.inRH&gt;=60:1,1:0)" aggregate="SUM" type="integer"/>
  <listing name="Readings" fieldList="locationId,readingTime,rh,dewC,inRH,tempC,rainPct,source"/>
</cube>
}

}

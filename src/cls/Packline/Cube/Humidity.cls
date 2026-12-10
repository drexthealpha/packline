/// Task 3 cube: one fact per hourly humidity reading. The WarehouseHumidityHigh KPI
/// counts readings in the High band; Packline.Humidity raises one issue per damp spell
/// under that KPI's name. The band edge (85) matches the default threshold.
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
      <level name="band" sourceProperty="rh" rangeExpression="(,85):Normal;[85,):High;"/>
    </hierarchy>
  </dimension>
  <dimension name="readingTime" sourceProperty="readingTime" type="time">
    <hierarchy name="H1">
      <level name="Day" timeFunction="DayMonthYear"/>
      <level name="Hour" timeFunction="HourNumber"/>
    </hierarchy>
  </dimension>
  <measure name="maxRH" sourceProperty="rh" aggregate="MAX" type="integer"/>
  <listing name="Readings" fieldList="locationId,readingTime,rh,tempC,rainPct,source"/>
</cube>
}

}

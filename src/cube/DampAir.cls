/// Task 3 cube for SCO's issue KPI WarehouseHumidityHigh: one fact per record of SCO's custom
/// object InsideHumidity, an hour of humidity inside the warehouse (a storage zone's sensor
/// reading, or the warehouse's estimate from the forecast, zone ALL). The spell level marks
/// the first hour of each damp spell, Open or Passed (packline.zones.damp_keys, stored by
/// Packline.Humidity.Feed just before each build); the KPI's condition picks the Open ones, so
/// SCO's KPI engine raises one issue per spell on that hour's record, and closes it when the
/// spell is over. Its damp hours (one record per hour counts, Packline.Humidity.DampHour) are
/// the dashboard's damp hours by day, hours with only a reading included. Loaded by Packline.Setup after the custom object exists (a cube cannot
/// compile before its source class), so it lives outside src/cls.
Class Packline.Cube.DampAir Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.InsideHumidity ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineDampAir" displayName="Damp air inside, by zone and hour" sourceClass="SC.Data.InsideHumidity"
      countMeasureName="%COUNT" defaultListing="Hours">
  <dimension name="location" type="data">
    <hierarchy name="H1"><level name="id" sourceProperty="locationId"/></hierarchy>
  </dimension>
  <dimension name="zone" type="data">
    <hierarchy name="H1"><level name="name" sourceProperty="zoneName"/></hierarchy>
  </dimension>
  <dimension name="source" type="data">
    <hierarchy name="H1"><level name="kind" sourceProperty="source"/></hierarchy>
  </dimension>
  <dimension name="spell" type="data">
    <hierarchy name="H1">
      <level name="state" sourceExpression="##class(Packline.Humidity).SpellState(%source.locationId,%source.uid)"/>
    </hierarchy>
  </dimension>
  <dimension name="readingTime" sourceProperty="readingTime" type="time">
    <hierarchy name="H1"><level name="Day" timeFunction="DayMonthYear"/></hierarchy>
  </dimension>
  <measure name="maxRH" displayName="Peak humidity inside %" sourceProperty="relativeHumidity" aggregate="MAX" type="integer"/>
  <measure name="dampHours" displayName="Damp hours" sourceExpression="##class(Packline.Humidity).DampHour(%source.locationId,%source.uid)" aggregate="SUM" type="integer"/>
  <listing name="Hours" fieldList="uid,zoneId,zoneName,locationId,readingTime,relativeHumidity,source"/>
</cube>
}

}

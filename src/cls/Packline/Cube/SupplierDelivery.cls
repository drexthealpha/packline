/// Task 1 cube: one fact per supply shipment, sliced by supplier and by delivery
/// status against the purchase order's requested date. The KPI definitions in
/// kpi/*.json read it. It has a listing on purpose: an issue KPI on a cube without
/// one stops SCO's scheduled master task with an error every minute.
Class Packline.Cube.SupplierDelivery Extends %DeepSee.CubeDefinition [ DependsOn = Packline.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineSupplierDelivery" displayName="Supplier deliveries" sourceClass="SC.Data.SupplyShipment"
      countMeasureName="%COUNT" defaultListing="Shipments">
  <dimension name="supplier" type="data">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(Packline.Cube.Util).SupplierName(%source.supplierId)"/>
    </hierarchy>
  </dimension>
  <dimension name="deliveryVsPO" type="data">
    <hierarchy name="H1">
      <level name="status" sourceExpression="##class(Packline.Cube.Util).DeliveryStatus(%source.uid,%source.deliveredDateTime)"/>
    </hierarchy>
  </dimension>
  <dimension name="delivered" type="data">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="$select(%source.deliveredDateTime=&quot;&quot;:&quot;No&quot;,1:&quot;Yes&quot;)"/>
    </hierarchy>
  </dimension>
  <dimension name="deliveredDate" sourceProperty="deliveredDateTime" type="time">
    <hierarchy name="H1">
      <level name="Year" timeFunction="Year"/>
      <level name="Month" timeFunction="MonthYear"/>
      <level name="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="daysLate" sourceExpression="##class(Packline.Cube.Util).DaysLate(%source.uid,%source.deliveredDateTime)"
           aggregate="AVG" type="number"/>
  <listing name="Shipments" fieldList="uid,supplierId,actualShipDate,requestedTimeOfArrival,committedTimeOfArrival,deliveredDateTime,status"/>
</cube>
}

}

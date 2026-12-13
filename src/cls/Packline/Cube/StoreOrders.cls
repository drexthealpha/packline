/// Task 4 cube: one fact per store (sales) order, Late when it is open or part-shipped, its
/// committed ship date has passed on the snapshot date and it still has units to ship. SCO's Business KPI
/// LateStoreOrders (kpi/LateStoreOrders.json) counts the Late ones.
Class Packline.Cube.StoreOrders Extends %DeepSee.CubeDefinition [ DependsOn = Packline.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineStoreOrders" displayName="Store orders" sourceClass="SC.Data.SalesOrder"
      countMeasureName="%COUNT" defaultListing="Orders">
  <dimension name="shipping" type="data">
    <hierarchy name="H1">
      <level name="status" sourceExpression="##class(Packline.Cube.Util).OrderLate(%source.orderStatus,%source.committedShipDate,%source.uid)"/>
    </hierarchy>
  </dimension>
  <dimension name="store" type="data">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(Packline.Cube.Util).CustomerName(%source.customerId)"/>
    </hierarchy>
  </dimension>
  <measure name="value" displayName="Order value" sourceExpression="+%source.orderValue" aggregate="SUM" type="number"/>
  <listing name="Orders" fieldList="uid,customerId,orderStatus,committedShipDate,orderValue"/>
</cube>
}

}

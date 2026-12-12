/// Task 4 cube: one fact per store order line, its value by gift basket. SCO's Business KPI
/// RevenueByBasket (kpi/RevenueByBasket.json) sums it, by basket.
Class Packline.Cube.Revenue Extends %DeepSee.CubeDefinition [ DependsOn = Packline.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineRevenue" displayName="Revenue by basket" sourceClass="SC.Data.SalesOrderLine"
      countMeasureName="%COUNT" defaultListing="Lines">
  <dimension name="basket" type="data">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(Packline.Cube.Util).ProductName(%source.productId)"/>
    </hierarchy>
  </dimension>
  <dimension name="booked" type="data">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(Packline.Cube.Util).Booked(%source.salesOrderId)"/>
    </hierarchy>
  </dimension>
  <measure name="revenue" displayName="Revenue" sourceExpression="+%source.value" aggregate="SUM" type="number"/>
  <measure name="units" displayName="Units" sourceExpression="+%source.quantity" aggregate="SUM" type="number"/>
  <listing name="Lines" fieldList="uid,salesOrderId,productId,quantity"/>
</cube>
}

}

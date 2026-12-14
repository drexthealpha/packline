/// Task 4 cube: one fact per stock row (lot) on hand, banded by days to expiry on the
/// snapshot date. SCO's Business KPI StockExpiringRate (kpi/StockExpiringRate.json) reads it:
/// units too close to expiry for stores (the ship rule: 21 days or less left by default), as
/// a share of units on hand. StockPackFirst reads it too: units that can still ship but are
/// within 30 days of expiry. Both raise one SCO issue per lot (issueKpi; Packline.LotIssues).
/// Packline.Lots.ApplyRule rebuilds it when the rule changes.
Class Packline.Cube.Stock Extends %DeepSee.CubeDefinition [ DependsOn = Packline.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineStock" displayName="Stock by expiry" sourceClass="SC.Data.ProductInventory"
      countMeasureName="%COUNT" defaultListing="Lots">
  <dimension name="expiry" type="data">
    <hierarchy name="H1">
      <level name="band" sourceExpression="##class(Packline.Cube.Util).ExpiryBand(%source.expirationDate,%source.quantity)"/>
    </hierarchy>
  </dimension>
  <dimension name="onHand" type="data">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="$select(+%source.quantity&gt;0:&quot;Yes&quot;,1:&quot;No&quot;)"/>
    </hierarchy>
  </dimension>
  <dimension name="item" type="data">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(Packline.Cube.Util).ProductName(%source.productId)"/>
    </hierarchy>
  </dimension>
  <measure name="units" displayName="Units" sourceExpression="$select(+%source.quantity&gt;0:+%source.quantity,1:0)" aggregate="SUM" type="number"/>
  <listing name="Lots" fieldList="uid,productId,siteLocationId,quantity,expirationDate"/>
</cube>
}

}

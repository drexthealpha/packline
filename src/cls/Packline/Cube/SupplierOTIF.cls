/// Task 1 cube: one fact per purchase order line, sliced by supplier, by whether the line is
/// due (its PO's requested delivery date before the snapshot date) and by whether it came on
/// time in full (deliveries on or before that date carried its whole quantity). SCO's
/// Business KPI SupplierOTIF (kpi/SupplierOTIF.json) is the share of due lines that did, the
/// measure otifPct: a raw KPI, so SCO keeps its one decimal (81.0) where a percentage KPI
/// would round it up to a whole number (82). Every supplier standing on the pages comes from
/// these lines (packline.scorecard counts the same lines offline). It has a listing on
/// purpose, as every Packline cube does.
Class Packline.Cube.SupplierOTIF Extends %DeepSee.CubeDefinition [ DependsOn = Packline.Cube.Util ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="PacklineSupplierOTIF" displayName="Supplier OTIF by PO line" sourceClass="SC.Data.PurchaseOrderLine"
      countMeasureName="%COUNT" defaultListing="Lines">
  <dimension name="supplier" type="data">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(Packline.Cube.Util).SupplierName(##class(Packline.Cube.Util).POSupplier(%source.purchaseOrderId))"/>
    </hierarchy>
  </dimension>
  <dimension name="due" type="data">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(Packline.Cube.Util).LineDue(%source.purchaseOrderId)"/>
    </hierarchy>
  </dimension>
  <dimension name="otif" type="data">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(Packline.Cube.Util).LineOTIF(%source.uid,%source.purchaseOrderId,%source.quantity)"/>
    </hierarchy>
  </dimension>
  <measure name="otifShare" displayName="Share on time in full %" hidden="true" aggregate="AVG" type="number" scale="1"
           sourceExpression="$select(##class(Packline.Cube.Util).LineOTIF(%source.uid,%source.purchaseOrderId,%source.quantity)=&quot;Yes&quot;:100,1:0)"/>
  <calculatedMember name="otifPct" dimension="Measures" displayName="On time in full %" valueExpression="ROUND([Measures].[otifShare],1)"/>
  <listing name="Lines" fieldList="uid,purchaseOrderId,productId,quantity"/>
</cube>
}

}

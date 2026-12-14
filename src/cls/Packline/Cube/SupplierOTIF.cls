/// Task 1 cube: one fact per purchase order line, sliced by supplier, by whether the line is
/// due (its PO's requested delivery date before the snapshot date) and by whether it came on
/// time in full (deliveries on or before that date carried its whole quantity). SCO's
/// Business KPI SupplierOTIF (kpi/SupplierOTIF.json) is the share of due lines that did,
/// the figure every supplier standing on the pages comes from (packline.scorecard counts the
/// same lines offline). It has a listing on purpose, as every Packline cube does.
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
  <listing name="Lines" fieldList="uid,purchaseOrderId,productId,quantity"/>
</cube>
}

}

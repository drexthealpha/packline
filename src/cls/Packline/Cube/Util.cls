/// Helpers the SupplierDelivery cube calls per supply shipment.
Class Packline.Cube.Util
{

/// OnTime / Late against the purchase order's requested delivery date (through the
/// shipment lines), InTransit when not delivered yet.
ClassMethod DeliveryStatus(shipmentUid As %String, delivered As %TimeStamp) As %String
{
    if delivered = "" quit "InTransit"
    set req = ..RequestedDate(shipmentUid)
    if req = "" quit "Unknown"
    quit $select($piece(delivered, " ")]req:"Late", 1:"OnTime")
}

ClassMethod DaysLate(shipmentUid As %String, delivered As %TimeStamp) As %Integer
{
    set req = ..RequestedDate(shipmentUid)
    if (delivered = "") || (req = "") quit ""
    set d = $zdateh($piece(delivered, " "), 3) - $zdateh(req, 3)
    quit $select(d>0:d, 1:0)
}

ClassMethod RequestedDate(shipmentUid As %String) As %String
{
    set req = ""
    &sql(SELECT MIN(TO_CHAR(po.requestedDeliveryDate,'YYYY-MM-DD')) INTO :req
         FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId
         WHERE l.supplyShipmentId = :shipmentUid)
    quit $select(SQLCODE=0:req, 1:"")
}

ClassMethod SupplierName(supplierId As %String) As %String
{
    set name = ""
    &sql(SELECT name INTO :name FROM SC_Data.Supplier WHERE uid = :supplierId)
    quit $select(SQLCODE=0:name, 1:supplierId)
}

}

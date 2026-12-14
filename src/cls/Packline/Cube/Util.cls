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

/// The data's "today" (the snapshot date), as $H.
ClassMethod AsOf() As %Integer
{
    quit $zdateh($get(^Packline("AsOf"), "2026-12-11"), 3)
}

/// $H date of a %Date or %TimeStamp value, or "".
ClassMethod H(value As %String) As %String
{
    if value = "" quit ""
    if value?1.N quit +value
    quit $zdateh($piece(value, " "), 3, , , , , , , "")
}

/// Expiry band of one stock row on the snapshot date, as packline.board counts it:
/// Expired (expiry on or before today), TooLate (too few days left to ship to stores: the
/// ship rule, Packline.Lots.Window), PackFirst (can still ship, within 30 days of expiry:
/// Packline.Lots ALERTDAYS), Later, NoDate; Empty for rows with no stock.
ClassMethod ExpiryBand(expiration As %String, quantity As %Numeric) As %String
{
    if +quantity <= 0 quit "Empty"
    set h = ..H(expiration)
    if h = "" quit "NoDate"
    set days = h - ..AsOf()
    quit $select(days <= 0: "Expired", days <= ##class(Packline.Lots).Window(): "TooLate", days <= ##class(Packline.Lots).#ALERTDAYS: "PackFirst", 1: "Later")
}

/// Late when an open or part-shipped store order's committed ship date has passed and it
/// still has units to ship; Shipped when every line is shipped in full but the status was
/// never updated (nothing left to ship, so not late), as packline.board counts it.
ClassMethod OrderLate(status As %String, committed As %String, uid As %String = "") As %String
{
    if (status '= "Open") && (status '= "PartialShip") quit "Done"
    set h = ..H(committed)
    if h = "" quit "NoDate"
    if h '< ..AsOf() quit "OnTime"
    if uid = "" quit "Late"
    set left = 0
    &sql(SELECT COUNT(*) INTO :left FROM SC_Data.SalesOrderLine l
         WHERE l.salesOrderId = :uid AND l.quantity > ISNULL(
           (SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0))
    quit $select(SQLCODE '= 0: "Late", left > 0: "Late", 1: "Shipped")
}

ClassMethod ProductName(productId As %String) As %String
{
    set name = ""
    &sql(SELECT name INTO :name FROM SC_Data.Product WHERE uid = :productId)
    quit $select(SQLCODE=0:name, 1:productId)
}

ClassMethod CustomerName(customerId As %String) As %String
{
    set name = ""
    &sql(SELECT name INTO :name FROM SC_Data.Customer WHERE uid = :customerId)
    quit $select(SQLCODE=0:name, 1:customerId)
}

/// Yes when the line's store order was placed on or before the snapshot date.
ClassMethod Booked(salesOrderId As %String) As %String
{
    set placed = ""
    &sql(SELECT orderPlacedDate INTO :placed FROM SC_Data.SalesOrder WHERE uid = :salesOrderId)
    if SQLCODE quit "No"
    set h = ..H(placed)
    quit $select(h = "": "No", h <= ..AsOf(): "Yes", 1: "No")
}

}

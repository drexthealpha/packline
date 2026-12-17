"""Read the rows the board needs from SC_Data, inside IRIS (Embedded Python) or from
the host over a SQLAlchemy URL such as iris://superuser:SYS@localhost:1972/SC
(needs `pip install sqlalchemy-iris`). Dates are read with TO_CHAR so they arrive as
ISO text whatever the column type.
"""
TS = "TO_CHAR({0},'YYYY-MM-DD HH24:MI:SS')"

QUERIES = {
    "suppliers": ("SELECT uid, name, %EXACT(type) FROM SC_Data.Supplier", ["uid", "Name", "Type"]),
    "supplyShipments": (
        "SELECT uid, supplierId, " + TS.format("deliveredDateTime") + ", "
        + TS.format("committedTimeOfArrival") + ", " + TS.format("requestedTimeOfArrival") + ", "
        + TS.format("estimatedTimeOfArrival") + ", %EXACT(status), carrierId, "
        + TS.format("actualShipDate") + ", parcelTrackingNumber, " + TS.format("updatedEta")
        + " FROM SC_Data.SupplyShipment",
        ["uid", "SupplierId", "deliveredDateTime", "committedTimeOfArrival", "requestedTimeOfArrival",
         "estimatedTimeOfArrival", "Status", "CarrierID", "actualShipDate", "parcelTrackingNumber", "updatedEta"]),
    "carriers": ("SELECT uid, name FROM SC_Data.Carrier", ["uid", "Name"]),
    "locations": ("SELECT uid, name FROM SC_Data.Location", ["uid", "Name"]),
    "supplyShipmentLines": (
        "SELECT supplyShipmentId, purchaseOrderId, purchaseOrderLineId, quantityShipped"
        " FROM SC_Data.SupplyShipmentLine",
        ["supplyShipmentId", "purchaseOrderId", "purchaseOrderLineId", "quantityShipped"]),
    "purchaseOrders": (
        "SELECT uid, supplierId, %EXACT(orderStatus), " + TS.format("requestedDeliveryDate")
        + ", " + TS.format("orderPlacedDate") + ", orderValue, " + TS.format("committedDeliveryDate")
        + ", sourceOrderId FROM SC_Data.PurchaseOrder",
        ["uid", "SupplierId", "orderStatus", "requestedDeliveryDate", "orderPlacedDate", "OrderValue",
         "committedDeliveryDate", "sourceOrderId"]),
    "purchaseOrderLines": (
        "SELECT uid, purchaseOrderId, productId, quantity, %EXACT(value) FROM SC_Data.PurchaseOrderLine",
        ["uid", "purchaseOrderId", "ProductId", "Quantity", "Value"]),
    "productInventory": (
        "SELECT uid, productId, siteLocationId, quantity, " + TS.format("expirationDate")
        + ", lotNumber, locationNumber FROM SC_Data.ProductInventory",
        ["uid", "ProductId", "siteLocationId", "Quantity", "expirationDate", "lotNumber", "locationNumber"]),
    "products": ("SELECT uid, name, %EXACT(productCategory) FROM SC_Data.Product", ["uid", "Name", "productCategory"]),
    "customers": ("SELECT uid, name FROM SC_Data.Customer", ["uid", "Name"]),
    "salesOrders": (
        "SELECT uid, customerId, %EXACT(orderStatus), " + TS.format("committedShipDate") + ", "
        + TS.format("requestedShipDate") + ", " + TS.format("orderPlacedDate")
        + ", orderValue FROM SC_Data.SalesOrder",
        ["uid", "CustomerId", "orderStatus", "committedShipDate", "requestedShipDate",
         "orderPlacedDate", "OrderValue"]),
    "salesOrderLines": (
        "SELECT uid, salesOrderId, productId, quantity, %EXACT(value) FROM SC_Data.SalesOrderLine",
        ["uid", "salesOrderId", "ProductId", "Quantity", "Value"]),
    "salesShipmentLines": (
        "SELECT salesOrderLineId, quantityShipped FROM SC_Data.SalesShipmentLine",
        ["salesOrderLineId", "quantityShipped"]),
    "BOM": ("SELECT productId, itemId, quantity, isAlternate, substituteFor FROM SC_Data.BOM",
            ["productId", "itemId", "quantity", "isAlternate", "substituteFor"]),
    "demandPlan": (
        "SELECT uid, productId, " + TS.format("startDate") + ", timeFrameDays, quantity FROM SC_Data.DemandPlan",
        ["uid", "productId", "StartDate", "timeFrameDays", "Quantity"]),
}


def _rows(cols, result):
    return [dict(zip(cols, ["" if v is None else v for v in row])) for row in result]


def load(iris):
    """iris: the `iris` module of Embedded Python."""
    return _named({name: _rows(cols, iris.sql.exec(sql)) for name, (sql, cols) in QUERIES.items()})


def _named(data):
    """Names each PO as the pages say it (common.name_pos: the supplier's number, else its day and value)."""
    from .common import name_pos
    name_pos(data["purchaseOrders"])
    return data


def load_url(url):
    """Same rows over a SQLAlchemy connection to IRIS."""
    from sqlalchemy import create_engine, text
    engine = create_engine(url)
    with engine.connect() as conn:
        return _named({name: _rows(cols, conn.execute(text(sql)).fetchall())
                       for name, (sql, cols) in QUERIES.items()})

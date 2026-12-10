"""Rename the contest CSV headers to SC_Data column names.

The contest files use their own header spellings: purchaseOrders.csv has "Status" and
"PlacedDate" where the SC_Data.PurchaseOrder table has orderStatus and orderPlacedDate.
LOAD DATA matches a header to a column by name, so the files are rewritten first.
Entries marked UNVERIFIED are names not yet seen in a live SC_Data schema;
Packline.Loader checks every header against INFORMATION_SCHEMA before loading and
reports any column the installed table does not have.

Standard library only, so it runs with plain python3 on the host or with irispython
inside the SCO container (no `import iris` needed).
"""
import csv
import os
import sys

# file -> (SC_Data table, {contest header: SC_Data column, or None to drop})
SPEC = {
    "locations.csv": ("Location", {
        "ID": "uid", "Name": "Name", "Type": "Type", "Status": "Status",
        "Street": "Street", "City": "City", "State": "stateProvince",
        "Country": "Country", "Zip": "postalCode", "Coordinates": "Coordinates",
    }),
    "carriers.csv": ("Carrier", {
        "ID": "uid", "Name": "Name", "Type": "Type", "Status": "Status",
    }),
    "suppliers.csv": ("Supplier", {
        "ID": "uid", "Name": "Name", "Type": "Type", "Status": "Status",
        "PrimaryLocation": "primaryLocationId",
    }),
    "customers.csv": ("Customer", {
        "ID": "uid", "Name": "Name", "Type": "Type", "Status": "Status",
        "PrimaryLocation": "primaryLocationId",
    }),
    "products.csv": ("Product", {
        "ID": "uid", "Name": "Name", "Type": "Type", "Brand": "productBrand",
        "Category": "productCategory", "Family": "productFamily",
        # Holds "USD" on every row; SC_Data.Product has no image column.
        "ImageUrl": None,
    }),
    "BOM.csv": ("BOM", {
        "bomid": "uid", "ProductId": "productId", "ItemId": "itemId",
        "Parent Item Id": "parentItemId",       # UNVERIFIED
        "Quantity": "quantity",                 # UNVERIFIED
        "Unit of Measure": "unitOfMeasure",     # UNVERIFIED
        "Is Alternate": "isAlternate",          # BIT: YES/NO -> 1/0
        "SubstituteFor": "substituteFor",       # UNVERIFIED
    }),
    "inventoryThresholds.csv": ("InventoryThreshold", {
        "id": "uid", "LocationId": "siteLocationId", "ProductId": "productId",
        "UpperThreshold": "quantityUpperThreshold",
        "LowerThreshold": "quantityLowerThreshold",
    }),
    "productInventory.csv": ("ProductInventory", {
        "id": "uid", "LocationId": "siteLocationId", "ProductId": "ProductId",
        "Quantity": "Quantity", "UoM": "quantityUom",
        "ExpirationDate": "expirationDate",
    }),
    "demandPlan.csv": ("DemandPlan", {
        "ID": "uid", "Product": "productId", "Location": "locationId",
        "StartDate": "StartDate", "PeriodLength": "timeFrameDays",
        "Quantity": "Quantity",
        "QuantityUOM": "quantityUom",           # UNVERIFIED
    }),
    "purchaseOrders.csv": ("PurchaseOrder", {
        "ID": "uid", "SupplierId": "SupplierId", "Status": "orderStatus",
        "PlacedDate": "orderPlacedDate", "ShipTo": "shipToLocationId",
        "OrderValue": "OrderValue", "ValueCurrency": "orderCurrency",
        "RequestShipDate": "requestedShipDate",
        "RequestedDeliveryDate": "requestedDeliveryDate",
    }),
    "purchaseOrderLines.csv": ("PurchaseOrderLine", {
        "ID": "uid", "OrderId": "purchaseOrderId", "lineNumber": "lineNumber",
        "ProductId": "ProductId", "Quantity": "Quantity", "UoM": "unitOfMeasure",
        "Status": "Status", "Value": "Value", "Currency": "valueCurrency",
    }),
    "supplyShipments.csv": ("SupplyShipment", {
        "ID": "uid", "SupplierId": "SupplierId", "Status": "Status",
        "CarrierID": "CarrierID", "OriginId": "originLocationId",
        "DestinationId": "destinationLocationId", "ShipDate": "actualShipDate",
        "ETA": "estimatedTimeOfArrival", "DeliveryDate": "deliveredDateTime",
        "RequestedDeliveryDate": "requestedTimeOfArrival",
        "CommittedDeliveryDate": "committedTimeOfArrival",
        "TransportMode": "transportMode",
        "LatestCoordinate": "latestCoordinate",  # UNVERIFIED
    }),
    "supplyShipmentLines.csv": ("SupplyShipmentLine", {
        "ID": "uid", "ShipmentId": "supplyShipmentId", "lineNumber": "lineNumber",
        "OrderLineId": "purchaseOrderLineId", "OrderId": "purchaseOrderId",
        "OrderLineNumber": "purchaseOrderLineNumber", "ProductId": "ProductId",
        "Quantity": "quantityShipped", "UoM": "unitOfMeasure",
    }),
    "salesOrders.csv": ("SalesOrder", {
        "ID": "uid", "CustomerId": "CustomerId", "Status": "orderStatus",
        # Always "Sales"; SC_Data.SalesOrder has no order-type column.
        "Type": None,
        "PlacedDate": "orderPlacedDate", "ShipTo": "shipToLocationId",
        "OrderValue": "OrderValue", "ValueCurrency": "orderCurrency",
        "RequestShipDate": "requestedShipDate",
        "RequestedDeliveryDate": "requestedDeliveryDate",
        "CommittedShipDate": "committedShipDate",
        "CommittedDeliveryDate": "committedDeliveryDate",
    }),
    "salesOrderLines.csv": ("SalesOrderLine", {
        "ID": "uid", "OrderId": "salesOrderId", "lineNumber": "lineNumber",
        "ProductId": "ProductId", "Quantity": "Quantity", "UoM": "unitOfMeasure",
        "Status": "Status", "Value": "Value", "Currency": "valueCurrency",
    }),
    "salesShipments.csv": ("SalesShipment", {
        "ID": "uid", "CustomerId": "CustomerId", "Status": "Status",
        "CarrierID": "CarrierID", "OriginId": "originLocationId",
        "DestinationId": "destinationLocationId", "ShipDate": "actualShipDate",
        "ETA": "estimatedTimeOfArrival", "DeliveryDate": "deliveredDateTime",
        "RequestedDeliveryDate": "requestedTimeOfArrival",
        "CommittedDeliveryDate": "committedTimeOfArrival",
        "TransportMode": "transportMode",
        "LatestCoordinate": "latestCoordinate",  # UNVERIFIED
    }),
    "salesShipmentLines.csv": ("SalesShipmentLine", {
        "ID": "uid", "ShipmentId": "salesShipmentId", "lineNumber": "lineNumber",
        "OrderLineId": "salesOrderLineId", "OrderId": "salesOrderId",
        "OrderLineNumber": "salesOrderLineNumber", "ProductId": "ProductId",
        "Quantity": "quantityShipped", "UoM": "unitOfMeasure",
    }),
}

# Parents before children, so foreign keys resolve during LOAD DATA.
LOAD_ORDER = [
    "locations.csv", "carriers.csv", "suppliers.csv", "customers.csv",
    "products.csv", "BOM.csv", "inventoryThresholds.csv",
    "productInventory.csv", "demandPlan.csv",
    "purchaseOrders.csv", "purchaseOrderLines.csv",
    "supplyShipments.csv", "supplyShipmentLines.csv",
    "salesOrders.csv", "salesOrderLines.csv",
    "salesShipments.csv", "salesShipmentLines.csv",
]

BOOLEAN_COLUMNS = {"isAlternate"}
_TRUE = {"1", "Y", "YES", "T", "TRUE"}
_FALSE = {"0", "N", "NO", "F", "FALSE"}


def coerce(column, value):
    if column in BOOLEAN_COLUMNS:
        word = value.strip().upper()
        if word in _TRUE:
            return "1"
        if word in _FALSE:
            return "0"
    return value


def remap_rows(filename, rows):
    """rows: iterable of lists, header first. Yields remapped lists, header first."""
    _, mapping = SPEC[filename]
    it = iter(rows)
    header = [h.strip().lstrip("﻿") for h in next(it)]
    unknown = [h for h in header if h not in mapping]
    if unknown:
        raise ValueError(f"{filename}: headers not in the mapping: {unknown}")
    keep = [(i, mapping[h]) for i, h in enumerate(header) if mapping[h]]
    yield [col for _, col in keep]
    for row in it:
        if not any(cell.strip() for cell in row):
            continue
        yield [coerce(col, row[i] if i < len(row) else "") for i, col in keep]


def remap_dir(src, dst):
    """Rewrite every contest CSV in src into dst. Returns {file: (table, rows)}."""
    os.makedirs(dst, exist_ok=True)
    done = {}
    for name in LOAD_ORDER:
        with open(os.path.join(src, name), newline="", encoding="utf-8-sig") as f:
            out_rows = list(remap_rows(name, csv.reader(f)))
        with open(os.path.join(dst, name), "w", newline="", encoding="utf-8") as f:
            csv.writer(f, lineterminator="\n").writerows(out_rows)
        done[name] = (SPEC[name][0], len(out_rows) - 1)
    return done


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: remap.py SRC_DIR DST_DIR")
    for name, (table, n) in remap_dir(sys.argv[1], sys.argv[2]).items():
        print(f"{name:26} -> SC_Data.{table:20} {n:6} rows")

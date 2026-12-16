"""Read remapped CSV files (see remap.py) into the dict monday_board() takes."""
import csv
import os

FILES = ["suppliers", "supplyShipments", "supplyShipmentLines", "purchaseOrders",
         "purchaseOrderLines", "productInventory", "products", "salesOrders",
         "salesOrderLines", "salesShipmentLines", "BOM", "customers", "carriers", "locations",
         "demandPlan"]


def load(directory):
    data = {}
    for name in FILES:
        with open(os.path.join(directory, name + ".csv"), newline="", encoding="utf-8-sig") as f:
            data[name] = list(csv.DictReader(f))
    from .common import name_pos
    name_pos(data["purchaseOrders"])      # how each PO is named on the pages (common.PO_NAMES)
    return data

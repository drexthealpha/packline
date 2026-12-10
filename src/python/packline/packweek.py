"""Can this week's baskets be packed?

Open and part-shipped store orders that must ship within `days` (including overdue
ones) are exploded through the bill of materials into parts. Each part's need is set
against its shippable stock (lots.available); a shortfall names the open purchase
order that could cover it, so Sam knows which supplier to chase.
"""
from collections import defaultdict
from datetime import timedelta

from . import lots
from .dates import to_date, to_number

OPEN = {"Open", "PartialShip"}


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def basket_demand(sales_orders, sales_lines, shipment_lines, asof, days=7):
    """Units of each finished product still to ship on orders due by asof + days."""
    asof = to_date(asof)
    horizon = asof + timedelta(days=days)
    due = {_get(o, "uid") for o in sales_orders
           if _get(o, "orderStatus") in OPEN
           and to_date(_get(o, "requestedShipDate") or _get(o, "committedShipDate")) is not None
           and to_date(_get(o, "requestedShipDate") or _get(o, "committedShipDate")) <= horizon}
    shipped = defaultdict(float)
    for s in shipment_lines:
        shipped[_get(s, "salesOrderLineId")] += to_number(_get(s, "quantityShipped"))
    need = defaultdict(float)
    for line in sales_lines:
        if _get(line, "salesOrderId") not in due:
            continue
        left = to_number(_get(line, "Quantity")) - shipped[_get(line, "uid")]
        if left > 0:
            need[_get(line, "ProductId")] += left
    return dict(need)


def explode(demand, bom):
    """Finished products -> parts, primary components only (alternates are substitutes)."""
    parts = defaultdict(float)
    for row in bom:
        if str(_get(row, "isAlternate") or "0").strip() in ("1", "YES", "Yes", "true"):
            continue
        product = _get(row, "productId")
        if product in demand:
            parts[_get(row, "itemId")] += demand[product] * to_number(_get(row, "quantity"))
    return dict(parts)


def open_supply(purchase_orders, po_lines, shipment_lines):
    """Open PO lines not yet shipped, per part, earliest requested date first."""
    shipped = {_get(s, "purchaseOrderLineId") for s in shipment_lines}
    po = {_get(p, "uid"): p for p in purchase_orders}
    out = defaultdict(list)
    for line in po_lines:
        p = po.get(_get(line, "purchaseOrderId"))
        if not p or _get(p, "orderStatus") != "Open" or _get(line, "uid") in shipped:
            continue
        out[_get(line, "ProductId")].append({
            "poId": _get(p, "uid"), "supplierId": _get(p, "SupplierId"),
            "requestedDeliveryDate": to_date(_get(p, "requestedDeliveryDate")).isoformat(),
            "quantity": to_number(_get(line, "Quantity"))})
    for rows in out.values():
        rows.sort(key=lambda r: r["requestedDeliveryDate"])
    return out


def week_check(data, asof, days=7):
    demand = basket_demand(data["salesOrders"], data["salesOrderLines"],
                           data["salesShipmentLines"], asof, days)
    parts = explode(demand, data["BOM"])
    supply = open_supply(data["purchaseOrders"], data["purchaseOrderLines"],
                         data["supplyShipmentLines"])
    names = {_get(p, "uid"): _get(p, "Name") for p in data["products"]}
    sup_names = {_get(s, "uid"): _get(s, "Name") for s in data["suppliers"]}
    rows = []
    for part, need in sorted(parts.items()):
        have = lots.available(data["productInventory"], part, asof)
        short = max(0.0, need - have)
        row = {"productId": part, "name": names.get(part, part), "need": need,
               "shippable": have, "shortfall": short, "cover": []}
        if short:
            left = short
            for po in supply.get(part, []):
                if left <= 0:
                    break
                row["cover"].append(dict(po, supplier=sup_names.get(po["supplierId"], po["supplierId"])))
                left -= po["quantity"]
        rows.append(row)
    rows.sort(key=lambda r: -r["shortfall"])
    return {"days": days, "baskets": demand, "parts": rows,
            "short": [r for r in rows if r["shortfall"] > 0]}

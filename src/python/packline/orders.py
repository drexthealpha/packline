"""Store orders: late ones, what holds them up, and revenue by basket (task 4)."""
from collections import defaultdict

from . import cover, plain
from .dates import to_date, to_number
from .common import NEXT_STEP, OPEN_SALES_STATUSES, SNAPSHOT, _g


def unshipped_value(sales_lines, shipment_lines):
    """Per sales order: the value still to ship, line by line (units not shipped yet x the
    line's unit price), the same unit price revenue_by_product counts shipped revenue with."""
    sent = defaultdict(float)
    for s in shipment_lines:
        sent[_g(s, "salesOrderLineId")] += to_number(_g(s, "quantityShipped"))
    out = defaultdict(float)
    for line in sales_lines:
        qty = to_number(_g(line, "Quantity"))
        if qty > 0:
            left = qty - min(qty, sent[_g(line, "uid")])
            out[_g(line, "salesOrderId")] += to_number(_g(line, "Value")) / qty * left
    return out


def late_sales_orders(sales_orders, asof=SNAPSHOT, customers=(), sales_lines=None, shipment_lines=()):
    """Open or part-shipped store orders whose committed ship date has passed and that still
    have something to ship. value is the order's full value; unshipped (with the lines) what
    is still to ship of it. With the lines, an order shipped in full whose status was never
    updated is not late (nothing left to ship): those are counted in shippedInFull."""
    asof = to_date(asof)
    stores = {_g(c, "uid"): _g(c, "Name") for c in customers}
    left = unshipped_value(sales_lines, shipment_lines) if sales_lines is not None else None
    late, done = [], 0
    for o in sales_orders:
        if _g(o, "orderStatus") not in OPEN_SALES_STATUSES:
            continue
        committed = to_date(_g(o, "committedShipDate"))
        if committed and committed < asof:
            if left is not None and round(left[_g(o, "uid")], 2) <= 0:
                done += 1
                continue
            late.append({"orderId": _g(o, "uid"), "customerId": _g(o, "CustomerId"),
                         "customer": stores.get(_g(o, "CustomerId")) or _g(o, "CustomerId"),
                         "status": _g(o, "orderStatus"),
                         # The day the store placed it: how a store names its order on the phone.
                         "placed": (_g(o, "orderPlacedDate") or "")[:10] or None,
                         "committedShipDate": committed.isoformat(),
                         "daysLate": (asof - committed).days,
                         "value": round(to_number(_g(o, "OrderValue")), 2)})
            if left is not None:
                late[-1]["unshipped"] = round(left[_g(o, "uid")], 2)
    late.sort(key=lambda r: (-r["daysLate"], -r["value"]))
    out = {"count": len(late), "value": round(sum(r["value"] for r in late), 2), "orders": late}
    if left is not None:
        out["unshipped"] = round(sum(r["unshipped"] for r in late), 2)
        out["shippedInFull"] = done
    return out


def hold_ups(late, data, week):
    """What holds up each late store order: its baskets with units still to ship, and the parts
    of them (bill of materials, primary components) that are short on the shelf this week
    (packweek's week["short"]: need over stock with more than 21 days left). An order with no
    short part has every part on the shelf: it waits on picking and shipping, not on stock."""
    names = {_g(p, "uid"): _g(p, "Name") for p in data["products"]}
    short = {r["productId"]: r for r in week["short"]}
    sent = defaultdict(float)
    for x in data["salesShipmentLines"]:
        sent[_g(x, "salesOrderLineId")] += to_number(_g(x, "quantityShipped"))
    parts = defaultdict(set)
    for row in data["BOM"]:
        if str(_g(row, "isAlternate") or "0").strip() not in ("1", "YES", "Yes", "true"):
            parts[_g(row, "productId")].add(_g(row, "itemId"))
    baskets = defaultdict(list)
    for line in data["salesOrderLines"]:
        left = to_number(_g(line, "Quantity")) - sent[_g(line, "uid")]
        if left > 0:
            baskets[_g(line, "salesOrderId")].append((_g(line, "ProductId"), left))
    for o in late["orders"]:
        rows = baskets.get(o["orderId"], [])
        o["baskets"] = [{"productId": p, "name": names.get(p, p), "units": u} for p, u in rows]
        held = sorted({i for p, _ in rows for i in parts[p] if i in short})
        o["short"] = [{"productId": i, "name": short[i]["name"]} for i in held]
    late["heldByStock"] = sum(1 for o in late["orders"] if o["short"])
    return late


def late_step(late, short_rows=None):
    """The late-orders card's next step, from hold_ups: ship the orders whose parts are all on
    the shelf, oldest first; the others wait on the parts short on the shelf, and the stores
    are told the day the part is likely in (short_rows: packweek rows with a coverPlan)."""
    held = [o for o in late["orders"] if o.get("short")]
    if not held:
        return NEXT_STEP["late"]
    parts = sorted({p["name"] for o in held for p in o["short"]})
    free = late["count"] - len(held)
    # The first sentence is the card's face (one short step); the wait and what to tell the
    # stores are under Details.
    out = (f"Ship the {plain.num(free)} ready orders first. " if free else "")
    days = [(r["name"], r["coverPlan"]) for r in (short_rows or {}).values()
            if r.get("coverPlan", {}).get("inBy") and r["name"] in parts]
    # When what is on the way covers every part they wait on, say so here too, as the plan's
    # "Covered this week" line does: no extra order, only a wait.
    on_way = (", both already on the way" if len(parts) == 2 else ", already on the way") if days and len(days) == len(parts) else ""
    names = parts[0] if len(parts) == 1 else ", ".join(parts[:-1]) + " and " + parts[-1]
    out += f"{'The other ' if free else ''}{plain.num(len(held))} wait on {names}{on_way}."
    if days:
        said = [f"{n} are {cover.when(p)}" for n, p in days]
        if len(said) == 1:
            return out + f" Tell those stores: {said[0]}, counting every shipment."
        # One sentence per part, so each stays short (screen check S6).
        return out + " Tell those stores: " + ". ".join(said) + "; each counts every shipment."
    return out + " Tell the stores the new date."


def revenue_by_product(sales_orders, sales_lines, products, asof=SNAPSHOT, shipment_lines=()):
    """Revenue per finished product, orders placed by asof, two ways:
      revenue  booked: the sales order line value, open orders included
      shipped  shipped so far: units on sales shipment lines x the line's unit price
    """
    asof = to_date(asof)
    names = {_g(p, "uid"): _g(p, "Name") for p in products}
    placed = {_g(o, "uid"): to_date(_g(o, "orderPlacedDate")) for o in sales_orders}
    sent = defaultdict(float)
    for s in shipment_lines:
        sent[_g(s, "salesOrderLineId")] += to_number(_g(s, "quantityShipped"))
    rev = defaultdict(float)
    shipped = defaultdict(float)
    units = defaultdict(float)
    for line in sales_lines:
        d = placed.get(_g(line, "salesOrderId"))
        if d is None or d > asof:
            continue
        value, qty = to_number(_g(line, "Value")), to_number(_g(line, "Quantity"))
        rev[_g(line, "ProductId")] += value
        units[_g(line, "ProductId")] += qty
        if qty > 0:
            shipped[_g(line, "ProductId")] += value / qty * min(qty, sent[_g(line, "uid")])
    rows = [{"productId": k, "name": names.get(k, k), "revenue": round(v, 2),
             "shipped": round(shipped[k], 2), "units": units[k]} for k, v in rev.items()]
    rows.sort(key=lambda r: -r["revenue"])
    return {"total": round(sum(rev.values()), 2), "shipped": round(sum(shipped.values()), 2),
            "products": rows}


def apply_revenue(revenue, by_name, source):
    """Use SCO's RevenueByBasket KPI values (booked, by basket name) for the screens; the
    shipped figures stay Packline's own."""
    for p in revenue["products"]:
        if p["name"] in by_name:
            p["revenue"] = round(by_name[p["name"]], 2)
    revenue["products"].sort(key=lambda r: -r["revenue"])
    revenue["total"] = round(sum(p["revenue"] for p in revenue["products"]), 2)
    revenue["source"] = source
    return revenue

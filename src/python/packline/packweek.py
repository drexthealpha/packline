"""Can this week's baskets be packed?

Open and part-shipped store orders whose committed ship date falls within `days`
(including overdue ones) are exploded through the bill of materials into parts. Each part's need is set
against its shippable stock (lots.available). A gap is then set against the supply that
arrives within the same days: supply shipments in transit and what is still to ship on Open and
PartialShip PO lines, both by the PO's requested date (shipment_due). The first of those that cover
the gap are named, so Sam knows which shipment, carrier or supplier to chase.
"""
from collections import defaultdict
from datetime import timedelta

from . import cover, forecast, lots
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


def days_overdue(eta, delivered, asof):
    """The one overdue rule for anything Sam waits on (Monday's card 1, the supplier sheets
    and call dialogs, the scorecard): its due date (shipment_due for a shipment on its way,
    the PO's requested date for a PO line not shipped yet) is before asof and it was not
    delivered by asof. Returns the days overdue, 0 when it is not overdue."""
    eta, delivered, asof = to_date(eta), to_date(delivered), to_date(asof)
    if not (eta and asof) or (delivered and delivered <= asof) or eta >= asof:
        return 0
    return (asof - eta).days


def shipment_due(s):
    """A supply shipment's due date: the PO's requested delivery date, which the shipment
    carries as its requested arrival (the same date on all 1,777 shipments in the data). It is
    the one date every page judges by: on time (SCO KPIs SupplierOTIF and LateSupplierDeliveries) and overdue both
    count from it, so a delivery is late, or a shipment on its way overdue, from the same day.
    The carrier's committed arrival is not used: it is a second promise (earlier than the PO
    date on 999 shipments, later on 586), and two baselines side by side disagree."""
    return to_date(_get(s, "requestedTimeOfArrival") or _get(s, "committedTimeOfArrival")
                   or _get(s, "estimatedTimeOfArrival"))


def promised(row):
    """The date a supplier gave on a call and Packline saved in SCO (a PO's
    committedDeliveryDate, a shipment's updatedEta), as ISO text, or None."""
    d = to_date(_get(row, "committedDeliveryDate") or _get(row, "updatedEta"))
    return d.isoformat() if d else None


def tracking(s):
    """The carrier's tracking number of a supply shipment (SC_Data parcelTrackingNumber), or
    None: the contest data has none, so the pages say to ask for it."""
    return str(_get(s, "parcelTrackingNumber") or "").strip() or None


def ship_by(order):
    """The date an order must ship: its committed ship date (the promise, the same date the
    late-store-orders count uses), else its requested ship date."""
    return to_date(_get(order, "committedShipDate") or _get(order, "requestedShipDate"))


def basket_demand(sales_orders, sales_lines, shipment_lines, asof, days=7):
    """Units of each finished product still to ship on orders whose committed ship date
    (see ship_by) is on or before asof + days, overdue ones included."""
    asof = to_date(asof)
    horizon = asof + timedelta(days=days)
    due = {_get(o, "uid") for o in sales_orders
           if _get(o, "orderStatus") in OPEN
           and ship_by(o) is not None and ship_by(o) <= horizon}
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


def incoming_supply(purchase_orders, po_lines, shipments, shipment_lines, carriers=(), asof=None):
    """Supply not in the warehouse yet, per part, earliest arrival first. Two kinds:
      shipment  a supply shipment still on its way (status Shipped, not delivered): its
                lines, by the PO's requested date (shipment_due)
      po        what is left to ship on an Open or PartialShip PO line (ordered minus every
                shipment line against it, delivered or not), by the PO requested date
    Overdue by days_overdue, the rule the supplier sheets use too.
    """
    asof = to_date(asof) if asof else None
    po = {_get(p, "uid"): p for p in purchase_orders}
    line_of = {_get(l, "uid"): l for l in po_lines}
    ship = {_get(s, "uid"): s for s in shipments}
    carrier_names = {_get(c, "uid"): _get(c, "Name") for c in carriers}
    shipped = defaultdict(float)
    out = defaultdict(list)
    for sl in shipment_lines:
        lid = _get(sl, "purchaseOrderLineId")
        qty = to_number(_get(sl, "quantityShipped"))
        shipped[lid] += qty
        s = ship.get(_get(sl, "supplyShipmentId"))
        if s is None or str(_get(s, "Status") or "").strip() != "Shipped" or to_date(_get(s, "deliveredDateTime")):
            continue
        line = line_of.get(lid)
        part = _get(line, "ProductId") if line else _get(sl, "ProductId")
        eta = shipment_due(s)
        carrier = _get(s, "CarrierID")
        out[part].append({
            "kind": "shipment", "shipmentId": _get(s, "uid"), "poId": _get(sl, "purchaseOrderId"),
            "supplierId": _get(s, "SupplierId"), "carrierId": carrier,
            "carrier": carrier_names.get(carrier, carrier), "tracking": tracking(s),
            "date": eta.isoformat() if eta else None, "quantity": qty, "promised": promised(s)})
    for line in po_lines:
        p = po.get(_get(line, "purchaseOrderId"))
        if not p or _get(p, "orderStatus") not in ("Open", "PartialShip"):
            continue
        left = to_number(_get(line, "Quantity")) - shipped[_get(line, "uid")]
        if left <= 0:
            continue
        due = to_date(_get(p, "requestedDeliveryDate"))
        out[_get(line, "ProductId")].append({
            "kind": "po", "poId": _get(p, "uid"), "poStatus": _get(p, "orderStatus"),
            "supplierId": _get(p, "SupplierId"), "lineId": _get(line, "uid"),
            "ordered": to_number(_get(line, "Quantity")), "lineValue": to_number(_get(line, "Value")),
            "date": due.isoformat() if due else None, "quantity": left, "promised": promised(p)})
    for part, rows in out.items():
        for r in rows:
            d = to_date(r["date"])
            r["daysOverdue"] = days_overdue(d, None, asof) if asof else 0
            r["overdue"] = r["daysOverdue"] > 0
        # On the way first (it is nearer), then by date, then id, so the order is stable.
        rows.sort(key=lambda r: (r["date"] or "9999", r["kind"] != "shipment",
                                 r.get("shipmentId") or r["poId"]))
    return out


def open_supply(purchase_orders, po_lines, shipment_lines):
    """Lines of Open POs with nothing shipped yet (the old, narrower view; kept for callers)."""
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


def part_sources(data):
    """Per (part, supplier), from the deliveries in the data: how many, how many by the PO
    requested date, and the median days from PO placed to delivered (the lead time); and
    per (None, supplier) the same over all parts (the supplier's overall record)."""
    po = {_get(p, "uid"): p for p in data["purchaseOrders"]}
    part_of = {_get(l, "uid"): _get(l, "ProductId") for l in data["purchaseOrderLines"]}
    ship = {_get(s, "uid"): s for s in data["supplyShipments"]}
    seen = set()
    rows = defaultdict(lambda: {"delivered": 0, "onTime": 0, "lead": []})
    for sl in data["supplyShipmentLines"]:
        s, p = ship.get(_get(sl, "supplyShipmentId")), po.get(_get(sl, "purchaseOrderId"))
        part = part_of.get(_get(sl, "purchaseOrderLineId"))
        got = to_date(_get(s, "deliveredDateTime")) if s else None
        if not (p and part and got):
            continue
        due, placed = to_date(_get(p, "requestedDeliveryDate")), to_date(_get(p, "orderPlacedDate"))
        for key in (part, None):
            if (key, _get(sl, "supplyShipmentId")) in seen:
                continue
            seen.add((key, _get(sl, "supplyShipmentId")))
            r = rows[(key, _get(p, "SupplierId"))]
            r["delivered"] += 1
            r["onTime"] += bool(due and got <= due)
            if placed:
                r["lead"].append((got - placed).days)
    out = {}
    for k, r in rows.items():
        lead = sorted(r["lead"])
        out[k] = {"delivered": r["delivered"], "onTime": r["onTime"],
                  "leadDays": lead[len(lead) // 2] if lead else None}
    return out


def reorder(row, supply, sources, sup_names, asof, horizon, min_deliveries=5, poor=()):
    """What to do if the overdue shipment or PO a short part waits for does not come.
      supplier  the source for this part with the best on-time share over at least
                `min_deliveries` deliveries of it (ties: the shorter lead time); when no
                supplier has delivered it that often, the best overall record (onTimeFor
                "part" or "all"); its lead time (median days PO placed to delivered) and
                the day an order placed today would arrive
      covers    the on-time arrivals (not overdue) from suppliers not in `poor` (Poor and
                Very poor are not counted on) that come before a backup order could
                (else by the end of the week), first ones first, until they cover the gap
      quantity  the gap those leave open: the backup to order; 0 when they cover it
      backup    the first of the covers, if any
      skipped   the first on-time arrival from a poor supplier that was not counted on
      chase     the other overdue arrivals of the part, to chase as well"""
    asof = to_date(asof)
    best = None
    for scope in (row["productId"], None):
        for (part, sid), s in sources.items():
            if part != scope or s["delivered"] < min_deliveries or s["leadDays"] is None:
                continue
            key = (-s["onTime"] / s["delivered"], s["leadDays"], sid)
            if best is None or key < best[0]:
                best = (key, sid, s)
        if best:
            break
    by = horizon
    if best:
        by = min(horizon, (asof + timedelta(days=best[2]["leadDays"])).isoformat())
    on_time = [r for r in supply if r["date"] and r["date"] <= by and not r["overdue"]]
    keep = ("kind", "shipmentId", "poId", "date", "quantity", "supplierId", "carrier", "tracking")
    pick = lambda r: dict({k: r.get(k) for k in keep}, supplier=sup_names.get(r["supplierId"], r["supplierId"]))
    covers, left = [], row["gap"]
    for r in on_time:
        if left <= 0:
            break
        if r["supplierId"] not in poor:
            covers.append(pick(r))
            left -= r["quantity"]
    skipped = next((pick(r) for r in on_time if r["supplierId"] in poor), None)
    first = next((c for c in row.get("cover", []) if c["overdue"]), None)
    chase = [pick(r) | {"daysOverdue": r["daysOverdue"]} for r in supply if r["overdue"]
             and not (first and (r.get("shipmentId"), r["poId"]) == (first.get("shipmentId"), first["poId"]))]
    out = {"quantity": max(0.0, left), "by": by, "covers": covers,
           "backup": covers[0] if covers else None, "skipped": skipped, "chase": chase,
           "supplierId": None}
    if best:
        _, sid, s = best
        out.update(supplierId=sid, supplier=sup_names.get(sid, sid), deliveries=s["delivered"],
                   onTimeFor="part" if scope else "all",
                   onTimePct=round(100.0 * s["onTime"] / s["delivered"], 1), leadDays=s["leadDays"],
                   arrives=(asof + timedelta(days=s["leadDays"])).isoformat())
    return out


def week_check(data, asof, days=7, poor=(), window=lots.SHIP_WINDOW_DAYS):
    """Per part: need for the week, shippable stock, the gap between them, the supply that
    arrives by the end of the week (in transit, then PO lines still to ship), and what is
    still short after it (poor: the ids of Poor and Very poor suppliers, whose arrivals
    a backup order does not count on). A part needs Sam when its gap is not covered, or is covered only
    by supply that is already overdue (then the overdue shipment or PO is the one to chase).
    window: the ship rule (lots.window_for); shippable stock is the lots with more days left."""
    asof_d = to_date(asof)
    horizon = (asof_d + timedelta(days=days)).isoformat()
    demand = basket_demand(data["salesOrders"], data["salesOrderLines"],
                           data["salesShipmentLines"], asof, days)
    parts = explode(demand, data["BOM"])
    supply = incoming_supply(data["purchaseOrders"], data["purchaseOrderLines"],
                             data["supplyShipments"], data["supplyShipmentLines"],
                             data.get("carriers", ()), asof)
    names = {_get(p, "uid"): _get(p, "Name") for p in data["products"]}
    sup_names = {_get(s, "uid"): _get(s, "Name") for s in data["suppliers"]}
    rows = []
    sources = None
    for part, need in sorted(parts.items()):
        have = lots.available(data["productInventory"], part, asof, window)
        gap = max(0.0, need - have)
        due = [r for r in supply.get(part, []) if r["date"] and r["date"] <= horizon]
        arriving = sum(r["quantity"] for r in due)
        in_transit = sum(r["quantity"] for r in due if r["kind"] == "shipment")
        row = {"productId": part, "name": names.get(part, part), "need": need,
               "shippable": have, "gap": gap, "arriving": arriving, "inTransit": in_transit,
               "shortfall": max(0.0, gap - arriving), "cover": []}
        left = gap
        for r in due:
            if left <= 0:
                break
            row["cover"].append(dict(r, supplier=sup_names.get(r["supplierId"], r["supplierId"])))
            left -= r["quantity"]
        row["atRisk"] = bool(row["shortfall"] or any(c["overdue"] for c in row["cover"]))
        if gap > 0:
            if sources is None:
                sources = part_sources(data)
                forecasts = {sid: forecast.supplier_forecast(r) for sid, r in forecast.records(data, asof_d).items()}
                alts = {_get(b, "itemId") for b in data["BOM"]
                        if str(_get(b, "isAlternate") or "0").strip() in ("1", "YES", "Yes", "true")}
                stock = {a: lots.available(data["productInventory"], a, asof, window) for a in alts}
            if row["atRisk"]:
                row["reorder"] = reorder(row, supply.get(part, []), sources, sup_names, asof_d, horizon,
                                         poor=poor)
            # The recommendation: a substitute, the day it is likely in, or an order (cover.py).
            row["coverPlan"] = cover.plan(row, supply.get(part, []), forecasts, sources, sup_names,
                                          asof_d, asof_d + timedelta(days=days), data["BOM"], stock)
            # The one phrase for when it is likely in: the cards, the info line and the table all show it.
            row["when"] = cover.when(row["coverPlan"])
            row["coverText"] = cover.text(row["coverPlan"])
            # One supplier to order from everywhere: the one most likely to deliver by the end
            # of the week (cover.plan), with its record for this part.
            sup = row["coverPlan"].get("supplier")
            if sup and row.get("reorder"):
                s = sources[(part, sup["supplierId"])]
                row["reorder"].update(supplierId=sup["supplierId"], supplier=sup["name"], deliveries=s["delivered"],
                                      onTimeFor="part", onTimePct=round(100.0 * s["onTime"] / s["delivered"], 1),
                                      leadDays=s["leadDays"], arrives=sup["arrives"])
        rows.append(row)
    rows.sort(key=lambda r: (-r["shortfall"], -r["gap"]))
    return {"days": days, "baskets": demand, "parts": rows,
            "short": [r for r in rows if r["gap"] > 0],
            "atRisk": [r for r in rows if r["gap"] > 0 and r["atRisk"]]}

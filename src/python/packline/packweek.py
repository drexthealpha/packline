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
    the one date every page judges by: on time (SCO KPIs SupplierOTIF and LatePOLines) and overdue both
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


# A supplier's trade, read from the words in its name in the contest data, and the product
# categories (products.csv Category) that trade makes. The contest PO history has every
# supplier on every item, so the history alone would send a candy reorder to the box maker.
TRADE_WORDS = {"Confections": {"Candy", "Chocolate"}, "Bakery": {"Cookies"},
               "Chocolatiers": {"Chocolate", "Beverage"}, "Nut": {"Nuts"},
               "Snacks": {"Snacks"}, "Packaging": {"Packaging"}}


def trades(suppliers):
    """{supplierId: the product categories its trade makes}, for suppliers whose name has a
    trade word (TRADE_WORDS); a supplier without one is left out (it can be asked for anything)."""
    out = {}
    for s in suppliers:
        words = str(_get(s, "Name") or "").replace(".", " ").split()
        cats = set().union(*[TRADE_WORDS[w] for w in words if w in TRADE_WORDS])
        if cats:
            out[_get(s, "uid")] = cats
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
    # The part's PO history: how many PO lines each supplier had for it. A regular supplier of
    # the part is one with at least the average number of lines among its suppliers (without
    # this, a reorder of Gingerbread Cookies went to the box maker, which had the fewest but the
    # best on-time record). best_source asks the suppliers whose trade makes the part first.
    lines = defaultdict(int)
    for l in data["purchaseOrderLines"]:
        p = po.get(_get(l, "OrderId") or _get(l, "purchaseOrderId"))
        if p and _get(l, "ProductId"):
            lines[(_get(l, "ProductId"), _get(p, "SupplierId"))] += 1
    per_part = defaultdict(list)
    for (part, sid), n in lines.items():
        per_part[part].append(n)
    for (part, sid), n in lines.items():
        mean = sum(per_part[part]) / len(per_part[part])
        r = out.setdefault((part, sid), {"delivered": 0, "onTime": 0, "leadDays": None})
        r.update(lines=n, regular=n >= mean)
    # Whether the supplier's trade makes the part (None: no trade word in its name).
    cat = {_get(p, "uid"): _get(p, "productCategory") or _get(p, "Category") for p in data.get("products", ())}
    trade = trades(data.get("suppliers", ()))
    strategic = {_get(s, "uid") for s in data.get("suppliers", ())
                 if str(_get(s, "Type") or "").lower() == "strategic"}
    for (part, sid), r in out.items():
        if part is not None and sid in trade:
            r["trade"] = cat.get(part) in trade[sid]
        r["strategic"] = sid in strategic
    return out


def best_source(sources, part, min_deliveries=5):
    """The supplier to order `part` from: among the suppliers whose trade makes it (trades) and
    are 80% or more on time overall; else the strategic suppliers that are; else its regular
    suppliers (part_sources: at least the average number of PO lines for the part), the best on-time share for this part over at
    least `min_deliveries` deliveries of it (ties: the shorter lead time); when none has
    delivered it that often, the regular supplier with the best overall record. Returns
    (supplierId, its record, scope "part" or "all"), or None when no supplier has had a PO
    line for the part and none has delivered anything that often."""
    # Who can be asked for the part, first set that has anyone: the suppliers whose trade makes
    # it (a candy reorder never goes to the box maker); then the strategic suppliers (suppliers.csv
    # Type), which carry every line; then its regular suppliers. In the first two, a supplier
    # under 80% on time overall (the scorecard's Poor line) is passed over.
    ok = lambda sid: (sources.get((None, sid)) or {}).get("delivered", 0) and \
        sources[(None, sid)]["onTime"] / sources[(None, sid)]["delivered"] >= 0.8
    ids = {sid for (p, sid) in sources if p == part}
    regular = ({sid for sid in ids if sources[(part, sid)].get("trade") and ok(sid)}
               or {sid for sid in ids if sources[(part, sid)].get("strategic") and ok(sid)}
               or {sid for sid in ids if sources[(part, sid)].get("regular")})
    for scope in (part, None):
        best = None
        for (p, sid), s in sources.items():
            # No PO-line history for the part at all (a test's data): every supplier counts.
            if regular and sid not in regular:
                continue
            if p != scope or s["delivered"] < min_deliveries or s["leadDays"] is None:
                continue
            key = (-s["onTime"] / s["delivered"], s["leadDays"], sid)
            if best is None or key < best[0]:
                best = (key, sid, s)
        if best:
            return best[1], best[2], "part" if scope else "all"
    return None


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
    found = best_source(sources, row["productId"], min_deliveries)
    best = (None, found[0], found[1]) if found else None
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
                   onTimeFor=found[2],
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
                forecasts = forecast.forecasts(data, asof_d)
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


def _order_parts(data, asof, days):
    """The store orders that must ship by asof + days (overdue ones too), each with the parts
    its baskets still need (bill of materials, primary components), earliest ship date first:
    [{"orderId", "customerId", "shipBy", "parts": {part: units}}]."""
    asof_d = to_date(asof)
    horizon = asof_d + timedelta(days=days)
    sent = defaultdict(float)
    for s in data["salesShipmentLines"]:
        sent[_get(s, "salesOrderLineId")] += to_number(_get(s, "quantityShipped"))
    left = defaultdict(lambda: defaultdict(float))
    for line in data["salesOrderLines"]:
        n = to_number(_get(line, "Quantity")) - sent[_get(line, "uid")]
        if n > 0:
            left[_get(line, "salesOrderId")][_get(line, "ProductId")] += n
    out = []
    for o in data["salesOrders"]:
        by = ship_by(o)
        if _get(o, "orderStatus") not in OPEN or by is None or by > horizon or not left.get(_get(o, "uid")):
            continue
        out.append({"orderId": _get(o, "uid"), "customerId": _get(o, "customerId"),
                    "shipBy": by.isoformat(), "parts": explode(left[_get(o, "uid")], data["BOM"])})
    out.sort(key=lambda o: (o["shipBy"], o["orderId"]))
    return out


def _failing(orders, stock, supply, asof):
    """Which orders cannot ship on time: in ship-date order, each takes its parts from the
    shippable stock plus what arrives by its ship date (an overdue order: by today; an
    overdue arrival: from tomorrow); the first part that runs out makes it fail.
    {orderId: the part it waits on}."""
    asof_d = to_date(asof)
    asof, tomorrow = asof_d.isoformat(), (asof_d + timedelta(days=1)).isoformat()
    # An arrival already overdue is not on the shelf today: counted from tomorrow at best.
    when = lambda r: max(r["date"], tomorrow) if r["date"] and r["date"] < asof else r["date"]
    used = defaultdict(float)
    out = {}
    for o in orders:
        day = max(o["shipBy"], asof)
        short = None
        for part, need in sorted(o["parts"].items()):
            have = stock.get(part, 0.0) + sum(r["quantity"] for r in supply.get(part, ()) if when(r) and when(r) <= day)
            if used[part] + need > have + 1e-9:
                short = short or part
            used[part] += need
        if short:
            out[o["orderId"]] = short
    return out


def _whatif_base(data, asof, days, window):
    """What every what-if shares: the arrivals that can be delayed (due from today to the
    week's end; an overdue one is late already), the supply by part, the week's store orders
    with their parts, and the shippable stock of those parts."""
    asof_s = to_date(asof).isoformat()
    horizon = (to_date(asof) + timedelta(days=days)).isoformat()
    supply = incoming_supply(data["purchaseOrders"], data["purchaseOrderLines"], data["supplyShipments"],
                             data["supplyShipmentLines"], data.get("carriers", ()), asof)
    names = {_get(p, "uid"): _get(p, "Name") for p in data["products"]}
    sup_names = {_get(s, "uid"): _get(s, "Name") for s in data["suppliers"]}
    choices = {}
    for part, arrivals in supply.items():
        for r in arrivals:
            if not r["date"] or not asof_s <= r["date"] <= horizon:
                continue
            key = (r["kind"], r.get("shipmentId") if r["kind"] == "shipment" else r["poId"])
            row = choices.setdefault(key, {"id": key[1], "kind": r["kind"], "supplier": sup_names.get(r["supplierId"], r["supplierId"]),
                                           "parts": [], "units": 0.0, "date": r["date"]})
            if names.get(part, part) not in row["parts"]:
                row["parts"].append(names.get(part, part))
            row["units"] += r["quantity"]
    orders = _order_parts(data, asof, days)
    parts = {p for o in orders for p in o["parts"]}
    stock = {p: lots.available(data["productInventory"], p, asof, window) for p in parts}
    return sorted(choices.values(), key=lambda r: (r["date"], r["supplier"], r["id"])), supply, orders, stock, names


def _delayed(supply, choice, late_days):
    new_date = (to_date(choice["date"]) + timedelta(days=late_days)).isoformat()
    same = lambda r: r["kind"] == choice["kind"] and (r.get("shipmentId") if r["kind"] == "shipment" else r["poId"]) == choice["id"]
    return new_date, {p: [dict(r, date=new_date) if same(r) else r for r in rows] for p, rows in supply.items()}


def whatif_choices(data, asof, days=7, window=lots.SHIP_WINDOW_DAYS):
    """The arrivals a what-if can delay: every shipment on its way and every PO still owed
    that is due from today to the week's end, earliest first, one row each: {"id", "kind",
    "supplier", "parts", "units", "date", "breaksAfter"}; breaksAfter: the fewest days late
    that make a store order of the week fail, None when even a week late breaks none."""
    choices, supply, orders, stock, _ = _whatif_base(data, asof, days, window)
    before = _failing(orders, stock, supply, asof)
    for c in choices:
        c["breaksAfter"] = None
        if set(_failing(orders, stock, _delayed(supply, c, days)[1], asof)) - set(before):
            c["breaksAfter"] = next(n for n in range(1, days + 1)
                                    if set(_failing(orders, stock, _delayed(supply, c, n)[1], asof)) - set(before))
    return choices


def whatif(data, asof, arrival, late_days, days=7, window=lots.SHIP_WINDOW_DAYS):
    """One arrival (a shipment on its way, or a PO still owed: whatif_choices' id) comes
    late_days later than its date: which store orders due this week then fail that would ship
    on time otherwise. Each order takes its parts in ship-date order from the shippable stock
    and the arrivals due by its ship date. Returns {"arrival", "lateDays", "newDate",
    "failBefore", "failAfter", "orders": [{"orderId", "customerId", "customer", "shipBy",
    "part", "partName"}]} (orders: the ones that fail only because of the delay), or None for
    an unknown arrival."""
    choices, supply, orders, stock, names = _whatif_base(data, asof, days, window)
    choice = next((c for c in choices if c["id"] == arrival), None)
    if choice is None:
        return None
    new_date, moved = _delayed(supply, choice, late_days)
    before = _failing(orders, stock, supply, asof)
    after = _failing(orders, stock, moved, asof)
    customers = {_get(c, "uid"): _get(c, "Name") for c in data.get("customers", ())}
    newly = [dict(orderId=o["orderId"], customerId=o["customerId"], customer=customers.get(o["customerId"], o["customerId"]),
                  shipBy=o["shipBy"], part=after[o["orderId"]], partName=names.get(after[o["orderId"]], after[o["orderId"]]))
             for o in orders if o["orderId"] in after and o["orderId"] not in before]
    return {"arrival": choice, "lateDays": late_days, "newDate": new_date,
            "failBefore": len(before), "failAfter": len(after), "orders": newly}


def order_choice(data, part, asof, qty):
    """Where to order `qty` units of a part short on the shelf (the pick plan's "Order the
    rest"): the supplier with the best on-time share for this part over at least 5 deliveries
    of it (ties: the shorter lead time; none so often: the best overall record), its lead time
    (median days from PO placed to delivered), the day an order placed today should arrive,
    and the order's value at the part's PO unit cost. None when no supplier has delivered it."""
    from .lots import unit_costs
    found = best_source(part_sources(data), part)
    if not found:
        return None
    sid, s, scope = found
    names = {_get(x, "uid"): _get(x, "Name") for x in data["suppliers"]}
    cost = unit_costs(data["purchaseOrderLines"]).get(part, 0.0)
    asof = to_date(asof)
    return {"productId": part, "quantity": int(qty), "supplierId": sid, "supplier": names.get(sid, sid),
            "onTimePct": round(100.0 * s["onTime"] / s["delivered"], 1), "deliveries": s["delivered"],
            "onTimeFor": scope, "leadDays": s["leadDays"],
            "arrives": (asof + timedelta(days=s["leadDays"])).isoformat(),
            "unitCost": round(cost, 4), "value": round(cost * int(qty), 2)}

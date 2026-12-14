"""Sam's Monday board: the numbers behind the three problems.

Every function takes plain lists of dicts keyed by SC_Data column names, so the
same code runs on the remapped CSV files (tests, `python3 -m packline`) and on
rows read from SC_Data inside IRIS (Packline.Board, Embedded Python).
"""
from collections import defaultdict
from datetime import timedelta

from . import forecast, lots, markdown, packweek, plain, scorecard
from .dates import to_date, to_number

# The contest data is a snapshot as of Friday 11 Dec 2026 (CONTEST_DESCRIPTION.md),
# and the organisers said 11 Dec may be treated as today.
SNAPSHOT = "2026-12-11"
SHIP_WINDOW_DAYS = 21          # task 2: "within the next 3 weeks"
OPEN_SALES_STATUSES = {"Open", "PartialShip"}


def _g(row, key):
    """Column lookup that ignores case, since SQL and CSV spell some names differently."""
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


# ---------------------------------------------------------------- task 1
def owed_pos(purchase_orders, po_lines, shipments, shipment_lines, asof=SNAPSHOT, window_days=7, products=()):
    """Per supplier, every PO it still owes units on, earliest due first: the Open and
    PartialShip PO lines with units left to ship that packweek.incoming_supply counts as
    incoming supply (ordered minus every shipment line against it), so the supplier sheet,
    the call and the shortage maths name the same units. A PO is due soon when its requested
    date is within window_days of asof (overdue ones included); value is what is still owed
    (line value / quantity x units left)."""
    asof = to_date(asof)
    horizon = asof + timedelta(days=window_days)
    names = {_g(p, "uid"): _g(p, "Name") for p in products}
    supply = packweek.incoming_supply(purchase_orders, po_lines, shipments, shipment_lines, (), asof)
    pos = {}
    for part, rows in supply.items():
        for r in rows:
            if r["kind"] != "po":
                continue
            due = to_date(r["date"])
            po = pos.setdefault(r["poId"], {
                "poId": r["poId"], "supplierId": r["supplierId"], "status": r["poStatus"],
                "partShipped": r["poStatus"] == "PartialShip",
                "requestedDeliveryDate": r["date"], "daysToDue": (due - asof).days if due else None,
                "dueSoon": bool(due and due <= horizon), "daysOverdue": r["daysOverdue"],
                "value": 0.0, "unitsLeft": 0.0, "lines": []})
            po["unitsLeft"] += r["quantity"]
            po["value"] += r["lineValue"] / r["ordered"] * r["quantity"] if r["ordered"] else 0.0
            po["lines"].append({"productId": part, "name": names.get(part, part),
                                "ordered": r["ordered"], "quantity": r["quantity"]})
    ordered = defaultdict(float)
    for line in po_lines:
        if _g(line, "purchaseOrderId") in pos:
            ordered[_g(line, "purchaseOrderId")] += to_number(_g(line, "Quantity"))
    out = defaultdict(list)
    for po in pos.values():
        po["value"] = round(po["value"], 2)
        po["unitsOrdered"] = ordered[po["poId"]]
        po["lines"].sort(key=lambda l: l["productId"])
        out[po["supplierId"]].append(po)
    for rows in out.values():
        rows.sort(key=lambda r: (r["requestedDeliveryDate"] or "9999", r["poId"]))
    return dict(out)


def supplier_scorecard(suppliers, shipments, shipment_lines, purchase_orders, asof=SNAPSHOT,
                       call_window_days=7, po_lines=()):
    """On-time delivery per supplier.

    onTimePct   : vs the purchase order's requested delivery date, found through the
                  shipment lines (task 1: "using purchase orders and supply shipments").
                  This is the headline: it is the date Sam ordered for.
    onTimeVsCommittedPct : vs the shipment's committed arrival date, shown beside it.
    A delivery is on time when it arrives on or before that date (by calendar day).
    Only deliveries made by `asof` count.
    """
    asof = to_date(asof)
    names = {_g(s, "uid"): _g(s, "Name") for s in suppliers}
    po_by_id = {_g(p, "uid"): p for p in purchase_orders}
    po_requested = defaultdict(list)
    for line in shipment_lines:
        po = po_by_id.get(_g(line, "purchaseOrderId"))
        if po is not None:
            d = to_date(_g(po, "requestedDeliveryDate"))
            if d:
                po_requested[_g(line, "supplyShipmentId")].append(d)

    blank = {"delivered": 0, "onTimePromised": 0, "onTimeRequested": 0, "daysLate": 0, "inTransit": 0,
             "overdueInTransit": 0, "openPOsDueSoon": 0, "partShippedDueSoon": 0, "unitsOwedSoon": 0.0,
             "openPOValueDueSoon": 0.0}
    stats = {sid: dict(blank, supplierId=sid, name=name) for sid, name in names.items()}

    for s in shipments:
        st = stats.setdefault(_g(s, "SupplierId"), dict(blank, supplierId=_g(s, "SupplierId"),
                                                         name=_g(s, "SupplierId")))
        delivered = to_date(_g(s, "deliveredDateTime"))
        promised = to_date(_g(s, "committedTimeOfArrival"))
        reqs = po_requested.get(_g(s, "uid"))
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        if delivered and delivered <= asof:
            st["delivered"] += 1
            if promised is None or delivered <= promised:
                st["onTimePromised"] += 1
            if requested is None or delivered <= requested:
                st["onTimeRequested"] += 1
            else:
                st["daysLate"] += (delivered - requested).days
        else:
            st["inTransit"] += 1
            if packweek.days_overdue(packweek.shipment_due(s), delivered, asof):
                st["overdueInTransit"] += 1

    # What each supplier still owes this week: not shipped yet, or the balance of a part-shipped
    # PO (owed_pos, the units the shortage maths counts as incoming).
    for sid, rows in owed_pos(purchase_orders, po_lines, shipments, shipment_lines, asof,
                              call_window_days).items():
        st = stats.get(sid)
        for p in rows if st is not None else ():
            if p["dueSoon"]:
                st["openPOsDueSoon"] += 1
                st["partShippedDueSoon"] += p["partShipped"]
                st["unitsOwedSoon"] += p["unitsLeft"]
                st["openPOValueDueSoon"] += p["value"]

    out = []
    for st in stats.values():
        n = st["delivered"]
        late = n - st["onTimeRequested"]
        st["onTimePct"] = round(100.0 * st["onTimeRequested"] / n, 1) if n else None
        st["onTimeVsCommittedPct"] = round(100.0 * st["onTimePromised"] / n, 1) if n else None
        st["lateDeliveries"] = late
        st["avgDaysLate"] = round(st.pop("daysLate") / late, 1) if late else 0.0
        st["openPOValueDueSoon"] = round(st["openPOValueDueSoon"], 2)
        out.append(st)
    out.sort(key=lambda r: (r["onTimePct"] is None, r["onTimePct"] or 0))
    return out


# ---------------------------------------------------------------- task 2
def next_lot(inventory, product_id, asof=SNAPSHOT, min_days=SHIP_WINDOW_DAYS, location=None):
    """The in-stock lot of `product_id` that expires next and can still ship (see lots.py).
    Boundary: a lot expiring exactly on asof + min_days is "within the next 3 weeks" and is
    skipped (asked of the organisers on 5 Dec, unanswered; change with min_days)."""
    return lots.next_lot(inventory, product_id, asof, min_days, location)


# ---------------------------------------------------------------- task 4 numbers
def expiring_inventory(inventory, products, asof=SNAPSHOT, window=SHIP_WINDOW_DAYS):
    asof = to_date(asof)
    names = {_g(p, "uid"): _g(p, "Name") for p in products}
    total = expired = expiring = 0.0
    by_item = defaultdict(lambda: {"expired": 0.0, "expiring": 0.0})
    for r in inventory:
        qty = to_number(_g(r, "Quantity"))
        if qty <= 0:
            continue
        total += qty
        exp = to_date(_g(r, "expirationDate"))
        if exp is None:
            continue
        days = (exp - asof).days
        item = _g(r, "ProductId")
        if days <= 0:
            expired += qty
            by_item[item]["expired"] += qty
        elif days <= window:
            expiring += qty
            by_item[item]["expiring"] += qty
    items = [{"productId": k, "name": names.get(k, k), **v} for k, v in by_item.items()]
    items.sort(key=lambda r: -(r["expired"] + r["expiring"]))
    return {
        "unitsOnHand": total,
        "unitsExpired": expired,
        "unitsExpiring": expiring,
        "pctExpired": round(100.0 * expired / total, 1) if total else 0.0,
        "pctExpiring": round(100.0 * expiring / total, 1) if total else 0.0,
        "windowDays": window,
        "items": items,
    }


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


def late_step(late):
    """The late-orders card's next step, from hold_ups: ship the orders whose parts are all on
    the shelf, oldest first; the others wait on the parts short on the shelf."""
    held = [o for o in late["orders"] if o.get("short")]
    if not held:
        return NEXT_STEP["late"]
    parts = sorted({p["name"] for o in held for p in o["short"]})
    free = late["count"] - len(held)
    out = (f"Ship the {plain.num(free)} with every part on the shelf first, oldest first; " if free else "")
    return out + (f"{plain.num(len(held))} wait on {', '.join(parts)}, short on the shelf. Tell the stores the new date.")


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


# ---------------------------------------------------------------- the board
def ship_ref(c):
    """How a supplier or carrier knows an arrival: its PO number first, then, for a shipment
    on its way, the carrier with SCO's shipment id and the tracking number when SCO has one:
    'PO 2f68421d (FedEx d9882c88)'. The ids are the first 8 characters, as on every page."""
    po = c.get("poId") or (c.get("poIds") or [None])[0]
    ref = f"PO {po[:8]}" if po else "no PO"
    if c.get("kind", "shipment") == "shipment" and c.get("shipmentId"):
        track = f", tracking {c['tracking']}" if c.get("tracking") else ""
        ref += f" ({c.get('carrier') or 'carrier'} {c['shipmentId'][:8]}{track})"
    return ref


def short_text(r, days, by):
    """The card 1 sentence: how many are short on the shelf for the orders due by `by` (the
    end of the week), whether what is due by then covers it (the shortfall maths:
    r["shortfall"]), and the one overdue arrival to chase, by its PO with the carrier and
    shipment id (ship_ref), or its supplier and PO. It fits SCO's 128-character description. Due and overdue as packweek.days_overdue counts them; the due
    date, need, stock and what arrives are in the "Short on the shelf" table."""
    head = f"{plain.num(r['gap'])} {r['name']} short on the shelf"
    if r["shortfall"]:
        out = f"{head}; {plain.num(r['shortfall'])} not covered by what is due by {plain.day(by)}: order now."
    else:
        out = f"{head}, covered by {plain.day(by)}."
    late = [c for c in r["cover"] if c["overdue"]]
    if late:
        c = late[0]
        ago = plain.count(c["daysOverdue"], "day")
        # The supplier is named in the next step (short_next_step), the date in the table.
        if c["kind"] == "shipment":
            out += f" Chase {ship_ref(c)}, {ago} overdue."
        else:
            out += f" Chase {c['supplier']} on {ship_ref(c)}, {ago} overdue."
    return out


def _arrivals(rows):
    """'160 from Cocoa Ridge due Sat 12 Dec and 151 from Cocoa Ridge due Sun 13 Dec'."""
    parts = [f"{plain.num(c['quantity'])} from {c['supplier']} due {plain.day(c['date'])}" for c in rows]
    return ", ".join(parts[:-1]) + (" and " if len(parts) > 1 else "") + parts[-1]


def short_next_step(r):
    """The "Short this week" line's next step, with the fallback worked out from the data
    (packweek.reorder): chase what is overdue; if that fails, the on-time arrivals from
    suppliers that are not Poor or Very poor that cover the gap, and a backup order for
    what they leave short (the same number as reorder.quantity); the other overdue
    arrivals of the part to chase as well; and the best source for more."""
    ro = r.get("reorder")
    if not ro:
        return NEXT_STEP["short"]
    chase = any(c["overdue"] for c in r["cover"])
    src = (f"{ro['supplier']} ({plain.num(ro['onTimePct'])}% on time "
           f"{'for this part' if ro.get('onTimeFor') == 'part' else 'overall'}, about "
           f"{plain.count(ro['leadDays'], 'day')})") if ro.get("supplierId") else None
    late = next((c for c in r["cover"] if c["overdue"]), None)
    out = ""
    who = (late or {}).get("supplier") or "the supplier"
    if late and late["kind"] == "shipment":
        # FedEx or the supplier knows it by the PO and the tracking number, not SCO's id.
        carrier = late.get("carrier") or "carrier"
        out = (f"Ask {who} for a firm date and track it with {carrier} ({late['tracking']}). "
               if late.get("tracking") else
               f"Ask {who} for a firm date and the {carrier} tracking number (SCO has none). ")
    elif late:
        out = f"Chase {who} for a firm date. "
    covers = ro.get("covers") or []
    if ro["quantity"] > 0:
        if chase and covers:
            out += f"If it fails, {_arrivals(covers)} cover {plain.num(r['gap'] - ro['quantity'])}: "
        elif chase:
            sk = ro.get("skipped")
            why = (f" ({plain.num(sk['quantity'])} from {sk['supplier']}, a {sk['standing']} supplier, "
                   f"is not counted on)") if sk and sk.get("standing") else ""
            out += f"If it fails, nothing you can count on arrives by {plain.day(ro['by'])}{why}: "
        out += f"{'order a backup of' if chase else 'Order'} {plain.num(ro['quantity'])}"
        out += f" now from {src}." if src else " now."
    elif covers:
        out += f"If it fails, {_arrivals(covers)} cover it: no extra order needed."
    more = ro.get("chase") or []
    if more:
        late = ", ".join(f"{plain.num(c['quantity'])} from {c['supplier']} on {ship_ref(c)} "
                         f"(due {plain.day(c['date'])})"
                         for c in more[:3])
        out += f" Also chase {late}" + (f" and {len(more) - 3} more." if len(more) > 3 else ".")
    return out.strip()


# Who acts on each line, and what they do. Each line is also an SCO issue (uid below),
# so the owner and the next step travel with it into SCO.
OWNER = {"short": "Purchasing", "chase": "Purchasing", "call": "Sam", "pull": "Warehouse floor", "expiring": "Sam",
         "late": "Dispatch", "damp": "Warehouse floor", "zone": "Warehouse floor"}
NEXT_STEP = {
    "short": "Chase the overdue shipment (carrier, shipment id) or PO for a firm date; if what is due within 7 days does not cover the gap, order now.",
    "chase": "Ask each supplier or carrier for a new date; log what they say with Call on the supplier.",
    "call": "Call the supplier, confirm ship dates of the POs due this week, part-shipped balances too; log the call.",
    "pull": "Pull the expired lots on the pull list and book them as write-off.",
    "expiring": "Mark down the lots in the order on the Issues page (soonest expiry, then value); pack the lots at their alert date first.",
    "late": "Ship the oldest late store orders first; tell the stores the new date.",
    "damp": "Cover candy and cookies, move soft goods off the outer wall, and bring each delivery in from the dock at once.",
    "zone": "Open the cases put away in that zone during the spell; move damp ones to a dry zone and book what is spoiled.",
}


CALL_STANDINGS = ("Very poor", "Poor")
CALL_RULE = ("Call today: a supplier that holds an overdue arrival a short item waits on, or a Poor or "
             "Very poor one that still owes POs this week.")


def call_why(s):
    """Why Sam calls this supplier today, in a few words, or None: the one rule (CALL_RULE) the
    plan's call cards, Suppliers and the supplier sheet use. Overdue counts from the carrier's
    committed arrival (packweek.days_overdue), standing from the PO date, so a Watch or
    Reliable supplier can still hold the shipment a short item waits on."""
    why = []
    if s.get("chase"):
        c = s["chase"][0]
        why.append(f"holds the overdue {c['part']} shipment" if c["kind"] == "shipment" else f"owes the overdue {c['part']} PO")
    if s["standing"] in CALL_STANDINGS and s["openPOsDueSoon"]:
        why.append(f"{s['standing']}, owes {plain.count(s['openPOsDueSoon'], 'PO')} this week")
    return "; ".join(why) or None


def call_step(s, by):
    """The call card's next step: the overdue arrival a short item waits on first, then a date
    for every PO still owed by `by` (part-shipped balances too) and each overdue shipment."""
    out = ""
    if s.get("chase"):
        c = s["chase"][0]
        out = f"Start with {ship_ref(c)}: a firm date{'' if c.get('tracking') else ' and the tracking number'}. "
    return out + (f"Confirm a ship date for each PO due by {plain.day(by)}, part-shipped balances too, and a new "
                  f"date for each shipment past its committed date; log the call.")


def owed_text(s, by):
    """'11 POs owe 3,203 units by Fri 18 Dec (8 part-shipped)'."""
    part = f" ({s['partShippedDueSoon']} part-shipped)" if s.get("partShippedDueSoon") else ""
    return (f"{plain.count(s['openPOsDueSoon'], 'PO')} {'owes' if s['openPOsDueSoon'] == 1 else 'owe'} "
            f"{plain.count(s['unitsOwedSoon'], 'unit')} by {plain.day(by)}{part}")


def call_text(s, by):
    """A call card: why Sam calls first (call_why, in the first sentence, which SCO's 128
    characters keep), then the record and what Sam holds them to on the phone: the shipments
    past the committed date and what is owed by `by`, part-shipped balances included."""
    rest = [f"On time {s['onTimePct']}% of {plain.count(s['delivered'], 'delivery')}"]
    if s.get("chase"):
        c = s["chase"][0]
        po = f"PO {c['poId'][:8]}" if c.get("poId") else ship_ref(c)
        why = f"short {c['part']} wait on its {po}, {plain.count(c['daysOverdue'], 'day')} overdue"
    else:
        why = owed_text(s, by)
    if s["overdueInTransit"]:
        rest.append(f"{plain.count(s['overdueInTransit'], 'shipment')} past the committed date")
    if s.get("chase") and s["openPOsDueSoon"]:
        rest.append(owed_text(s, by))
    return f"Call {s['name']} ({s['standing']}): {why}. " + "; ".join(rest) + "."


def expiring_next_step(markdown):
    """The mark-down's next step: the first lot of the mark-down order with units left to mark
    down once this week's baskets have taken theirs (toBaskets), then how many follow."""
    rows = [l for l in markdown or [] if l.get("markDown", l["quantity"]) > 0]
    if not rows:
        return NEXT_STEP["expiring"]
    first = rows[0]
    return (f"Then mark down {plain.num(first.get('markDown', first['quantity']))} {first['name']} first "
            f"(expiry {plain.day(first['expirationDate'])}); {plain.count(len(rows) - 1, 'lot')} follow.")


def basket_step(expiring):
    """'First pack 4,983 into this week's 1,044 baskets: lots with over 14 days left.' or None."""
    b = expiring.get("baskets") or {}
    if not b.get("units"):
        return None
    return (f"First pack {plain.num(b['units'])} into this week's {plain.num(b['basketCount'])} baskets: "
            f"lots with over {b['minDays']} days left, soonest first.")


def expiring_text(expiring, week):
    """The mark-down line, as a decision Sam can defend: (card text, why). Stores take a lot
    only while it has more than 21 days left (task 2's rule), so none of these lots ships as
    stock. Before marking them down, this week's baskets take what they can (markdown.py:
    open store orders and the demand plan, through the bill of materials, from lots still in
    date a week after the baskets ship); only the rest is marked down."""
    w = expiring["windowDays"]
    b = expiring.get("baskets") or {}
    md_units = b.get("markdownUnits", expiring["unitsExpiring"])
    md_value = b.get("markdownValue", expiring["valueExpiring"])
    text = (f"Mark down {plain.count(md_units, 'unit')} ({plain.money0(md_value)} at cost), too close to expiry "
            f"for stores.")
    if b.get("units"):
        text += f" Pack {plain.num(b['units'])} more into this week's baskets first."
    why = f"Stores take only lots with more than {w} days left."
    if b.get("units"):
        why += (f" A basket packed this week ships within 7 days and needs a week on the shelf, so lots with "
                f"over {b['minDays']} days left still go in: {plain.num(b['units'])} units "
                f"({plain.money0(b['value'])}) of {plain.count(len(b['parts']), 'item')}, for "
                f"{plain.num(b['basketCount'])} baskets (store orders and the demand plan).")
    return text, why


def chase_by_supplier(week):
    """Everything Monday's card 1 says to chase for this week's short parts (the overdue
    arrival it names first and the others under "Also chase"), per supplier, most overdue
    first. One list, so the card, the supplier sheet and the call dialog name the same."""
    out = defaultdict(list)
    for r in week["atRisk"]:
        rows = [c for c in r["cover"] if c["overdue"]][:1] + (r.get("reorder") or {}).get("chase", [])
        for c in rows:
            out[c["supplierId"]].append({"kind": c["kind"], "shipmentId": c.get("shipmentId"),
                                         "poId": c["poId"], "carrier": c.get("carrier"),
                                         "tracking": c.get("tracking"),
                                         "quantity": c["quantity"], "date": c["date"],
                                         "daysOverdue": c["daysOverdue"], "productId": r["productId"],
                                         "part": r["name"]})
    for rows in out.values():
        rows.sort(key=lambda c: (-c["daysOverdue"], c["shipmentId"] or c["poId"]))
    return dict(out)


def chase_line(c):
    """'Chase PO 2f68421d (FedEx d9882c88): 440 Candy Canes (12 ct), due Wed 9 Dec, 2 days overdue.'"""
    late = f"{plain.day(c['date'])}, {plain.count(c['daysOverdue'], 'day')} overdue"
    return f"Chase {ship_ref(c)}: {plain.num(c['quantity'])} {c['part']}, due {late}."


def chase_advice(chase, overdue_in_transit=0):
    """A supplier with something to chase starts with it, never with "No action.". Then how
    many more there are: card 1's other arrivals, and the supplier's other shipments past
    the committed arrival (all listed on its sheet and on the plan's overdue line)."""
    more = len(chase) - 1
    others = overdue_in_transit - sum(1 for c in chase if c["kind"] == "shipment")
    out = chase_line(chase[0]) + (f" And {more} more to chase below." if more else "")
    if others > 0:
        out += (f" {'Also' if not more else 'Plus'} {plain.count(others, 'other shipment')} past "
                f"{'its' if others == 1 else 'their'} committed arrival date.")
    return out


def action_uid(kind, ref, asof):
    """The SCO issue uid of one "Do first" line: the same line on the same day is one issue."""
    return f"DO-{to_date(asof).isoformat()}-{kind}" + (f"-{ref}" if ref else "")


def damp_uid(spell, location="LOC-WARE-001"):
    """The SCO issue of one damp spell: the one Packline.Humidity found by the spell's time
    window ("issue"), else the uid a new issue for it gets (HUM-<location>-<start>)."""
    return spell.get("issue") or f"HUM-{location}-" + spell["start"].replace(":", "")


def line_issues(kind, ref, asof, humidity):
    """The SCO issues one "Do first" line stands for. A line about an event that already has
    its own issue points at it instead of filing it again: the damp line at its damp-spell
    issue. The expiring line stands for the mark-down issues SCO's StockExpiringRate KPI
    raises, one per lot; their uids are SCO's, filled in by Packline.Board on the stack."""
    if kind == "damp" and humidity and humidity.get("spells"):
        return [damp_uid(humidity["spells"][0])]
    if kind == "expiring":
        return []
    return [action_uid(kind, ref, asof)]


PRIORITY = {"short": 0, "late": 1, "pull": 2, "call": 3, "chase": 4, "damp": 5, "expiring": 6, "zone": 7}


def split_first(text):
    """(first sentence, the rest) of a line, at the first sentence end (not after "Nut Co.")."""
    import re
    parts = re.split(r"(?<=[.!?])(?<!Co\.)\s+(?=[A-Z])", (text or "").strip(), maxsplit=1)
    return parts[0], (parts[1] if len(parts) > 1 else "")


def covered_text(r, by, called=()):
    """The plan's info line for a part short on the shelf that this week's arrivals cover:
    not a card, since nothing needs ordering; its overdue arrival is chased on the call."""
    out = f"{plain.num(r['gap'])} {r['name']} short on the shelf, covered by arrivals due by {plain.day(by)}."
    late = next((c for c in r["cover"] if c["overdue"]), None)
    if late:
        where = (f"on the {late['supplier']} call" if late.get("supplierId") in called
                 else f"chase {late['supplier']}")
        out += (f" One of them, {ship_ref(late)}, is {plain.count(late['daysOverdue'], 'day')} overdue: {where}.")
    return out


def plan_cards(items, ctx):
    """The plan page's cards, from the "Do first" lines (each line stays one SCO issue): a short
    headline, who acts, one next step, and the rest behind a click (details, lines). The calls
    and the overdue shipments are one card: one round of phone calls. members: the indexes of
    the lines a card stands for; it is done when all of them are."""
    cards, sup = [], None
    for i, a in enumerate(items):
        k = a["kind"]
        first, rest = split_first(a["nextStep"])
        card = {"kind": k, "ref": a["ref"], "owner": a["owner"], "members": [i], "severity": a["severity"],
                "headline": a["text"], "nextStep": first, "details": [rest] if rest else [], "lines": []}
        if k in ("call", "chase"):
            if sup is None:
                sup = dict(card, kind="suppliers", ref=None, owner="Sam", members=[], details=[], calls=[])
                cards.append(sup)
            sup["members"].append(i)
            sup["severity"] = min(sup["severity"], a["severity"])
            if k == "call":
                s = ctx["suppliers"][a["ref"]]
                sup["calls"].append(s)
                sup["lines"].append({"supplierId": s["supplierId"], "name": s["name"],
                                     "text": f"{s['name']}: {s['callWhy']}"})
                sup["details"].append(a["text"])
            else:
                sup["details"].append(a["text"] + " Purchasing asks each supplier or carrier for a new date.")
                sup["chaseLines"] = a.get("lines") or []
            continue
        if k == "short":
            card["headline"] = split_first(a["text"])[0]
            card["details"] = [split_first(a["text"])[1]] + card["details"]
        elif k == "late":
            late = ctx["late"]
            verb = "is" if late["count"] == 1 else "are"
            card["headline"] = (f"{plain.count(late['count'], 'store order')} {verb} late: "
                                f"{plain.money(late['unshipped'])} still to ship.")
            card["details"] = card["details"] + ["Late: open or part-shipped, past the committed ship date, "
                                                 "with units still to ship. The list is on the Orders page."]
        elif k == "pull":
            e = ctx["expiring"]
            n = len(ctx["writeOff"])
            card["headline"] = f"Pull {plain.count(e['unitsExpired'], 'expired unit')} off the shelf."
            card["details"] = [f"{plain.count(n, 'lot')}, {e['pctExpired']}% of stock on hand. "
                               f"The pull list is on the Lots page."]
        elif k == "expiring":
            e = ctx["expiring"]
            b = e.get("baskets") or {}
            card["headline"] = (f"Mark down {plain.count(b.get('markdownUnits', e['unitsExpiring']), 'unit')} "
                                f"({plain.money0(b.get('markdownValue', e['valueExpiring']))} at cost).")
            first = basket_step(e)
            card["nextStep"] = first or expiring_next_step(e["markdown"])
            card["details"] = [ctx["expiringWhy"]] + ([expiring_next_step(e["markdown"])] if first else []) + [
                "Each lot is its own SCO issue, listed on Issues in mark-down order."]
        elif k == "damp":
            sp = ctx["humidity"]["spells"][0]
            card["headline"] = (f"Damp air {plain.span(sp['start'], plain.hour_after(sp['end']))}: "
                                f"up to {sp['peak']}% humidity inside.")
            card["nextStep"] = "Keep dock doors shut; while receiving, use one door and shut it between trucks."
            card["details"] = [split_first(a["text"])[0], a["nextStep"]]
        cards.append(card)
    if sup is not None:
        calls = sup.pop("calls")
        if calls:
            s = calls[0]
            n = len(calls)
            sup["headline"] = (f"Call {plain.count(n, 'supplier')} today, {s['name']} first." if n > 1
                               else f"Call {s['name']} today.")
            if s.get("chase"):
                c = s["chase"][0]
                sup["nextStep"] = (f"Ask {s['name']} for a firm date{'' if c.get('tracking') else ' and the tracking number'} "
                                   f"on {ship_ref(c)}, which the short {c['part']} wait on.")
            else:
                sup["nextStep"] = f"Ask {s['name']} for a ship date for each PO due by {plain.day(ctx['by'])}."
            sup["details"].append("Log each call with Call on the supplier: it closes that supplier's issue in SCO.")
        else:       # no call due: the card is the overdue shipments alone, Purchasing's
            ch = ctx["chase"]
            sup.update(kind="chase", owner="Purchasing", headline=split_first(ch[0])[0],
                       nextStep=split_first(ch[2])[0], details=[], lines=sup.pop("chaseLines", []))
        sup["details"] = [d for d in sup["details"] if d]
    return cards


SEVERITY = {"short": 1, "chase": 2, "call": 2, "pull": 2, "expiring": 2, "late": 2, "damp": 2, "zone": 3}
LABEL = {"short": "Short on the shelf", "chase": "Overdue shipments", "call": "Supplier", "pull": "Pull expired stock",
         "expiring": "Expiring soon", "late": "Late store orders", "damp": "Weather", "zone": "Zone sensor"}


SCO_DESCRIPTION = 128   # SC_Data.Issue.description, characters
SCO_ISSUE_DATA = 512    # SC_Data.Issue.issueData


def fit(text, n=SCO_DESCRIPTION):
    """Cut at a word so it fits SCO's description (128 characters), with an ellipsis."""
    if len(text) <= n:
        return text
    return text[:n - 1].rsplit(" ", 1)[0].rstrip(",;:") + "…"


def sco_description(label, text, n=SCO_DESCRIPTION):
    """What fits SCO's description whole, so it reads as a sentence in SCO too: the label and
    the text; else the text alone; else its first whole sentences; else its first clause
    (up to a ";"); only then a cut with an ellipsis."""
    import re
    for whole in ((f"{label}: {text}",) if label else ()) + (text,):
        if len(whole) <= n:
            return whole
    out = ""
    for s in re.split(r"(?<=[.!?])(?<!Co\.)\s+(?=[A-Z])", text):   # not after "Nut Co."
        if len((out + " " + s).strip()) > n:
            break
        out = (out + " " + s).strip()
    if out:
        return out
    first = text.split("; ")[0].rstrip(".") + "."
    return first if len(first) <= n else fit(text, n)


def action_issue(item):
    """The SCO issue body for one "Do first" line (POST /api/SC/scdata/v1/issues). The
    description is whole sentences that fit SCO's field; the full line, when longer, is in
    issueData ("text"), which Packline's Issues page shows."""
    import json
    obj = {"short": "Product", "call": "Supplier"}.get(item["kind"], "Location")
    desc = sco_description(LABEL[item["kind"]], item["text"])
    data = {"owner": item["owner"], "nextStep": item["nextStep"], "raisedBy": "Packline"}
    if desc != item["text"] and not desc.startswith(f"{LABEL[item['kind']]}: "):
        data["text"] = item["text"]
        # issueData holds 512 characters: the next step keeps its first whole sentences.
        room = SCO_ISSUE_DATA - len(json.dumps(dict(data, nextStep="")))
        data["nextStep"] = sco_description("", item["nextStep"], room)
    return {"uid": item["uid"], "description": desc,
            "severity": item.get("severity") or SEVERITY[item["kind"]], "impactedObjectType": obj,
            "impactedObjectId": (item["ref"] if obj != "Location" else None) or "LOC-WARE-001", "triggerType": "API",
            "triggerObjectId": "PacklineDoFirst", "issueData": json.dumps(data)}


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


def apply_on_time(suppliers, on_time, source):
    """Use the on-time counts SCO's KPI reports (by supplier name) for the screens, so
    the table, the calls and the KPI tile show one number. Python's own count stays the
    offline fallback; the in-IRIS tests check the two agree."""
    for s in suppliers:
        k = on_time.get(s["name"]) or on_time.get(s["supplierId"])
        if not k or not k.get("delivered"):
            continue
        late = k["delivered"] - k["onTime"]
        if late != s["lateDeliveries"] and late:
            s["avgDaysLate"] = round(s["avgDaysLate"] * s["lateDeliveries"] / late, 1) if s["lateDeliveries"] else 0.0
        s.update(delivered=k["delivered"], lateDeliveries=late,
                 onTimePct=round(100.0 * k["onTime"] / k["delivered"], 1), onTimeSource=source)
    suppliers.sort(key=lambda r: (r["onTimePct"] is None, r["onTimePct"] or 0))
    return suppliers


def forecast_words(humidity):
    """Where the damp-air forecast comes from, said plainly. Both kinds are on the contest's
    calendar (weather.CONTEST_NOW), so the plan and the forecast share one today: "forecast
    recorded Thu 10 Dec, replayed from Fri 11 Dec" (the mock, source "mock") or "live forecast,
    moved to Fri 11 Dec" (the weather service, source "nws", moved by whole days)."""
    from .weather import CONTEST_NOW
    h = humidity or {}
    if h.get("source") == "mock":
        when = f" {plain.day(h['issuedAt'])}" if h.get("issuedAt") else ""
        return f"forecast recorded{when}, replayed from {plain.day(CONTEST_NOW)}"
    return f"live forecast, moved to {plain.day(CONTEST_NOW)}" if h.get("source") == "nws" else "forecast"


def zone_line(zone_summary, asof, days=7):
    """Packline's own dataset as an action: the storage zone with the latest damp spell
    (zones.summary, the damp-air threshold) that ended within `days` before asof, as
    (zoneId, text), or None. The dock is left out: it is damp whenever its doors are open."""
    asof = to_date(asof)
    latest = None
    for z in (zone_summary or {}).get("zones", []):
        for s in z["spells"] if z["storage"] else ():
            if asof - timedelta(days=days) <= to_date(s["end"]) <= asof and (not latest or s["end"] > latest[1]["end"]):
                latest = (z, s)
    if not latest:
        return None
    z, s = latest
    return z["zoneId"], f"{z['name']} damp {s['text']}"


def monday_board(data, asof=SNAPSHOT, humidity=None, on_time=None,
                 on_time_source="SCO KPI SupplierOnTimeRate", zones=None, window=SHIP_WINDOW_DAYS):
    """data: the dict csvdata.load() or scdata.load() returns. on_time: per-supplier
    {"delivered", "onTime"} read from SCO (inside IRIS); without it Python counts them.
    zones: zones.summary() of the zone sensors (Packline's own dataset), for the zone line.
    window: the ship rule (lots.window_for, the day21Ships setting); every count follows it."""
    suppliers = supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                   data["supplyShipmentLines"], data["purchaseOrders"], asof,
                                   po_lines=data["purchaseOrderLines"])
    for s in suppliers:
        s["onTimeSource"] = "Packline (CSV files)"
    if on_time:
        apply_on_time(suppliers, on_time, on_time_source)
    cards = scorecard.scorecards(data["suppliers"], data["supplyShipments"],
                                 data["supplyShipmentLines"], data["purchaseOrders"],
                                 data["purchaseOrderLines"], asof)
    by_id = {c["supplierId"]: c for c in cards}
    for s in suppliers:
        c = by_id.get(s["supplierId"], {})
        s.update(score=c.get("score"), periods=c.get("periods", []),
                 **scorecard.standing_of(c.get("score"), s["onTimePct"]))
    expiring = expiring_inventory(data["productInventory"], data["products"], asof, window)
    expiring["bands"] = lots.expiry_bands(data["productInventory"], asof, window)
    expiring["markdown"] = lots.markdown_order(data["productInventory"], data["products"],
                                               data["purchaseOrderLines"], asof, window)
    expiring["valueExpiring"] = round(sum(l["value"] or 0 for l in expiring["markdown"]), 2)
    # Before the mark-down: what this week's baskets can still use (markdown.basket_use).
    expiring["baskets"] = markdown.basket_use(data, expiring["markdown"], asof)
    for l in expiring["markdown"]:
        l["toBaskets"] = expiring["baskets"]["lots"].get(l["lotId"], 0.0)
        l["markDown"] = l["quantity"] - l["toBaskets"]
    expiring["unitCosts"] = {k: round(v, 4) for k, v in sorted(lots.unit_costs(data["purchaseOrderLines"]).items())}
    writeoff = lots.write_off(data["productInventory"], data["products"], asof)
    late = late_sales_orders(data["salesOrders"], asof, data.get("customers", ()),
                             data["salesOrderLines"], data["salesShipmentLines"])
    revenue = revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"], asof,
                                 data["salesShipmentLines"])
    # A Poor or Very poor supplier's arrival is never counted on: a backup order covers it.
    by_sup = {s["supplierId"]: s for s in suppliers}
    week = packweek.week_check(data, asof, poor={s["supplierId"] for s in suppliers
                                                 if s["standing"] in CALL_STANDINGS}, window=window)
    for r in week["atRisk"]:
        ro = r.get("reorder") or {}
        for b in ro.get("covers", []) + [ro.get("skipped") or {}]:
            if b.get("supplierId") in by_sup:
                b.update(standing=by_sup[b["supplierId"]]["standing"],
                         onTimePct=by_sup[b["supplierId"]]["onTimePct"])
    hold_ups(late, data, week)
    chase = chase_by_supplier(week)
    for s in suppliers:
        s["chase"] = chase.get(s["supplierId"], [])
        if s["chase"]:
            s["advice"] = chase_advice(s["chase"], s["overdueInTransit"])
        elif s["overdueInTransit"] and s["advice"] == scorecard.STANDINGS[-1][2]:
            n = s["overdueInTransit"]
            s["advice"] = (f"Chase the {plain.count(n, 'shipment')} past {'its' if n == 1 else 'their'} "
                           f"committed arrival date.")
    parts = sorted({_g(r, "ProductId") for r in data["productInventory"]})
    names = {_g(p, "uid"): _g(p, "Name") for p in data["products"]}
    pick = []
    for item in parts:
        res = lots.next_lot(data["productInventory"], item, asof, window)
        pick.append({"productId": item, "name": names.get(item, item), "lot": res["lot"],
                     "skipped": len(res["skipped"])})

    # Each line is (kind, ref, text): kind and ref let the screen pick an icon and a link,
    # text is the sentence Sam reads.
    todo = []
    short_rows = {r["productId"]: r for r in week["atRisk"]}
    # Only a part that what is due this week leaves short is a line: it needs an order now. A
    # gap that this week's arrivals cover (one of them overdue) is an info line (covered), and
    # its overdue arrival is on the supplier call (call_why).
    for r in [r for r in week["atRisk"] if r["shortfall"]][:3]:
        todo.append(("short", r["productId"], short_text(r, week["days"], to_date(asof) + timedelta(days=week["days"]))))
    # Every shipment past its committed arrival, whatever part or supplier: one line, one
    # chase entry per supplier, so a call to Cocoa Ridge about card 1's shipment is no surprise.
    overdue = overdue_shipments(data, asof)
    chase_card = chase_overdue(overdue, {s["supplierId"]: s["name"] for s in suppliers})
    if chase_card:
        todo.append(("chase", None, chase_card[0]))
    # One call rule (call_why): the supplier holding an overdue arrival a short item waits on
    # first, then the Poor and Very poor ones that owe POs this week, worst on time first.
    by = to_date(asof) + timedelta(days=week["days"])
    to_call = sorted((s for s in suppliers if call_why(s)), key=lambda s: not s.get("chase"))
    for s in suppliers:
        s["callWhy"] = call_why(s)
        s["callRank"] = to_call.index(s) + 1 if s in to_call else None
    for s in to_call:
        todo.append(("call", s["supplierId"], call_text(s, by)))
    if chase_card and to_call:
        called = [s["name"] for s in to_call if s["overdueInTransit"]]
        if called:
            chase_card = (chase_card[0], chase_card[1], chase_card[2] + " Ask " + (", ".join(called[:-1]) + " and "
                          if len(called) > 1 else "") + called[-1] + " when you call " + ("them" if len(called) > 1 else "it") + ".")
    if writeoff:
        todo.append(("pull", None,
                     f"Pull {plain.count(expiring['unitsExpired'], 'expired unit')} in "
                     f"{plain.count(len(writeoff), 'lot')} off the shelf "
                     f"({expiring['pctExpired']}% of stock on hand)."))
    if expiring["unitsExpiring"]:
        # One line: the lots, in mark-down order, are one press away (Issues page).
        todo.append(("expiring", None, expiring_text(expiring, week)[0]))
    if late["count"]:
        verb = "is" if late["count"] == 1 else "are"
        todo.append(("late", None, f"{plain.count(late['count'], 'store order')} {verb} past the committed "
                                   f"ship date with units still to ship: {plain.money(late['unshipped'])} unshipped."))
    if humidity and humidity.get("spells"):
        sp = humidity["spells"][0]
        inside = (humidity.get("rule") or {}).get("insideC", 15)
        dew = f", outdoor dew point up to {plain.num(sp['dewC'], 1)} °C" if sp.get("dewC") is not None else ""
        todo.append(("damp", None,
                     f"Damp air {plain.span(sp['start'], plain.hour_after(sp['end']))} ({forecast_words(humidity)}): "
                     f"{sp['peak']}% humidity inside at {plain.num(inside, 1)} °C{dew}. Keep dock doors shut; "
                     f"while receiving, use one door and shut it between trucks."))
    zl = zone_line(zones, asof)
    if zl:
        todo.append(("zone", zl[0], zl[1]))
    # What Sam acts on today comes first: an order that cannot wait, then the stores already
    # waiting, the expired stock on the shelf, the supplier calls, the damp air coming, the
    # mark-down, and a check on a past damp spell.
    todo.sort(key=lambda t: PRIORITY[t[0]])
    actions = [t for _, _, t in todo]
    action_items = []
    for k, r, t in todo:
        uids = line_issues(k, r, asof, humidity)
        step = (" ".join(x for x in (basket_step(expiring), expiring_next_step(expiring["markdown"]),
                                     expiring_text(expiring, week)[1]) if x) if k == "expiring"
                else short_next_step(short_rows[r]) if k == "short"
                else chase_card[2] if k == "chase"
                else call_step(by_sup[r], by) if k == "call"
                else late_step(late) if k == "late"
                else NEXT_STEP[k])
        action_items.append({"kind": k, "ref": r, "text": t, "uid": uids[0] if uids else None, "uids": uids,
                             "owner": OWNER[k], "nextStep": step,
                             # A short part that what is due this week covers is less severe.
                             "severity": 2 if k == "short" and not short_rows[r]["shortfall"] else SEVERITY[k]})
        if k == "chase":
            action_items[-1]["lines"] = chase_card[1]
    by_name = {s["supplierId"]: s for s in suppliers}
    cards = plan_cards(action_items, {"expiring": expiring, "late": late, "humidity": humidity,
                                      "writeOff": writeoff, "expiringWhy": expiring_text(expiring, week)[1],
                                      "suppliers": by_name, "chase": chase_card, "by": by})
    covered = [covered_text(r, by, {s["supplierId"] for s in to_call})
               for r in week["atRisk"] if not r["shortfall"]]
    return {"asof": to_date(asof).isoformat(), "actions": actions, "actionItems": action_items,
            "cards": cards, "covered": covered,
            "suppliers": suppliers, "standingRule": scorecard.RULE, "callRule": CALL_RULE,
            "expiring": expiring, "writeOff": writeoff, "lateSalesOrders": late, "revenue": revenue,
            "week": week, "nextLots": pick, "humidity": humidity,
            # The ship rule every lot count above uses (task 2's 21-day boundary, a setting).
            "shipRule": {"windowDays": window, "day21Ships": window != SHIP_WINDOW_DAYS,
                         "text": lots.rule_text(window)},
            # Where the stock is: the site of each inventory row, by name (no bins in the data).
            "sites": {_g(l, "uid"): _g(l, "Name") for l in data.get("locations", ())
                      if _g(l, "uid") in {_g(r, "siteLocationId") for r in data["productInventory"]}}}


# ---------------------------------------------------------------- overdue shipments
def overdue_shipments(data, asof=SNAPSHOT):
    """Every supply shipment on its way and past the arrival the carrier committed to
    (packweek.days_overdue on packweek.shipment_due, the rule card 1 and the scorecard's
    overdueInTransit use), per supplier, oldest first: shipment id, its POs, carrier,
    tracking number (None when SCO has none), committed and PO requested dates, days late."""
    asof_d = to_date(asof)
    pos = {_g(p, "uid"): p for p in data["purchaseOrders"]}
    carriers = {_g(c, "uid"): _g(c, "Name") for c in data.get("carriers", ())}
    po_ids = defaultdict(set)
    for line in data["supplyShipmentLines"]:
        po_ids[_g(line, "supplyShipmentId")].add(_g(line, "purchaseOrderId"))
    out = defaultdict(list)
    for s in data["supplyShipments"]:
        late = packweek.days_overdue(packweek.shipment_due(s), _g(s, "deliveredDateTime"), asof_d)
        if not late:
            continue
        ids = sorted(i for i in po_ids.get(_g(s, "uid"), ()) if i in pos)
        reqs = [d for d in (to_date(_g(pos[i], "requestedDeliveryDate")) for i in ids) if d]
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        committed = to_date(_g(s, "committedTimeOfArrival"))
        out[_g(s, "SupplierId")].append({
            "shipmentId": _g(s, "uid"), "poIds": ids, "supplierId": _g(s, "SupplierId"),
            "carrier": carriers.get(_g(s, "CarrierID"), _g(s, "CarrierID")),
            "tracking": packweek.tracking(s),
            "requestedDate": requested.isoformat() if requested else None,
            "committedDate": committed.isoformat() if committed else None, "daysLate": late})
    for rows in out.values():
        rows.sort(key=lambda r: (-r["daysLate"], r["shipmentId"]))
    return dict(out)


def chase_overdue(overdue, names):
    """The plan's line for the overdue shipments: (text, lines, next step), one line per
    supplier, the supplier with the oldest first, with its count and its oldest (the
    shipments themselves, by PO and carrier, are on its sheet). None when nothing is overdue."""
    if not overdue:
        return None
    sups = sorted(overdue, key=lambda sid: (-overdue[sid][0]["daysLate"], -len(overdue[sid]), sid))
    total = sum(len(v) for v in overdue.values())
    first = overdue[sups[0]][0]
    text = (f"{plain.count(total, 'supplier shipment')} from {plain.count(len(sups), 'supplier')} "
            f"{'is' if total == 1 else 'are'} past the committed arrival date; the oldest is "
            f"{plain.count(first['daysLate'], 'day')} late ({names.get(sups[0], sups[0])}).")
    lines = []
    for sid in sups:
        rows = overdue[sid]
        # Scannable: the count and the oldest; each shipment, by PO and carrier, is on the sheet.
        lines.append({"supplierId": sid, "name": names.get(sid, sid), "count": len(rows),
                      "oldest": rows[0]["daysLate"],
                      "text": f"{names.get(sid, sid)}: {plain.count(len(rows), 'shipment')}, oldest "
                              f"{plain.count(rows[0]['daysLate'], 'day')} late"})
    tracked = any(r["tracking"] for v in overdue.values() for r in v)
    step = ("Ask each supplier or carrier for a new date" + ("" if tracked else " and the tracking number (SCO has none)")
            + "; log what they say with Call on the supplier.")
    return text, lines, step


def arrivals_for(data, item, asof, qty):
    """For a pick plan that is short by `qty`: what is still to come of the item
    (packweek.incoming_supply: shipments on their way, PO lines still to ship), earliest
    first, until it covers qty; each with its supplier, its PO and carrier (ship_ref) and
    whether it is overdue. The thing to chase, by name."""
    supply = packweek.incoming_supply(data["purchaseOrders"], data["purchaseOrderLines"],
                                      data["supplyShipments"], data["supplyShipmentLines"],
                                      data.get("carriers", ()), asof).get(item, [])
    names = {_g(s, "uid"): _g(s, "Name") for s in data["suppliers"]}
    out, left = [], qty
    for r in supply:
        if left <= 0:
            break
        out.append({"kind": r["kind"], "ref": ship_ref(r), "poId": r["poId"], "shipmentId": r.get("shipmentId"),
                    "supplierId": r["supplierId"], "supplier": names.get(r["supplierId"], r["supplierId"]),
                    "date": r["date"], "quantity": r["quantity"], "daysOverdue": r["daysOverdue"]})
        left -= r["quantity"]
    return out


# ---------------------------------------------------------------- one supplier
def supplier_detail(data, supplier_id, asof=SNAPSHOT, window_days=7):
    """What Sam needs on the phone with one supplier: its late deliveries (latest first,
    against the PO requested date, as in the scorecard), shipments still on the way that
    are overdue (packweek.days_overdue: committed arrival passed, not delivered, Monday's card 1 rule),
    and every PO it still owes units on, part-shipped ones included (owed_pos, earliest due first)."""
    asof_d = to_date(asof)
    names = {_g(s, "uid"): _g(s, "Name") for s in data["suppliers"]}
    pos = {_g(p, "uid"): p for p in data["purchaseOrders"]}
    po_ids = defaultdict(set)
    for line in data["supplyShipmentLines"]:
        po_ids[_g(line, "supplyShipmentId")].add(_g(line, "purchaseOrderId"))
    late = []
    for s in data["supplyShipments"]:
        if _g(s, "SupplierId") != supplier_id:
            continue
        ids = sorted(i for i in po_ids.get(_g(s, "uid"), ()) if i in pos)
        reqs = [to_date(_g(pos[i], "requestedDeliveryDate")) for i in ids]
        reqs = [d for d in reqs if d]
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        committed = to_date(_g(s, "committedTimeOfArrival"))
        delivered = to_date(_g(s, "deliveredDateTime"))
        row = {"shipmentId": _g(s, "uid"), "poIds": ids,
               "requestedDate": requested.isoformat() if requested else None,
               "committedDate": committed.isoformat() if committed else None}
        if delivered and delivered <= asof_d and requested and delivered > requested:
            late.append(dict(row, deliveredDate=delivered.isoformat(),
                             daysLate=(delivered - requested).days))
    late.sort(key=lambda r: (r["deliveredDate"], r["shipmentId"]), reverse=True)
    # On the way and overdue: the plan's list (overdue_shipments), oldest first.
    overdue = overdue_shipments(data, asof_d).get(supplier_id, [])
    # Everything it still owes, part-shipped balances included (owed_pos: the shortage maths' units).
    open_pos = owed_pos(data["purchaseOrders"], data["purchaseOrderLines"], data["supplyShipments"],
                        data["supplyShipmentLines"], asof_d, window_days, data["products"]).get(supplier_id, [])
    # How late each PO it owes is likely to be, from its own last deliveries (forecast.py).
    f = forecast.supplier_forecast(forecast.records(data, asof_d).get(supplier_id, []))
    for p in open_pos:
        p["forecast"] = forecast.po_forecast(p, f, asof_d)
    return {"supplierId": supplier_id, "name": names.get(supplier_id), "asof": asof_d.isoformat(),
            "late": late, "overdueInTransit": overdue, "openPOs": open_pos,
            "forecast": dict(f, line=forecast.summary(open_pos, f)) if f else None}

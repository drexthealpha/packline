"""Sam's Monday board: the numbers behind the three problems.

Every function takes plain lists of dicts keyed by SC_Data column names, so the
same code runs on the remapped CSV files (tests, `python3 -m packline`) and on
rows read from SC_Data inside IRIS (Packline.Board, Embedded Python).
"""
from collections import defaultdict
from datetime import timedelta

from . import lots, packweek, scorecard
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
def supplier_scorecard(suppliers, shipments, shipment_lines, purchase_orders, asof=SNAPSHOT,
                       call_window_days=7):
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
    shipped_pos = set()
    for line in shipment_lines:
        po = po_by_id.get(_g(line, "purchaseOrderId"))
        shipped_pos.add(_g(line, "purchaseOrderId"))
        if po is not None:
            d = to_date(_g(po, "requestedDeliveryDate"))
            if d:
                po_requested[_g(line, "supplyShipmentId")].append(d)

    stats = {sid: {"supplierId": sid, "name": name, "delivered": 0, "onTimePromised": 0,
                   "onTimeRequested": 0, "daysLate": 0, "inTransit": 0,
                   "overdueInTransit": 0, "openPOsDueSoon": 0, "openPOValueDueSoon": 0.0}
             for sid, name in names.items()}

    for s in shipments:
        st = stats.setdefault(_g(s, "SupplierId"), {
            "supplierId": _g(s, "SupplierId"), "name": _g(s, "SupplierId"), "delivered": 0,
            "onTimePromised": 0, "onTimeRequested": 0, "daysLate": 0, "inTransit": 0,
            "overdueInTransit": 0, "openPOsDueSoon": 0, "openPOValueDueSoon": 0.0})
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
            if requested and requested < asof:
                st["overdueInTransit"] += 1

    horizon = asof + timedelta(days=call_window_days)
    for p in purchase_orders:
        if _g(p, "orderStatus") != "Open" or _g(p, "uid") in shipped_pos:
            continue
        due = to_date(_g(p, "requestedDeliveryDate"))
        st = stats.get(_g(p, "SupplierId"))
        if st is not None and due and due <= horizon:
            st["openPOsDueSoon"] += 1
            st["openPOValueDueSoon"] += to_number(_g(p, "OrderValue"))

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


def late_sales_orders(sales_orders, asof=SNAPSHOT):
    """Open or part-shipped store orders whose committed ship date has passed."""
    asof = to_date(asof)
    late = []
    for o in sales_orders:
        if _g(o, "orderStatus") not in OPEN_SALES_STATUSES:
            continue
        committed = to_date(_g(o, "committedShipDate"))
        if committed and committed < asof:
            late.append({"orderId": _g(o, "uid"), "customerId": _g(o, "CustomerId"),
                         "status": _g(o, "orderStatus"),
                         "committedShipDate": committed.isoformat(),
                         "daysLate": (asof - committed).days,
                         "value": round(to_number(_g(o, "OrderValue")), 2)})
    late.sort(key=lambda r: (-r["daysLate"], -r["value"]))
    return {"count": len(late), "value": round(sum(r["value"] for r in late), 2), "orders": late}


def revenue_by_product(sales_orders, sales_lines, products, asof=SNAPSHOT):
    """Booked revenue (sales order line value) per finished product, orders placed by asof."""
    asof = to_date(asof)
    names = {_g(p, "uid"): _g(p, "Name") for p in products}
    placed = {_g(o, "uid"): to_date(_g(o, "orderPlacedDate")) for o in sales_orders}
    rev = defaultdict(float)
    units = defaultdict(float)
    for line in sales_lines:
        d = placed.get(_g(line, "salesOrderId"))
        if d is None or d > asof:
            continue
        rev[_g(line, "ProductId")] += to_number(_g(line, "Value"))
        units[_g(line, "ProductId")] += to_number(_g(line, "Quantity"))
    rows = [{"productId": k, "name": names.get(k, k), "revenue": round(v, 2), "units": units[k]}
            for k, v in rev.items()]
    rows.sort(key=lambda r: -r["revenue"])
    return {"total": round(sum(rev.values()), 2), "products": rows}


# ---------------------------------------------------------------- the board
def monday_board(data, asof=SNAPSHOT, humidity=None):
    """data: the dict csvdata.load() or scdata.load() returns."""
    suppliers = supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                   data["supplyShipmentLines"], data["purchaseOrders"], asof)
    cards = scorecard.scorecards(data["suppliers"], data["supplyShipments"],
                                 data["supplyShipmentLines"], data["purchaseOrders"],
                                 data["purchaseOrderLines"], asof)
    by_id = {c["supplierId"]: c for c in cards}
    for s in suppliers:
        c = by_id.get(s["supplierId"], {})
        s.update(score=c.get("score"), standing=c.get("standing"), advice=c.get("advice"),
                 periods=c.get("periods", []))
    expiring = expiring_inventory(data["productInventory"], data["products"], asof)
    expiring["bands"] = lots.expiry_bands(data["productInventory"], asof)
    writeoff = lots.write_off(data["productInventory"], data["products"], asof)
    late = late_sales_orders(data["salesOrders"], asof)
    revenue = revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"], asof)
    week = packweek.week_check(data, asof)
    parts = sorted({_g(r, "ProductId") for r in data["productInventory"]})
    names = {_g(p, "uid"): _g(p, "Name") for p in data["products"]}
    pick = []
    for item in parts:
        res = lots.next_lot(data["productInventory"], item, asof)
        pick.append({"productId": item, "name": names.get(item, item), "lot": res["lot"],
                     "skipped": len(res["skipped"])})

    actions = []
    for r in week["short"][:3]:
        cover = r["cover"][0] if r["cover"] else None
        tail = (f"; chase {cover['supplier']} PO due {cover['requestedDeliveryDate']}" if cover
                else "; no open PO covers it, order now")
        actions.append(f"Short {r['shortfall']:.0f} x {r['name']} for store orders shipping within "
                       f"{week['days']} days (need {r['need']:.0f}, shippable {r['shippable']:.0f}){tail}.")
    for s in suppliers:
        if s["standing"] in ("Very poor", "Poor", "Average") and s["openPOsDueSoon"]:
            actions.append(
                f"Call {s['name']} ({s['standing']}, score {s['score']}): on time {s['onTimePct']}% of "
                f"{s['delivered']} deliveries, {s['openPOsDueSoon']} open PO(s) due within 7 days not yet shipped.")
    if writeoff:
        actions.append(f"Pull {expiring['unitsExpired']:.0f} expired units in {len(writeoff)} lots off the shelf "
                       f"({expiring['pctExpired']}% of stock on hand).")
    if expiring["unitsExpiring"]:
        top = ", ".join(i["name"] for i in expiring["items"][:3] if i["expiring"])
        actions.append(f"{expiring['unitsExpiring']:.0f} units expire within "
                       f"{expiring['windowDays']} days ({expiring['pctExpiring']}%) and cannot go to stores; "
                       f"mark down or use locally: {top}.")
    if late["count"]:
        actions.append(f"{late['count']} store orders are past their committed ship date "
                       f"(${late['value']:,.2f}).")
    if humidity and humidity.get("spells"):
        sp = humidity["spells"][0]
        actions.append(f"Damp air: outdoor humidity >= {humidity['threshold']}% from "
                       f"{sp['start']} to {sp['end']} (peak {sp['peak']}%). Check the draftier "
                       f"parts of the warehouse and cover the cookies.")
    return {"asof": to_date(asof).isoformat(), "actions": actions, "suppliers": suppliers,
            "expiring": expiring, "writeOff": writeoff, "lateSalesOrders": late, "revenue": revenue,
            "week": week, "nextLots": pick, "humidity": humidity}

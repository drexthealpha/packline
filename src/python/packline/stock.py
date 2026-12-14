"""Stock: lots that expire, the mark-down and its next step, what is still to come of an item."""
from collections import defaultdict

from . import lots, packweek, plain
from .dates import to_date, to_number
from .common import NEXT_STEP, SHIP_WINDOW_DAYS, SNAPSHOT, _g, ship_ref


def next_lot(inventory, product_id, asof=SNAPSHOT, min_days=SHIP_WINDOW_DAYS, location=None):
    """The in-stock lot of `product_id` that expires next and can still ship (see lots.py).
    Boundary: a lot expiring exactly on asof + min_days is "within the next 3 weeks" and is
    skipped (asked of the organisers on 5 Dec, unanswered; change with min_days)."""
    return lots.next_lot(inventory, product_id, asof, min_days, location)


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
        why += (f" Baskets packed this week ship within 7 days and need a week on the shelf, so lots with over "
                f"{b['minDays']} days left still go in: {plain.num(b['units'])} units ({plain.money0(b['value'])}) "
                f"of {plain.count(len(b['parts']), 'item')}.")
    return text, why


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

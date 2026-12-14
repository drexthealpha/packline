"""Supplier scorecard: weighted criteria per weekly period, recent weeks count more,
and a standing that tells Sam what to do with the supplier.

Criteria (weights must add up to 100):
  onTime        delivered shipments that arrived on or before the PO requested date,
                as a share of delivered shipments in the period
  onTimeInFull  quantity delivered on or before the PO requested date, as a share of the
                quantity ordered on PO lines due in the period that have had any delivery
Period weight: week n back from the as-of date (n = 0 is the latest) weighs
max(0, min(1, (12 - n) / 12)), so a week stops counting after twelve weeks.
Score = 100 * sum(weight * period score) / sum(weight * 100).
"""
from collections import defaultdict
from datetime import timedelta

from .dates import to_date, to_number

CRITERIA = {"onTime": 50, "onTimeInFull": 50}
HORIZON_WEEKS = 12
# (lower bound, standing, what Sam does). Bands cover 0-100 with no gaps; the top band
# includes 100. They sit on the same lines as the on-time colours on the screens (red
# under 80, amber 80-90, green 90 and over), so a supplier Sam must call never reads as
# fine next to a red figure.
STANDINGS = [
    (0, "Very poor", "Call now; move open POs to another supplier where you can."),
    (60, "Poor", "Call before the next PO; ask for firm ship dates."),
    (80, "Watch", "Chase open POs due within 7 days."),
    (90, "Reliable", "No action."),
]
RULE = ("Standing comes from the lower of the score (on time and in full, recent weeks first) and on time against "
        "the PO date: under 60 Very poor, 60 to 80 Poor (red), 80 to 90 Watch (amber), 90 or more Reliable (green). "
        "Overdue counts from the same PO date, for shipments not in yet, so any standing can have overdue shipments.")


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def validate(criteria=CRITERIA, standings=STANDINGS):
    if round(sum(criteria.values()), 2) != 100:
        raise ValueError("criteria weights must add up to 100")
    bounds = [s[0] for s in standings]
    if bounds[0] != 0 or bounds != sorted(bounds) or len(set(bounds)) != len(bounds):
        raise ValueError("standings must start at 0 and rise without overlaps")


def period_weight(n, horizon=HORIZON_WEEKS):
    return max(0.0, min(1.0, (horizon - n) / horizon))


def standing(score, standings=STANDINGS):
    current = standings[0]
    for band in standings:
        if score >= band[0]:
            current = band
    return {"standing": current[1], "advice": current[2]}


def standing_of(score, on_time_pct, standings=STANDINGS):
    """The standing Sam reads next to the on-time figure: from the lower of the two, so the
    word and the figure's colour come from the same bands (a supplier at 89.5% on time is
    Watch, amber, even with a score over 90)."""
    basis = [v for v in (score, on_time_pct) if v is not None]
    if not basis:
        return {"standing": "No data", "advice": ""}
    return standing(min(basis), standings)


def _week(day, asof):
    return (asof - day).days // 7


def scorecards(suppliers, shipments, shipment_lines, purchase_orders, po_lines, asof,
               criteria=CRITERIA):
    validate(criteria)
    asof = to_date(asof)
    names = {_get(s, "uid"): _get(s, "Name") for s in suppliers}
    po = {_get(p, "uid"): p for p in purchase_orders}
    po_line = {_get(l, "uid"): l for l in po_lines}
    ship = {_get(s, "uid"): s for s in shipments}

    # Requested date of each shipment = earliest requested date of the POs it carries.
    ship_req = {}
    for line in shipment_lines:
        p = po.get(_get(line, "purchaseOrderId"))
        d = to_date(_get(p, "requestedDeliveryDate")) if p else None
        sid = _get(line, "supplyShipmentId")
        if d and (sid not in ship_req or d < ship_req[sid]):
            ship_req[sid] = d

    # weeks[supplier][n] = counters
    weeks = defaultdict(lambda: defaultdict(lambda: {"shipments": 0, "onTime": 0,
                                                     "ordered": 0.0, "onTimeQty": 0.0}))
    for s in shipments:
        delivered = to_date(_get(s, "deliveredDateTime"))
        if not delivered or delivered > asof:
            continue
        req = ship_req.get(_get(s, "uid"))
        c = weeks[_get(s, "SupplierId")][_week(delivered, asof)]
        c["shipments"] += 1
        if req is None or delivered <= req:
            c["onTime"] += 1

    # Quantity on time per PO line, from the shipment lines delivered by asof.
    received = defaultdict(float)
    on_time = defaultdict(float)
    for line in shipment_lines:
        s = ship.get(_get(line, "supplyShipmentId"))
        delivered = to_date(_get(s, "deliveredDateTime")) if s else None
        if not delivered or delivered > asof:
            continue
        lid = _get(line, "purchaseOrderLineId")
        qty = to_number(_get(line, "quantityShipped"))
        received[lid] += qty
        p = po.get(_get(line, "purchaseOrderId"))
        req = to_date(_get(p, "requestedDeliveryDate")) if p else None
        if req is None or delivered <= req:
            on_time[lid] += qty
    for lid, got in received.items():
        line = po_line.get(lid)
        p = po.get(_get(line, "purchaseOrderId")) if line else None
        if not p or got <= 0:
            continue
        req = to_date(_get(p, "requestedDeliveryDate"))
        if not req or req > asof:
            continue
        c = weeks[_get(p, "SupplierId")][_week(req, asof)]
        c["ordered"] += to_number(_get(line, "Quantity"))
        c["onTimeQty"] += min(on_time[lid], to_number(_get(line, "Quantity")))

    out = []
    for sid in sorted(set(names) | set(weeks)):
        periods, num, den = [], 0.0, 0.0
        for n in sorted(weeks[sid]):
            c = weeks[sid][n]
            scores = {
                "onTime": 100.0 * c["onTime"] / c["shipments"] if c["shipments"] else None,
                "onTimeInFull": 100.0 * c["onTimeQty"] / c["ordered"] if c["ordered"] else None,
            }
            used = {k: v for k, v in scores.items() if v is not None}
            if not used:
                continue
            weight_sum = sum(criteria[k] for k in used)
            total = sum(criteria[k] * v for k, v in used.items()) / weight_sum
            w = period_weight(n)
            num += w * total
            den += w * 100.0
            periods.append({"week": n, "weight": round(w, 3), "score": round(total, 1),
                            **{k: (round(v, 1) if v is not None else None) for k, v in scores.items()},
                            "shipments": c["shipments"]})
        score = round(100.0 * num / den, 1) if den else None
        card = {"supplierId": sid, "name": names.get(sid, sid), "score": score, "periods": periods}
        card.update(standing(score) if score is not None else {"standing": "No data", "advice": ""})
        out.append(card)
    out.sort(key=lambda c: (c["score"] is None, c["score"] or 0))
    return out

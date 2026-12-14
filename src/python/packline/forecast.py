"""How late each open purchase order is likely to arrive, from its supplier's own record.

No model: a count anyone can redo. For each supplier, its last LOOKBACK deliveries (by the day
they arrived, up to asof), each judged against the PO's requested date as the on-time KPI is:
  chance late   the share of them that came after that date
  days late     how many days late those late ones were, on average
An open PO not due yet is expected that chance x days late; one already overdue is late for
sure, by its days overdue or the supplier's usual days late, whichever is more. A supplier with
fewer than MIN_DELIVERIES deliveries gets no forecast.
"""
from collections import defaultdict
from datetime import timedelta

from . import plain
from .dates import to_date

LOOKBACK = 20
MIN_DELIVERIES = 5


def _whole(x):
    """Rounded half up, as a person rounds (and as SQL does in the in-IRIS test)."""
    return int(x + 0.5)


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def records(data, asof, lookback=LOOKBACK):
    """Per supplier, its last `lookback` deliveries by asof, latest first: [(delivered, days late)],
    days late against the earliest requested date of the POs on the shipment (0 when on time)."""
    asof = to_date(asof)
    po_date = {_get(p, "uid"): to_date(_get(p, "requestedDeliveryDate")) for p in data["purchaseOrders"]}
    requested = defaultdict(list)
    for line in data["supplyShipmentLines"]:
        d = po_date.get(_get(line, "purchaseOrderId"))
        if d:
            requested[_get(line, "supplyShipmentId")].append(d)
    out = defaultdict(list)
    for s in data["supplyShipments"]:
        got = to_date(_get(s, "deliveredDateTime"))
        if not got or got > asof:
            continue
        reqs = requested.get(_get(s, "uid"))
        req = min(reqs) if reqs else to_date(_get(s, "requestedTimeOfArrival"))
        out[_get(s, "SupplierId")].append((got, max(0, (got - req).days) if req else 0, _get(s, "uid")))
    return {sid: [(g, late) for g, late, _ in sorted(rows, key=lambda r: (r[0], r[2]), reverse=True)[:lookback]]
            for sid, rows in out.items()}


def supplier_forecast(rows):
    """{"deliveries", "late", "chanceLate" (%), "daysWhenLate", "text"} from records(), or None."""
    if len(rows) < MIN_DELIVERIES:
        return None
    late = [d for _, d in rows if d > 0]
    chance = _whole(100 * len(late) / len(rows))
    days = round(sum(late) / len(late), 1) if late else 0.0
    text = (f"Last {len(rows)} deliveries: {len(late)} late ({chance}%)"
            + (f", by {plain.num(days, 1)} days on average." if late else "."))
    return {"deliveries": len(rows), "late": len(late), "chanceLate": chance, "daysWhenLate": days, "text": text}


def po_forecast(po, f, asof):
    """One open PO (board.owed_pos) with its supplier's forecast: {"chanceLate", "daysLate",
    "arrive"} (arrive: the requested date plus the days late expected), or None."""
    due = to_date(po.get("requestedDeliveryDate"))
    if not f or not due:
        return None
    overdue = po.get("daysOverdue") or 0
    if overdue:
        chance, days = 100, max(overdue, _whole(f["daysWhenLate"]))
    else:
        chance, days = f["chanceLate"], _whole(f["chanceLate"] / 100 * f["daysWhenLate"])
    return {"chanceLate": chance, "daysLate": days, "arrive": (due + timedelta(days=days)).isoformat()}


def summary(open_pos, f):
    """The supplier sheet's one line: its record, then what that means for the POs it owes."""
    if not f:
        return None
    pos = [p for p in open_pos if p.get("forecast")]
    if not pos:
        return f["text"]
    avg = _whole(sum(p["forecast"]["daysLate"] for p in pos) / len(pos))
    owed = plain.count(len(pos), "open PO")
    return f["text"] + (f" Expect its {owed} on time." if not avg else f" Expect its {owed} about {plain.count(avg, 'day')} late.")

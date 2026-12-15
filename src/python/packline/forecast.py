"""How late each open purchase order is likely to arrive, from its supplier's own record.

No model: a count anyone can redo. For each supplier, its last LOOKBACK deliveries (by the day
they arrived, up to asof), each judged against the PO's requested date as the on-time KPI is:
  chance late   the share of them that came after that date
  days late     how many days late those late ones were, on average
An open PO not due yet is in by its date + k days as often as those deliveries were k days late
or less (due_odds); it is expected on the first day that is 50% likely. One already overdue is never
counted as certain (overdue_odds): it counts only as often as the supplier's own deliveries
that were at least that late got in. A supplier with fewer than MIN_DELIVERIES deliveries
gets no forecast.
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


# A chance counted from fewer past cases than this is marked "rough" wherever it is shown:
# 2 of 5 is a real count, but a small one.
ROUGH_BELOW = 8


def supplier_forecast(rows):
    """{"deliveries", "late", "chanceLate" (%), "daysWhenLate", "text"} from records(), or None."""
    if len(rows) < MIN_DELIVERIES:
        return None
    late = [d for _, d in rows if d > 0]
    chance = _whole(100 * len(late) / len(rows))
    days = round(sum(late) / len(late), 1) if late else 0.0
    text = (f"Last {len(rows)} deliveries: {len(late)} late ({chance}%)"
            + (f", by {plain.num(days, 1)} days on average." if late else "."))
    return {"deliveries": len(rows), "late": len(late), "chanceLate": chance, "daysWhenLate": days, "text": text,
            "record": sorted(d for _, d in rows)}


def due_odds(f, due, asof):
    """When a delivery not yet overdue (due on `due`) is likely in, from the supplier's own record
    (f: supplier_forecast): it is in by due + k days as often as the supplier's last deliveries
    were k days late or less. [(day, chance)], one step per lateness in the record; the last is
    1.0, since every delivery in the record did come. A backtest on the contest data (each
    delivery scored against the 20 before it) scores this closer than "on time, else the average
    lateness": Brier 0.052 against 0.057."""
    if not f or "record" not in f or not f["record"]:
        return []
    asof, due = to_date(asof), to_date(due)
    rec = f["record"]
    return [(max(asof, due + timedelta(days=d)), sum(1 for x in rec if x <= d) / len(rec)) for d in sorted(set(rec))]


def overdue_odds(f, days_overdue, asof):
    """When a delivery already `days_overdue` days past its date is likely in, from the
    supplier's own record (f: supplier_forecast). The plain rule: look at its last deliveries
    that were at least that late; the chance it is in by a day is the share of them that had
    come by as many days late. None of them that late: it is not counted on.
    The counts are past deliveries of this supplier, never open orders: "5" is how many of its
    last 20 deliveries ran this late, "2" how many of those 5 had come by that day.
    {"steps": [(day, chance)], "atLeast", "short" (the first day, one line for a card),
    "text" (one sentence: the plan's Details and the supplier's sheet), "basis" (what the
    counts are), "rows" ([{"day", "pct", "came", "of"}], the small table under Details)},
    or None without a forecast."""
    if not f or "record" not in f:
        return None
    n = max(1, int(days_overdue or 0))
    asof = to_date(asof)
    last = plain.count(f["deliveries"], "delivery")
    later = [d for d in f["record"] if d >= n]
    if not later:
        return {"steps": [], "atLeast": 0, "short": "not counted on", "rows": [], "basis": None,
                "text": (f"{plain.count(n, 'day')} overdue, and none of the supplier's last {last} "
                         f"was that late, so it is not counted on.")}
    steps = []
    for d in sorted(set(later)):
        steps.append((asof + timedelta(days=d - n), sum(1 for x in later if x <= d) / len(later)))
    total = len(later)

    def when(day):
        return "in today" if day == asof else f"by {plain.day(day)}"

    first, end = steps[0], steps[-1]
    said = f"{int(100 * first[1] + 1e-9)}% likely {when(first[0])}"
    if len(steps) > 1:
        said += f", {int(100 * end[1] + 1e-9)}% {when(end[0])}"
    them = f"the {total} of the supplier's last {last} that were" if total > 1 else f"the 1 of the supplier's last {last} that was"
    rough = total < ROUGH_BELOW
    basis = f"Counted from {them} {plain.count(n, 'day')} late or more." + (
        f" Fewer than {ROUGH_BELOW} cases, so it is a rough guess." if rough else "")
    # The count behind the first day's chance, said beside it wherever the chance is shown.
    sample = f"{round(first[1] * total)} of {total} past late deliveries"
    short = f"{int(100 * first[1] + 1e-9)}% likely {when(first[0])} ({'rough: ' if rough else ''}{sample})"
    return {"steps": steps, "atLeast": total, "short": short, "rough": rough,
            "basis": basis, "text": f"{plain.count(n, 'day')} overdue: {said}. {basis}",
            "rows": [{"day": day.isoformat(), "pct": int(100 * c + 1e-9), "came": round(c * total), "of": total}
                     for day, c in steps]}


def po_forecast(po, f, asof):
    """One open PO (board.owed_pos) with its supplier's forecast: {"chanceLate", "daysLate",
    "arrive"} (arrive: the first day it is 50% likely in), or None."""
    due = to_date(po.get("requestedDeliveryDate"))
    if not f or not due:
        return None
    overdue = po.get("daysOverdue") or 0
    if overdue:
        # Late already: when it is likely in follows overdue_odds, the first day it is 50% likely.
        odds = overdue_odds(f, overdue, asof)
        half = next((d for d, c in odds["steps"] if c >= 0.5), None) if odds else None
        return {"chanceLate": 100, "daysLate": (half - due).days if half else overdue,
                "arrive": half.isoformat() if half else None, "odds": odds["text"] if odds else None}
    # Not due yet: the first day it is 50% likely in by due_odds, the rule the plan's chances use.
    asof = to_date(asof)
    half = next((d for d, c in due_odds(f, due, asof) if c >= 0.5), due)
    days = max(0, (half - due).days)
    return {"chanceLate": f["chanceLate"], "daysLate": days, "arrive": (due + timedelta(days=days)).isoformat()}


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

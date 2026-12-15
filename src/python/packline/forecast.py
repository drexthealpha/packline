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

Few cases make a share jumpy: 2 of 5 is 40%, but 3 of 5 would be 60%. So each supplier's
counts are evened out with the same counts over every supplier's last LOOKBACK deliveries, as
if that all-supplier record added `weight` deliveries to the supplier's own (pool()). The weight
is worked out from the data: the more the suppliers' late rates differ beyond what chance
explains, the less the all-supplier record counts (the method of moments for a beta-binomial:
weight = p(1 - p) / spread - 1). A supplier with many cases keeps close to its own record; one
with 5 moves toward the others. Each chance also carries the range it could be in (between the
10% and 90% points of the beta distribution of those evened-out counts). Backtest on the
contest data (backtest(), every delivery scored against the 20 its supplier made before its
day): see tests/test_forecast.py for the scores, own counts against evened-out counts.
"""
import math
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


# Fewer past cases than this are said to be few wherever a chance is shown: 2 of 5 is a real
# count, but a small one, so it leans on the all-supplier record (pool) and says so.
ROUGH_BELOW = 8


def pool(recs, min_deliveries=MIN_DELIVERIES):
    """The all-supplier record the suppliers' own counts are evened out with, and its weight:
    {"record": sorted days late of every supplier's last deliveries (records()), "weight"}.
    weight, in deliveries, by the method of moments for a beta-binomial: the suppliers' late
    rates spread by var (sample variance); chance alone would spread them by p(1 - p)/n; the
    rest is how much they really differ, spread = var - p(1 - p)/n, and weight = p(1 - p) /
    spread - 1. Suppliers no different from chance get the weight of the whole record."""
    own = [[d for _, d in rows] for rows in recs.values() if len(rows) >= min_deliveries]
    every = sorted(d for r in own for d in r)
    if len(own) < 2 or not every:
        return {"record": every, "weight": 0.0}
    rates = [sum(1 for d in r if d > 0) / len(r) for r in own]
    p = sum(1 for d in every if d > 0) / len(every)
    mean = sum(rates) / len(rates)
    var = sum((x - mean) ** 2 for x in rates) / (len(rates) - 1)
    spread = var - sum(p * (1 - p) / len(r) for r in own) / len(own)
    if p in (0, 1) or spread <= 0:
        return {"record": every, "weight": float(len(every))}
    return {"record": every, "weight": round(max(0.0, p * (1 - p) / spread - 1), 2)}


def forecasts(data, asof, lookback=LOOKBACK):
    """{supplierId: supplier_forecast} for every supplier with deliveries by asof, each evened
    out with the all-supplier record (pool)."""
    recs = records(data, asof, lookback)
    shared = pool(recs)
    return {sid: supplier_forecast(rows, shared) for sid, rows in recs.items()}


def supplier_forecast(rows, shared=None):
    """{"deliveries", "late", "chanceLate" (%), "daysWhenLate", "text", "record", "pool"} from
    records(), or None. pool: the all-supplier record (pool()) its chances are evened out with."""
    if len(rows) < MIN_DELIVERIES:
        return None
    late = [d for _, d in rows if d > 0]
    chance = _whole(100 * len(late) / len(rows))
    days = round(sum(late) / len(late), 1) if late else 0.0
    text = (f"Last {len(rows)} deliveries: {len(late)} late ({chance}%)"
            + (f", by {plain.num(days, 1)} days on average." if late else "."))
    out = {"deliveries": len(rows), "late": len(late), "chanceLate": chance, "daysWhenLate": days, "text": text,
           "record": sorted(d for _, d in rows)}
    if shared and shared.get("record") and shared.get("weight"):
        out["pool"] = shared
    return out


def evened(hits, n, all_hits, all_n, weight):
    """hits of n, evened out with all_hits of all_n added at `weight` deliveries: the chance, and
    the beta distribution's two counts (a, b) for its range."""
    q = all_hits / all_n if all_n else 0.0
    a, b = hits + weight * q, (n - hits) + weight * (1 - q)
    return (a / (a + b) if a + b else 0.0), a, b


def _betacf(a, b, x):
    """The continued fraction of the regularized incomplete beta function (modified Lentz)."""
    tiny, c, d = 1e-300, 1.0, 1.0 - (a + b) * x / (a + 1)
    d = 1 / (d if abs(d) > tiny else tiny)
    h = d
    for m in range(1, 300):
        for num in (m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m)),
                    -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))):
            d = 1 + num * d
            d = 1 / (d if abs(d) > tiny else tiny)
            c = 1 + num / c
            c = c if abs(c) > tiny else tiny
            h *= d * c
        if abs(d * c - 1) < 1e-12:
            break
    return h


def beta_cdf(x, a, b):
    """P(X <= x) for X ~ Beta(a, b), a and b > 0."""
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    front = math.exp(math.lgamma(a + b) - math.lgamma(a) - math.lgamma(b) + a * math.log(x) + b * math.log(1 - x))
    if x < (a + 1) / (a + b + 2):
        return front * _betacf(a, b, x) / a
    return 1 - front * _betacf(b, a, 1 - x) / b


def beta_point(p, a, b):
    """The x with P(X <= x) = p for X ~ Beta(a, b) (by halving the interval)."""
    lo, hi = 0.0, 1.0
    for _ in range(60):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if beta_cdf(mid, a, b) < p else (lo, mid)
    return (lo + hi) / 2


RANGE = (0.10, 0.90)   # a chance "could be" between its 10% and 90% points


def chance_range(a, b):
    """(low, high) whole percent a chance could be in, or None when a or b is 0 (certain)."""
    if a <= 0 or b <= 0:
        return None
    return int(100 * beta_point(RANGE[0], a, b) + 1e-9), int(100 * beta_point(RANGE[1], a, b) + 0.999999)


def due_odds(f, due, asof):
    """When a delivery not yet overdue (due on `due`) is likely in, from the supplier's own record
    (f: supplier_forecast): it is in by due + k days as often as the supplier's last deliveries
    were k days late or less, evened out with the all-supplier record (f["pool"], see pool()).
    [(day, chance)], one step per lateness in either record; the last is 1.0, since every
    delivery in the records did come. A forecast without a pool counts the supplier's own only."""
    if not f or "record" not in f or not f["record"]:
        return []
    asof, due = to_date(asof), to_date(due)
    rec, pl = f["record"], f.get("pool") or {}
    every, w = pl.get("record") or [], pl.get("weight") or 0.0
    out = []
    for d in sorted(set(rec) | set(every)):
        c = evened(sum(1 for x in rec if x <= d), len(rec), sum(1 for x in every if x <= d), len(every), w)[0]
        out.append((max(asof, due + timedelta(days=d)), c))
    return out


def overdue_odds(f, days_overdue, asof):
    """When a delivery already `days_overdue` days past its date is likely in, from the
    supplier's own record (f: supplier_forecast). The plain rule: look at its last deliveries
    that were at least that late; the chance it is in by a day is the share of them that had
    come by as many days late. Few such cases are evened out with all suppliers' deliveries that
    were as late (f["pool"], see pool()), and each chance carries the range it could be in
    (chance_range). None that late, the supplier's or anyone's: it is not counted on.
    The counts are past deliveries, never open orders: "5" is how many of the supplier's last
    20 deliveries ran this late, "2" how many of those 5 had come by that day.
    {"steps": [(day, chance)], "atLeast", "short" (the first day, one line for a card),
    "text" (one sentence: the plan's Details and the supplier's sheet), "basis" (what the
    counts are), "rows" ([{"day", "pct", "low", "high", "came", "of"}], the small table under
    Details)}, or None without a forecast."""
    if not f or "record" not in f:
        return None
    n = max(1, int(days_overdue or 0))
    asof = to_date(asof)
    last = plain.count(f["deliveries"], "delivery")
    pl = f.get("pool") or {}
    w = pl.get("weight") or 0.0
    later = [d for d in f["record"] if d >= n]
    others = [d for d in (pl.get("record") or []) if d >= n] if w else []
    if not later and not others:
        return {"steps": [], "atLeast": 0, "short": "not counted on", "rows": [], "basis": None,
                "text": (f"{plain.count(n, 'day')} overdue, and none of the supplier's last {last} "
                         f"was that late, so it is not counted on.")}
    steps, rows = [], []
    for d in sorted(set(later) | set(others)):
        came = sum(1 for x in later if x <= d)
        c, a, b = evened(came, len(later), sum(1 for x in others if x <= d), len(others), w)
        day = asof + timedelta(days=d - n)
        rng = chance_range(a, b)
        steps.append((day, c))
        rows.append({"day": day.isoformat(), "pct": int(100 * c + 1e-9), "low": rng[0] if rng else None,
                     "high": rng[1] if rng else None, "came": came, "of": len(later)})
    total = len(later)

    def when(day):
        return "in today" if day == asof else f"by {plain.day(day)}"

    # The day to plan on: the first one it is more likely in than not (as po_forecast).
    i = next((i for i, (_, c) in enumerate(steps) if c >= 0.5), len(steps) - 1)
    key, end = steps[i], steps[-1]
    said = f"{int(100 * key[1] + 1e-9)}% likely {when(key[0])}"
    if i < len(steps) - 1:
        said += f", {int(100 * end[1] + 1e-9)}% {when(end[0])}"
    rough = total < ROUGH_BELOW
    late = plain.count(n, 'day')
    if not total:
        basis = (f"None of the supplier's last {last} was {late} late or more, so it is counted from all "
                 f"suppliers' deliveries that late.")
    else:
        them = f"the {total} of the supplier's last {last} that were" if total > 1 else f"the 1 of the supplier's last {last} that was"
        basis = f"Counted from {them} {late} late or more" + (
            f", evened out with all suppliers' deliveries that late, as {plain.count(total, 'case')} {'is' if total == 1 else 'are'} few." if rough and others
            else ", and all suppliers' deliveries that late." if others else ".")
    lo, hi = rows[i]["low"], rows[i]["high"]
    could = f" (could be {lo} to {hi}%)" if lo is not None and hi is not None and hi - lo >= 2 else ""
    short = f"{int(100 * key[1] + 1e-9)}% likely {when(key[0])}{could}"
    said = said.replace(f"{when(key[0])}", f"{when(key[0])}{could}", 1)
    return {"steps": steps, "atLeast": total, "short": short, "rough": rough,
            "basis": basis, "text": f"{late} overdue: {said}. {basis}", "rows": rows}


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


def backtest(data, asof, lookback=LOOKBACK):
    """How well the chances would have done on the deliveries by asof: each delivery is scored
    against the `lookback` its supplier made before its day (at least MIN_DELIVERIES), with the
    pool of every supplier's deliveries before that day. Two Brier scores (the mean squared gap
    between a chance and what happened, 0 is perfect), for the supplier's own counts and for the
    evened-out ones: "due", the chance of being in by due + k days, k from 0 to the most days
    late in the data; "overdue", for a delivery that ran n or more days late, the chance of
    being in by n + j days, as overdue_odds gives it at n days overdue.
    {"due": {"own", "evened", "n"}, "overdue": {"own", "evened", "n"}}"""
    every = records(data, asof, lookback=10 ** 9)
    seq = {sid: list(reversed(rows)) for sid, rows in every.items()}      # oldest first
    top = max((d for rows in seq.values() for _, d in rows), default=0)
    sums = {"due": [0.0, 0.0, 0], "overdue": [0.0, 0.0, 0]}
    pools = {}
    for rows in seq.values():
        for i, (day, late) in enumerate(rows):
            prior = [r for r in rows[:i] if r[0] < day][-lookback:]
            if len(prior) < MIN_DELIVERIES:
                continue
            if day not in pools:
                pools[day] = pool({sid: [r for r in rs if r[0] < day][-lookback:] for sid, rs in seq.items()})
            pl = pools[day]
            own = supplier_forecast(prior)
            both = dict(own, pool=pl) if pl.get("weight") else own
            for k in range(top + 1):
                hit = 1.0 if late <= k else 0.0
                for j, f in enumerate((own, both)):
                    rec = f["record"]
                    shared = f.get("pool") or {}
                    c = evened(sum(1 for x in rec if x <= k), len(rec),
                               sum(1 for x in shared.get("record", []) if x <= k), len(shared.get("record", [])),
                               shared.get("weight") or 0.0)[0]
                    sums["due"][j] += (c - hit) ** 2
                sums["due"][2] += 1
            for n in range(1, late + 1):
                odds = [overdue_odds(f, n, day) for f in (own, both)]
                for d in range(n, top + 1):
                    hit = 1.0 if late <= d else 0.0
                    for j, o in enumerate(odds):
                        c = 0.0
                        for when, p in o["steps"]:
                            if (when - day).days <= d - n:
                                c = p
                        sums["overdue"][j] += (c - hit) ** 2
                    sums["overdue"][2] += 1
    return {k: {"own": round(v[0] / v[2], 4) if v[2] else None, "evened": round(v[1] / v[2], 4) if v[2] else None, "n": v[2]}
            for k, v in sums.items()}

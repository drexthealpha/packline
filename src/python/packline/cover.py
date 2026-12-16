"""What to do about a part short on the shelf: a substitute, a date, or an order.

Small decision maths, every step one Sam could redo:
  1 substitute  a BOM row marked as an alternate for the part, with stock that can ship
                (none in the contest data: every BOM row is a primary part)
  2 when        each arrival due by the end of the week counts as its supplier's own record says
                (forecast.due_odds): an arrival due on day d is in by d + k as often as the
                supplier's last 20 deliveries were k days late or less. One already N days
                overdue is never sure (forecast.overdue_odds): of
                the supplier's last 20 deliveries, take those N or more days late; it is in by
                N + k days late as often as they were, and not counted on if none was that late.
                A date the supplier gave on a call (saved in SCO) replaces the PO or carrier date.
                Adding up every way the arrivals can go gives, for each day, the chance that what
                has come by then covers the gap. The first day that chance reaches SURE % is the
                date to tell the waiting stores.
  3 order       the units you can count on (SURE % chance) by the end of the week; if they fall
                short of the gap, order the rest from the supplier most likely to deliver it by
                then: its median lead time for this part, then its lateness record.
"""
from datetime import timedelta

from . import forecast
from .common import po_name
from .dates import to_date

SURE = 90          # percent: "9 times in 10"
MIN_DELIVERIES = 5  # deliveries of the part before a supplier's lead time for it is trusted


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def arrival_chances(r, f, asof):
    """For one arrival (packweek.incoming_supply row) and its supplier's forecast: [(day, chance
    in by that day)], at most two steps. No forecast: not counted on."""
    due = to_date(r["date"])
    if not f or not due:
        return []
    if r.get("overdue"):
        # Never certain: as often as the supplier's own deliveries that were this late got in.
        return list(forecast.overdue_odds(f, r.get("daysOverdue"), asof)["steps"])
    return forecast.due_odds(f, due, asof)


def pct(p):
    """A chance as whole percent, rounded down (0.91 is 91, not 90 by a float's last bit)."""
    return int(100 * p + 1e-9)


def chance_at(day, steps):
    p = 0.0
    for d, c in steps:
        if d <= day:
            p = c
    return p


def covered(arrivals, gap, day):
    """[P(units in by `day` >= x) for x = 0..gap]: the arrivals as independent tries, each
    bringing its quantity with its chance (arrival_chances), totals capped at the gap."""
    gap = int(round(gap))
    dist = [1.0] + [0.0] * gap
    for qty, steps in arrivals:
        p = chance_at(day, steps)
        if p <= 0:
            continue
        q = int(round(qty))
        new = [0.0] * (gap + 1)
        for got, w in enumerate(dist):
            if w:
                new[got] += w * (1 - p)
                new[min(gap, got + q)] += w * p
        dist = new
    tail, out = 0.0, [0.0] * (gap + 1)
    for x in range(gap, -1, -1):
        tail += dist[x]
        out[x] = tail
    return out


def substitutes(part, bom, stock):
    """BOM rows that name an alternate for `part` (isAlternate, substituteFor), with the units
    of it that can ship (stock: {part: shippable units})."""
    out = []
    for row in bom:
        alt = str(_get(row, "isAlternate") or "0").strip() in ("1", "YES", "Yes", "true")
        if alt and _get(row, "substituteFor") == part and stock.get(_get(row, "itemId"), 0) > 0:
            out.append({"productId": _get(row, "itemId"), "units": stock[_get(row, "itemId")]})
    return out


def plan(row, supply, forecasts, sources, sup_names, asof, by, bom=(), stock=None):
    """The recommendation for one short part (packweek.week_check row, gap > 0).
    supply: its arrivals (packweek.incoming_supply); forecasts: {supplierId: supplier_forecast};
    sources: packweek.part_sources; by: the last day of the week (date)."""
    asof, by = to_date(asof), to_date(by)
    gap = row["gap"]
    out = {"gap": gap, "sure": SURE, "today": asof.isoformat(), "by": by.isoformat(), "substitutes": substitutes(row["productId"], bom, stock or {})}
    # One shipment, or what a PO still has to ship, arrives as one: its lines are one try.
    one = {}
    for r in supply:
        if r.get("promised"):     # a date from a supplier call replaces the PO or carrier date
            late = max(0, (asof - to_date(r["promised"])).days)
            r = dict(r, date=r["promised"], overdue=late > 0, daysOverdue=late)
        if not r["date"] or to_date(r["date"]) > by:
            continue
        key = (r["kind"], r.get("shipmentId") or r["poId"])
        if key in one:
            one[key] = dict(one[key], quantity=one[key]["quantity"] + r["quantity"])
        else:
            one[key] = r
    arrivals, used = [], []
    for r in one.values():
        f = forecasts.get(r["supplierId"])
        steps = arrival_chances(r, f, asof)
        u = {"supplier": sup_names.get(r["supplierId"], r["supplierId"]), "supplierId": r["supplierId"],
             "quantity": r["quantity"], "date": r["date"], "kind": r["kind"], "poId": r.get("poId"),
             "shipmentId": r.get("shipmentId"), "carrier": r.get("carrier"), "tracking": r.get("tracking"),
             "ref": r.get("shipmentId") or r["poId"]}
        if r.get("overdue") and f:
            # The words the supplier's sheet shows for the same arrival (forecast.overdue_odds).
            o = forecast.overdue_odds(f, r["daysOverdue"], asof)
            u.update(daysOverdue=r["daysOverdue"], odds=o["text"], oddsShort=o["short"],
                     oddsBasis=o["basis"], oddsRows=o["rows"])
        if steps:
            arrivals.append((r["quantity"], steps))
            # An overdue one: the day to plan on, the first it is more likely in than not, as its
            # odds say (forecast.overdue_odds). One not due yet: its due date and that day's chance.
            key = next((st for st in steps if st[1] >= 0.5), steps[-1]) if r.get("overdue") else steps[0]
            used.append(dict(u, expected=key[0].isoformat(), chance=pct(key[1])))
        elif u.get("odds"):
            used.append(dict(u, expected=None, chance=0))     # overdue, not counted on: still named
    out["arrivals"] = used
    # The first day the arrivals cover the gap SURE times in 100, and the chance that day.
    out["inBy"], out["chance"] = None, 0
    day = asof
    while day <= by:
        p = covered(arrivals, gap, day)[int(round(gap))]
        if pct(p) >= SURE:
            out["inBy"], out["chance"] = day.isoformat(), pct(p)
            break
        day += timedelta(days=1)
    end = covered(arrivals, gap, by)
    out["chanceByEnd"] = pct(end[int(round(gap))])
    out["countOn"] = max(x for x in range(len(end)) if pct(end[x]) >= SURE)
    out["order"] = max(0, int(round(gap)) - out["countOn"])
    # Who would deliver an order placed today by the end of the week, most likely.
    best = None
    for (part, sid), s in sources.items():
        if part != row["productId"] or s["delivered"] < MIN_DELIVERIES or s["leadDays"] is None:
            continue
        f = forecasts.get(sid)
        if not f:
            continue
        due = asof + timedelta(days=s["leadDays"])
        p = chance_at(by, arrival_chances({"date": due.isoformat()}, f, asof))
        key = (-p, s["leadDays"], sid)
        if best is None or key < best[0]:
            best = (key, sid, s, f, due, p)
    if best:
        _, sid, s, f, due, p = best
        out["supplier"] = {"supplierId": sid, "name": sup_names.get(sid, sid), "leadDays": s["leadDays"],
                           "chanceLate": f["chanceLate"], "arrives": due.isoformat(), "chanceByEnd": pct(p)}
    return out


def when(p):
    """The one phrase for when a short part is likely in, used on every card, line and table:
    "93% likely in today, Fri 11 Dec" when the first day it is SURE % likely is the plan's own
    day, else "94% likely in by Sat 12 Dec". None when it is not that likely by the end of
    the week (then text() says what to order)."""
    from . import plain
    if not p.get("inBy"):
        return None
    if p["inBy"] == p.get("today"):
        return f"{p['chance']}% likely in today, {plain.day(p['inBy'])}"
    return f"{p['chance']}% likely in by {plain.day(p['inBy'])}"


def basis(p):
    """What the "likely in" chance counts, as a short list, so the plan's card agrees with the
    supplier sheets: a first line, then one line per arrival ("- 210 from Harvest Hollow Nut
    Co., due today"), each overdue one with its own odds in short (forecast.overdue_odds; the
    supplier's sheet gives them in full). None when nothing is likely in this week."""
    from . import plain
    if not p.get("inBy"):
        return None
    due = [a for a in p["arrivals"] if not a.get("odds") and a.get("expected") and a["expected"] <= p["inBy"]]
    late = [a for a in p["arrivals"] if a.get("odds")]
    if not due and not late:
        return None
    out = [f"That {p['chance']}% is for all the shipments on the way together; each counts by how late "
           f"its supplier's last 20 deliveries were:"]
    for a in due[:3]:
        out.append(f"- {plain.num(a['quantity'])} from {a['supplier']}, due "
                   f"{'today' if a['date'] == p['today'] else plain.day(a['date'])}")
    if len(due) > 3:
        out.append(f"- {plain.count(len(due) - 3, 'more arrival')}")
    for a in late[:2]:
        po = f" on the {po_name(a['poId'])}" if a.get("poId") else ""
        out.append(f"- {plain.num(a['quantity'])} from {a['supplier']}{po}, "
                   f"{plain.count(a['daysOverdue'], 'day')} overdue: this shipment alone is {a.get('oddsShort') or a['odds']}")
    return out


def odds_tables(p):
    """The overdue arrivals' chances by day, as small tables for the card's Details (the
    card's line says only the first day): [{"label", "basis", "rows"}], rows as
    forecast.overdue_odds gives them. The counts are the supplier's past deliveries."""
    from . import plain
    out = []
    for a in [a for a in p.get("arrivals") or () if a.get("oddsRows")][:2]:
        po = f" on the {po_name(a['poId'])}" if a.get("poId") else ""
        out.append({"label": f"{plain.num(a['quantity'])} from {a['supplier']}{po}, "
                             f"{plain.count(a['daysOverdue'], 'day')} overdue",
                    "basis": a["oddsBasis"], "rows": a["oddsRows"]})
    return out


def text(p):
    """The recommendation as one plain clause: "94% likely in by Sat 12 Dec, so
    no extra order" or "only 40 are 90% likely by Fri 18 Dec: order 64 from ...". A substitute
    comes first."""
    from . import plain
    out = ""
    if p["substitutes"]:
        s = p["substitutes"][0]
        out = f"use {plain.num(min(s['units'], p['gap']))} of {s['productId']} (BOM alternate); "
    if p["inBy"]:
        return out + f"{when(p)}, so no extra order"
    out += f"only {plain.num(p['countOn'])} are {p['sure']}% likely by {plain.day(p['by'])}: order {plain.num(p['order'])}"
    sup = p.get("supplier")
    if sup:
        out += f" from {sup['name']} ({sup['chanceLate']}% late, about {plain.count(sup['leadDays'], 'day')})"
    return out

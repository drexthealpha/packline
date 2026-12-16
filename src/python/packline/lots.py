"""Lots: dates, states, first-expiry-first-out order, pick plans, expiry buckets.

Each lot carries dates derived from its expiry, all from one definition (ship_dates):
  expiry    the product may no longer be sold
  removal   expiry - SHIP_WINDOW_DAYS; from this day the lot cannot ship to a store,
            so it no longer counts as available stock (lots/next skips it)
  lastShip  removal - 1 day: the last day the lot ships, the last day lots/next offers it
  alert     expiry - ALERT_DAYS; from this day the lot should be packed first
A lot is in exactly one state on a given day: expired, remove, alert or good.
Shippable lots are used in order of removal date, then lot id, so the oldest good
stock always goes out first and the order is stable.
"""
from collections import defaultdict
from datetime import timedelta

from .dates import to_date, to_datetime, to_number

SHIP_WINDOW_DAYS = 21   # task 2: skip lots expiring "within the next 3 weeks"
ALERT_DAYS = 30         # Sam's setting: a lot enters "pack first" 30 days before expiry


def window_for(day21_ships=False):
    """The ship window in days: a lot with this many days left or fewer cannot go to a store.
    Task 2 says to skip lots expiring "within the next 3 weeks", and the organisers have not
    said whether a lot with exactly 21 days left counts as within them (asked 5 Dec). Packline
    reads it strictly by default (21: such a lot is skipped); the setting day21Ships (Settings,
    ^Packline("Day21Ships")) takes the other reading (20: such a lot still ships)."""
    return SHIP_WINDOW_DAYS - 1 if day21_ships else SHIP_WINDOW_DAYS


def rule_text(window=SHIP_WINDOW_DAYS):
    """The ship rule in one plain line, as the Lots page and the README say it."""
    if window == SHIP_WINDOW_DAYS:
        return ("A lot ships to stores only while it has more than 21 days left, so a lot with exactly "
                "21 days left is skipped.")
    return (f"A lot ships to stores while it has {window + 1} days or more left, so a lot with exactly "
            f"{window + 1} days left still ships.")
# Days-to-expiry bands for the stock view (upper bounds, inclusive), named by what Sam does:
# expired lots are pulled; lots within the ship window are too late for stores but still
# sellable, so they are marked down.
def bands(window=SHIP_WINDOW_DAYS):
    return [(0, "expired"), (window, "mark down"), (ALERT_DAYS, "pack first"),
            (90, "31-90 days"), (180, "91-180 days"), (365, "181-365 days"), (None, "over a year")]


BANDS = bands()


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def ship_dates(exp, window=SHIP_WINDOW_DAYS, alert=ALERT_DAYS):
    """The one definition of a lot's ship dates (Packline.Lots in IRIS calls next_answer):
    (removal, last day to ship, alert). The lot ships on every day up to and including the
    last day to ship; from the removal date on, lots/next skips it."""
    removal = exp - timedelta(days=window)
    return removal, removal - timedelta(days=1), exp - timedelta(days=alert)


def lot_view(row, asof, window=SHIP_WINDOW_DAYS, alert=ALERT_DAYS):
    """One inventory row -> a lot with its dates and state on `asof`."""
    asof = to_date(asof)
    exp = to_date(_get(row, "expirationDate"))
    removal, last_ship, alert_d = ship_dates(exp, window, alert) if exp else (None, None, None)
    qty = to_number(_get(row, "Quantity"))
    at = to_datetime(_get(row, "expirationDate"))
    lot = {"lotId": _get(row, "uid"), "productId": _get(row, "ProductId"),
           "expiresAt": at.isoformat(sep=" ") if at else None,
           "location": _get(row, "siteLocationId"), "quantity": qty,
           "expirationDate": exp.isoformat() if exp else None,
           "removalDate": removal.isoformat() if exp else None,
           "lastShipDate": last_ship.isoformat() if exp else None,
           "alertDate": alert_d.isoformat() if exp else None,
           "daysLeft": (exp - asof).days if exp else None}
    # Its lot number and place (zone and bin): SCO's own fields, which Packline's own dataset
    # fills (samples.py, sample-data/lot-locations.csv); the contest data leaves them empty.
    from .samples import place_of
    num, place = place_of(row)
    if place:
        lot["lotNumber"], lot["place"] = num, place
    if qty <= 0:
        lot["state"] = "empty"
    elif exp is None:
        lot["state"] = "good"
    elif exp <= asof:
        lot["state"] = "expired"
    elif last_ship < asof:
        lot["state"] = "remove"
    elif alert_d <= asof:
        lot["state"] = "alert"
    else:
        lot["state"] = "good"
    return lot


SHIPPABLE = ("alert", "good")
REASONS = {"empty": "no stock", "expired": "expired", "remove": "expires within {w} days"}


def _fefo_key(lot):
    # Removal date is expiry minus a fixed window, so ordering by the full expiry
    # timestamp is the same order, with same-day lots kept apart by their time.
    return (lot["expiresAt"] is None, lot["expiresAt"] or "", lot["lotId"] or "")


def lots_for(inventory, product_id, asof, window=SHIP_WINDOW_DAYS, location=None):
    rows = [r for r in inventory if _get(r, "ProductId") == product_id
            and (location is None or _get(r, "siteLocationId") == location)]
    return sorted((lot_view(r, asof, window) for r in rows), key=_fefo_key)


def next_lot(inventory, product_id, asof, window=SHIP_WINDOW_DAYS, location=None):
    """The shippable lot that expires first, and every lot skipped before it, with the reason."""
    skipped = []
    for lot in lots_for(inventory, product_id, asof, window, location):
        if lot["state"] in SHIPPABLE:
            return {"lot": lot, "skipped": skipped, "asof": to_date(asof).isoformat(), "minDays": window}
        skipped.append(dict(lot, reason=REASONS[lot["state"]].format(w=window)))
    return {"lot": None, "skipped": skipped, "asof": to_date(asof).isoformat(), "minDays": window}


def pick_plan(inventory, product_id, qty, asof, window=SHIP_WINDOW_DAYS, location=None):
    """Spread `qty` over the shippable lots, first expiry first; report any shortfall."""
    need = float(qty)
    picks = []
    for lot in lots_for(inventory, product_id, asof, window, location):
        if need <= 0:
            break
        if lot["state"] not in SHIPPABLE:
            continue
        take = min(need, lot["quantity"])
        picks.append({"lotId": lot["lotId"], "expirationDate": lot["expirationDate"], "take": take,
                      "onHand": lot["quantity"], "packFirst": lot["state"] == "alert",
                      **({"lotNumber": lot["lotNumber"], "place": lot["place"]} if lot.get("place") else {})})
        need -= take
    return {"productId": product_id, "requested": float(qty), "picked": float(qty) - max(need, 0.0),
            "shortfall": max(need, 0.0), "picks": picks}


PLACES_FROM = ("Each lot's number and bin come from Packline's sample data, "
               "as the contest data has none.")


def _n(x):
    """A quantity as the API writes it: 150, not 150.0."""
    return int(x) if x is not None and float(x) == int(x) else x


def _api_lot(lot):
    """One lot as GET /lots/next answers it (lot_view without the item, quantities whole)."""
    return {k: (_n(v) if k in ("quantity",) else v) for k, v in lot.items() if k != "productId"}


def no_lot_reason(skipped, item, window=SHIP_WINDOW_DAYS):
    """Why no lot can ship, in one sentence: never a null lot without a why. 'No stock of
    PART999 on hand.' or 'No lot can ship: 2 expired, 3 expire within 21 days.'"""
    if not skipped:
        return f"No stock of {item} on hand."
    counts = {}
    for l in skipped:
        counts[l["reason"]] = counts.get(l["reason"], 0) + 1
    parts = []
    for r, n in counts.items():
        if r == "no stock":
            parts.append(f"{n} with no stock")
        elif r.startswith("expires") and n > 1:
            parts.append(f"{n} expire{r[7:]}")
        else:
            parts.append(f"{n} {r}")
    return "No lot can ship: " + ", ".join(parts) + "."


def date_words(window=SHIP_WINDOW_DAYS, alert=ALERT_DAYS):
    """What each date of a lot in the answer means, one line each (the API documents itself)."""
    return {"expirationDate": "the day the lot expires",
            "lastShipDate": f"the last day the lot can still go to stores: the last day it has more than {window} days left",
            "removalDate": "the day after that: from then on the lot is too short-dated for stores (mark down or pull)",
            "alertDate": f"{alert} days before expiry: from then on the lot is packed first",
            "daysLeft": "days from today to expiry"}


def next_answer(inventory, item, asof, window=SHIP_WINDOW_DAYS, qty=0, name=None):
    """Task 2's answer, GET /lots/next: {"item", "asof", "minDays", "lot" (or None, then with
    "reason": no_lot_reason), "skipped" (each with its reason)} and, when qty > 0, a pick plan
    spreading qty over the shippable lots ("plan", "picked", "shortfall"). The contest data has no lot numbers, so each pick
    says how the floor finds it ("find": item, expiry date and quantity on hand) and "findBy"
    says so in words. The one source of the lot rules: Packline.Lots.Next in IRIS calls it."""
    res = next_lot(inventory, item, asof, window)
    out = {"item": item, "asof": res["asof"], "minDays": window,
           "lot": _api_lot(res["lot"]) if res["lot"] else None,
           "skipped": [_api_lot(l) for l in res["skipped"]],
           "dates": date_words(window)}
    if res["lot"] is None:
        out["reason"] = no_lot_reason(res["skipped"], item, window)
    if qty and qty > 0:
        p = pick_plan(inventory, item, qty, asof, window)
        label = name or item
        out["plan"] = [dict(k, take=_n(k["take"]), onHand=_n(k["onHand"]),
                            find=(f"lot {k['lotNumber']} in bin {k['place']}" if k.get("place")
                                  else f"{label}, expires {k['expirationDate']}, {_n(k['onHand'])} on hand"))
                       for k in p["picks"]]
        out["picked"] = _n(p["picked"])
        out["findBy"] = (PLACES_FROM if p["picks"] and all(k.get("place") for k in p["picks"]) else
                         "The contest data has no lot numbers: find each lot on the floor by item, expiry date "
                         "and quantity on hand.")
        out["shortfall"] = _n(p["shortfall"])
    return out


def available(inventory, product_id, asof, window=SHIP_WINDOW_DAYS):
    return sum(l["quantity"] for l in lots_for(inventory, product_id, asof, window)
               if l["state"] in SHIPPABLE)


def expiry_horizon(inventory, share=0.95):
    """The day by which `share` of the units on hand expire (lots with stock and a date), as
    "YYYY-MM-DD", or None. It says how short-dated the stock is: the cause of a large mark-down."""
    rows = sorted((to_date(_get(r, "expirationDate")), to_number(_get(r, "Quantity")) or 0) for r in inventory
                  if (to_number(_get(r, "Quantity")) or 0) > 0 and to_date(_get(r, "expirationDate")))
    total = sum(q for _, q in rows)
    seen = 0
    for d, q in rows:
        seen += q
        if total and seen >= share * total:
            return d.isoformat()
    return None


def expiry_bands(inventory, asof, window=SHIP_WINDOW_DAYS):
    """Units on hand per days-to-expiry band."""
    asof = to_date(asof)
    table = bands(window)
    out = {name: 0.0 for _, name in table}
    for r in inventory:
        qty = to_number(_get(r, "Quantity"))
        exp = to_date(_get(r, "expirationDate"))
        if qty <= 0:
            continue
        if exp is None:
            out["over a year"] += qty
            continue
        days = (exp - asof).days
        for upper, name in table:
            if upper is None or days <= upper:
                out[name] += qty
                break
    return [{"band": name, "units": out[name]} for _, name in table]


def write_off(inventory, products, asof):
    """Expired lots still on the shelf, largest first: what to pull today."""
    names = {_get(p, "uid"): _get(p, "Name") for p in products}
    lots = [lot_view(r, asof) for r in inventory]
    out = [dict(l, name=names.get(l["productId"], l["productId"])) for l in lots if l["state"] == "expired"]
    out.sort(key=lambda l: -l["quantity"])
    return out


def reached_alert(inventory, asof, window=SHIP_WINDOW_DAYS):
    """Lots with stock whose alert date has been reached but which can still ship:
    each becomes one 'pack first' issue, raised once per lot."""
    by_item = defaultdict(list)
    for r in inventory:
        lot = lot_view(r, asof, window)
        if lot["state"] == "alert":
            by_item[lot["productId"]].append(lot)
    return [l for item in sorted(by_item) for l in sorted(by_item[item], key=_fefo_key)]


# The two SCO Business KPIs that raise one issue per lot (issueKpi): SCO's own KPI task raises
# and closes them; Packline writes each one's words (kpi_issue) through SCO's issue API.
LOT_KPIS = {"StockExpiringRate": "markdown", "StockPackFirst": "packFirst"}


def kpi_issue(kpi, lot, name, window=SHIP_WINDOW_DAYS):
    """The words of one lot issue SCO's KPI raised, which otherwise carries only the KPI's
    general description: {"description", "issueData"}. The description (SCO keeps 128
    characters) says which item, how many units, the expiry and what to do; issueData (JSON,
    512 characters) adds who acts, the next step and the lot's fields for the pages.
    lot: lot_view() of the impacted stock row; name: the item's name."""
    import json
    from . import plain
    from .issues import sco_description
    qty = plain.num(lot["quantity"])
    exp = plain.day(lot["expirationDate"])
    item = name or lot["productId"]      # the item id is in issueData and on the issue's object
    if LOT_KPIS[kpi] == "packFirst":
        last = plain.day(lot["lastShipDate"])
        text = f"Ship first: {qty} {item}, expires {exp}; send to stores by {last}."
        owner = "Pickers"
        step = (f"Pick these {qty} units first for store orders until {last}. SCO closes this issue "
                f"when the lot is used up or can no longer ship.")
    else:
        left = plain.count(lot["daysLeft"], "day")
        text = f"Mark down {qty} {item}: {left} left (expires {exp}), can't reach stores in time."
        owner = "Sam"
        step = (f"Mark these {qty} units down or sell them locally before {exp}. Stores take only lots "
                f"with more than {window} days left. SCO closes this issue once the lot is gone or expired.")
    data = {"owner": owner, "nextStep": step, "raisedBy": f"SCO KPI {kpi}", "wordedBy": "Packline",
            "productId": lot["productId"], "quantity": lot["quantity"],
            "expirationDate": lot["expirationDate"], "lastShipDate": lot["lastShipDate"]}
    return {"description": sco_description("", text), "issueData": json.dumps(data),
            "severity": lot_severity(kpi, lot)}


MARK_DOWN_NOW_DAYS = 7      # a mark-down lot with this many days left or fewer: act this week


def lot_severity(kpi, lot):
    """The severity of one lot issue, set through SCO's issue API (SCO's KPI definition has one
    defaultIssueSeverity for all its issues, and keeps a severity set on an issue later): a
    lot to mark down with 7 days or fewer left is High (1), what Sam acts on this week; the
    other lots too late for stores are Low (3), as are the lots to pick first."""
    if LOT_KPIS[kpi] != "packFirst" and (lot.get("daysLeft") or 0) <= MARK_DOWN_NOW_DAYS:
        return 1
    return 3


def issue_text(lot, name=None):
    """The pack-first words of one lot (kpi_issue's description), as SCO shows them."""
    return kpi_issue("StockPackFirst", lot, name)["description"]


def unit_costs(po_lines):
    """What a unit of each part costs CrunchCo: PO line value / quantity, over all its PO lines."""
    value, qty = defaultdict(float), defaultdict(float)
    for line in po_lines:
        q = to_number(_get(line, "Quantity"))
        v = _get(line, "Value")
        if q > 0 and v not in (None, ""):
            value[_get(line, "ProductId")] += to_number(v)
            qty[_get(line, "ProductId")] += q
    return {k: value[k] / qty[k] for k in qty if qty[k]}


def week_of(expiration, asof):
    """'1-7', '8-14', '15-21' ...: the week (days to expiry) a lot falls in, for grouping."""
    days = (to_date(expiration) - to_date(asof)).days
    n = max(0, (days - 1) // 7)
    return f"{7 * n + 1}-{7 * n + 7}"


def markdown_order(inventory, products, po_lines, asof, window=SHIP_WINDOW_DAYS):
    """The lots that can no longer go to stores (expiring within `window` days, not yet
    expired), in the order to mark them down: soonest expiry first (least time left to sell),
    then the larger value at cost. Value = units x unit cost from the PO lines."""
    names = {_get(p, "uid"): _get(p, "Name") for p in products}
    cost = unit_costs(po_lines)
    out = []
    for r in inventory:
        lot = lot_view(r, asof, window)
        if lot["state"] != "remove":
            continue
        c = cost.get(lot["productId"])
        out.append(dict(lot, name=names.get(lot["productId"], lot["productId"]),
                        unitCost=round(c, 4) if c is not None else None,
                        value=round(lot["quantity"] * c, 2) if c is not None else None,
                        week=week_of(lot["expirationDate"], asof)))
    out.sort(key=lambda l: (l["expirationDate"] or "", -(l["value"] or 0), l["lotId"] or ""))
    for i, l in enumerate(out, 1):
        l["rank"] = i
    return out

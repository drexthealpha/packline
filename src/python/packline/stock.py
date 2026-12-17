"""Stock: lots that expire, the mark-down and its next step, what is still to come of an item."""
from collections import defaultdict
from datetime import timedelta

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


# SCO's warning threshold on KPI StockExpiringRate (kpi/StockExpiringRate.json): at or above
# it, the mark-down is no routine task but a decision for the manager.
MARKDOWN_WARN_PCT = 25


def markdown_summary(expiring, inventory, po_lines, asof):
    """The mark-down as a decision, not a list: its share of all stock on hand by units and by
    value at cost (PO unit cost, lots.unit_costs), whether it is at SCO's warning level, and
    what to do first: the units by expiry week (soonest first) and the biggest lots by value.
    Counts the units left to mark down once this week's baskets have taken theirs (markDown)."""
    asof = to_date(asof)
    cost = lots.unit_costs(po_lines)
    on_hand = sum(to_number(_g(r, "Quantity")) * cost.get(_g(r, "ProductId"), 0)
                  for r in inventory if to_number(_g(r, "Quantity")) > 0)
    rows = [l for l in expiring.get("markdown") or [] if l.get("markDown", l["quantity"]) > 0]
    weeks = {}
    for l in rows:
        n = l.get("markDown", l["quantity"])
        w = weeks.setdefault(l["week"], {"days": l["week"], "units": 0.0, "value": 0.0, "lots": 0,
                                         "to": (asof + timedelta(days=int(l["week"].split("-")[1]))).isoformat()})
        w["units"] += n
        w["value"] += n * (l.get("unitCost") or 0)
        w["lots"] += 1
    for w in weeks.values():
        w["value"] = round(w["value"], 2)
    big = sorted(rows, key=lambda l: (-(l.get("markDown", l["quantity"]) * (l.get("unitCost") or 0)), l["lotId"] or ""))[:2]
    units = sum(w["units"] for w in weeks.values())
    value = round(sum(w["value"] for w in weeks.values()), 2)
    total = expiring.get("unitsOnHand") or 0
    return {"units": units, "value": value, "valueOnHand": round(on_hand, 2),
            "pctUnits": round(100.0 * units / total, 1) if total else 0.0,
            "pctValue": round(100.0 * value / on_hand, 1) if on_hand else 0.0,
            "severe": expiring.get("pctExpiring", 0) >= MARKDOWN_WARN_PCT, "warnPct": MARKDOWN_WARN_PCT,
            "weeks": sorted(weeks.values(), key=lambda w: w["to"]),
            "biggest": [{"lotId": l["lotId"], "name": l["name"], "units": l.get("markDown", l["quantity"]),
                         "value": round(l.get("markDown", l["quantity"]) * (l.get("unitCost") or 0), 2),
                         "expirationDate": l["expirationDate"]} for l in big]}


def markdown_first_step(m):
    """'This week: 17 lots, 21,721 units with 7 days or fewer left, $100,981 at cost.' (else
    the first week that has lots: 'Start with the ... units that expire by ...') or None."""
    if not m.get("weeks"):
        return None
    w = m["weeks"][0]
    if w["days"] == "1-7":
        return (f"This week: {plain.count(w['lots'], 'lot')}, {plain.num(w['units'])} units with 7 days or fewer "
                f"left, {plain.money0(w['value'])} at cost.")
    return (f"Start with the {plain.num(w['units'])} units that expire by {plain.day(w['to'])} "
            f"({plain.money0(w['value'])}).")


def markdown_details(m):
    """The rest of the decision, one line each: the later weeks, the biggest lots, the warning."""
    out = []
    if len(m.get("weeks") or []) > 1:
        out.append("Then " + "; then ".join(f"{plain.num(w['units'])} by {plain.day(w['to'])} ({plain.money0(w['value'])})"
                                             for w in m["weeks"][1:]) + ".")
    if m.get("biggest"):
        out.append("Biggest lots: " + "; ".join(f"{l['name']}, {plain.num(l['units'])} units ({plain.money0(l['value'])}), "
                                                 f"expires {plain.day(l['expirationDate'])}" for l in m["biggest"]) + ".")
    if m.get("severe"):
        out.append(f"Over the {m['warnPct']}% warning level: a manager signs off.")
    return out


def markdown_options(expiring):
    """What Sam can do with stock that can't reach stores, as a short list with the units from
    the data: mark down this week's lots; send the lots with more days left to a buyer that
    takes short-dated stock; donate what will not sell; write off what has expired. [] when
    no lot."""
    rows = [l for l in expiring.get("markdown") or [] if l.get("markDown", l["quantity"]) > 0]
    if not rows:
        return []
    units = lambda keep: sum(l.get("markDown", l["quantity"]) for l in rows if keep(l.get("daysLeft") or 0))
    week, later, last = units(lambda d: d <= 7), units(lambda d: d > 7), units(lambda d: d <= 3)
    out = ["Options for these lots:"]
    if week:
        out.append(f"- Mark down: {plain.num(week)} units with 7 days or fewer left, sold locally this week")
    if later:
        out.append(f"- Short-dated buyer (outlet, discount grocer): {plain.num(later)} units with 8 days or more left")
    if last:
        out.append(f"- Donate: the {plain.num(last)} of them with 3 days or fewer left, if they will not sell in time")
    if expiring.get("unitsExpired"):
        out.append(f"- Write off: the {plain.num(expiring['unitsExpired'])} expired units (the pull card), and any unsold at expiry")
    return out


def markdown_options_line(expiring):
    """The other ways out for the stock that can't reach stores, in one line for the card's
    "More about this" (the mark-down is the card's face; the write-off is the pull card):
    a short-dated buyer for the lots with more days left, a donation for what will not sell.
    None when neither applies."""
    rows = [l for l in expiring.get("markdown") or [] if l.get("markDown", l["quantity"]) > 0]
    units = lambda keep: sum(l.get("markDown", l["quantity"]) for l in rows if keep(l.get("daysLeft") or 0))
    later, last = units(lambda d: d > 7), units(lambda d: d <= 3)
    parts = ([f"an outlet takes the {plain.num(later)} units with 8 days or more left"]
             if later else []) + ([f"donate the {plain.num(last)} with 3 days or fewer"] if last else [])
    return ("Or: " + "; ".join(parts) + ".") if parts else None


def this_week(m):
    """The mark-down's first expiry week, the lots with 1 to 7 days left (expiring by the end
    of the week), or None: what Sam can act on this week."""
    w = (m.get("weeks") or [None])[0]
    return w if w and w["days"] == "1-7" else None


def by_type(markdown, products, top=3):
    """This week's mark-down (lots with 7 days or fewer left) by product category, the largest
    first: 'By type: snacks 8,162, cookies 5,290, nuts 2,920, other 5,349 units.' (panels 18 and
    57: the 21-day rule's mark-down, split by item type). None without such lots."""
    cat = {_g(p, "uid"): (_g(p, "productCategory") or _g(p, "Category") or "other") for p in products}
    units = {}
    for l in markdown:
        if l.get("daysLeft") is not None and 0 <= l["daysLeft"] <= 7:
            c = cat.get(l["productId"], "other").lower()
            units[c] = units.get(c, 0) + l.get("quantity", 0)
    if not units:
        return None
    order = sorted(units.items(), key=lambda kv: (-kv[1], kv[0]))
    shown = [f"{c} {plain.num(u)}" for c, u in order[:top]]
    rest = sum(u for _, u in order[top:])
    if rest:
        shown.append(f"other {plain.num(rest)}")
    return "By type: " + ", ".join(shown) + " units."


REACH = "can't reach stores in time"


def markdown_reach(expiring):
    """(units, words): how many units of stock can't reach a store in time (too few days left
    for the ship rule), and the words for them. The same words name the KPI StockExpiringRate
    and the BI tile, so the card, the KPI and the BI tile read as one picture. When this week's
    baskets may take near-dated lots, the units are those that fit no store or basket."""
    b = expiring.get("baskets") or {}
    units = b.get("markdownUnits", expiring["unitsExpiring"])
    return units, ("fit no store or basket" if b.get("units") else REACH)


def markdown_headline(expiring):
    """The mark-down card's first line under Details, short: '64,569 units can't reach stores
    in time.' The card's face already says how many to mark down this week (the lots with 7
    days or fewer left). With no lot expiring this week: '64,569 units (52.6% of stock) can't
    reach stores in time.'"""
    m = expiring.get("summary") or {}
    if this_week(m):
        units, words = markdown_reach(expiring)
        return f"{plain.num(units)} units {words}."
    return markdown_share(expiring)


def markdown_face(expiring):
    """The mark-down card's headline, as its face reads (card_figure): '21,721 units to mark
    down this week.' (the lots with 7 days or fewer left); with no lot expiring this week, the
    share that can't reach stores in time."""
    w = this_week(expiring.get("summary") or {})
    if w:
        return f"{plain.num(w['units'])} units to mark down this week."
    return markdown_share(expiring)


def markdown_share(expiring):
    """'64,569 units (52.6% of stock) can't reach stores in time.'"""
    m = expiring.get("summary") or {}
    units, words = markdown_reach(expiring)
    share = f" ({plain.pct(m['pctUnits'])} of stock)" if m.get("pctUnits") else ""
    return f"{plain.count(units, 'unit')}{share} {words}."


def markdown_context(expiring):
    """The card's second line under Details: the expiry figures, each once, in one story.
    'Expired: 5,091 units, to pull. Expire within 21 days: 64,569 units (52.6% of stock), too
    late for stores. Of those, 21,721 expire within 7 days: mark them down this week.' The same
    words are the README's. None when no lot expires this week (the face is then the share)."""
    m = expiring.get("summary") or {}
    week = this_week(m)
    if not week:
        return None
    units, words = markdown_reach(expiring)
    w = expiring.get("windowDays", SHIP_WINDOW_DAYS)
    share = f" ({plain.pct(m['pctUnits'])} of stock)" if m.get("pctUnits") else ""
    soon = (f"Expire within {w} days: {plain.num(units)} units{share}, too late for stores." if words == REACH
            else f"Fit no store or basket: {plain.num(units)} units{share}.")
    gone = f"Expired: {plain.num(expiring['unitsExpired'])} units, to pull. " if expiring.get("unitsExpired") else ""
    return f"{gone}{soon} Of those, {plain.num(week['units'])} expire within 7 days: mark them down this week."


WHY_SHARE = 0.95       # the share of units on hand whose last expiry day markdown_why names
WHY_WEEKS = 13         # ... when that day is this close: the stock itself is short-dated


def markdown_why(expiring, asof=None):
    """Why the mark-down is so large, in one plain sentence on the card's face, when it is over
    SCO's warning level and the stock is short-dated: the cause is the stock's own dates, not
    transit or lead times, which the rule does not use. 'Why so many: 95% of all stock expires
    by Wed 27 Jan 2027; the 21-day rule catches 52.6% today.' None
    otherwise, or when that day is more than WHY_WEEKS weeks away."""
    m = expiring.get("summary") or {}
    horizon = expiring.get("horizon")
    start = to_date(asof or expiring.get("asof") or SNAPSHOT)
    if not (m.get("severe") and horizon and m.get("pctUnits")):
        return None
    weeks = round((to_date(horizon) - start).days / 7)
    if weeks > WHY_WEEKS:
        return None
    w = expiring.get("windowDays", SHIP_WINDOW_DAYS)
    return (f"Why so many: {round(WHY_SHARE * 100)}% of all stock expires by "
            f"{plain.day(horizon)}; the {w}-day rule catches {plain.pct(m['pctUnits'])} today.")


def markdown_within(m, days):
    """Units of the mark-down that expire within `days` days: the expiry weeks that end by then."""
    return sum(w["units"] for w in m.get("weeks") or () if int(str(w["days"]).split("-")[1]) <= days)


def markdown_value_line(m):
    """'The whole mark-down: $344,561 at cost, 50% of the stock's value.' or None."""
    if not m.get("value"):
        return None
    return f"The whole mark-down: {plain.money0(m['value'])} at cost, {plain.pct(m['pctValue'])} of the stock's value."


def markdown_face_step(expiring):
    """The mark-down card's next step: what to do with this week's lots and who does it
    (the card's owner, Sam, prices them; the floor sets them apart), after this week's baskets
    when they may take near-dated lots. None when no lot."""
    m = expiring.get("summary") or {}
    if not m.get("weeks"):
        return None
    w = this_week(m)
    lots_ = f"these {plain.count(w['lots'], 'lot')}" if w else "them"
    if (expiring.get("baskets") or {}).get("units"):
        return f"Pack this week's baskets from the near-dated lots first; then price {lots_} down today."
    return f"Price {lots_} down today for local sale."


def markdown_rule(expiring):
    """The rule the mark-down card counts by, in plain words, and its size under the other
    basket setting, so a manager sees both without changing a setting:
    'Rule used: stores take only lots with more than 21 days left, and baskets follow the same
    rule. If baskets may take lots with over 14 days left: 48% of stock ($318,734).'"""
    w = expiring["windowDays"]
    total = expiring.get("unitsOnHand") or 0
    stores = (f"stores take only lots with more than {w} days left" if w == 21
              else f"stores take lots with {w + 1} days or more left")
    b = expiring.get("baskets") or {}
    o = expiring.get("basketOption") or {}
    if b.get("units"):
        units, value = expiring["unitsExpiring"], expiring["valueExpiring"]
        rule = f"Rule used: {stores}; baskets may take lots with over {b['minDays']} days left."
        other = "If baskets follow the stores' rule"
    elif o:
        units, value = expiring["unitsExpiring"] - o["units"], expiring["valueExpiring"] - o["value"]
        rule = f"Rule used: {stores}, and baskets follow the same rule."
        other = f"If baskets may take lots with over {o['minDays']} days left"
    else:
        return f"Rule used: {stores}."
    # Rounded as the headline rounds it (markdown_summary's one decimal, then whole).
    share = f"{plain.pct(round(100.0 * units / total, 1))} of stock" if total else plain.count(units, "unit")
    return f"{rule} {other}: {share} ({plain.money0(value)})."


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
    stock. The card text gives the share of all stock by units and by value at cost
    (markdown_summary), so its size is plain. If this week's baskets may take near-dated lots
    (markdown.py), they take theirs first and only the rest is marked down. The text fits
    SCO's 128-character issue description."""
    w = expiring["windowDays"]
    b = expiring.get("baskets") or {}
    m = expiring.get("summary") or {}
    md_units = b.get("markdownUnits", expiring["unitsExpiring"])
    md_value = b.get("markdownValue", expiring["valueExpiring"])
    share = f"{plain.pct(m['pctUnits'])} of stock: " if m.get("pctUnits") else ""
    of_value = f" ({plain.pct(m['pctValue'])} of its value)" if m.get("pctValue") else ""
    wk = this_week(m)
    if wk:
        # This week's job first; the size of the whole mark-down after it, as context.
        # Both numbers as one picture, in the words of the card, the KPI and the BI tile.
        units, words = markdown_reach(expiring)
        text = (f"{plain.count(units, 'unit')}{' (' + share.rstrip(': ') + ')' if share else ''} {words}; "
                f"mark down the {plain.num(wk['units'])} that expire by {plain.day(wk['to'])}.")
    else:
        text = f"Mark down {share}{plain.count(md_units, 'unit')}, {plain.money0(md_value)} at cost{of_value}."
    if b.get("units"):
        text += f" Pack {plain.num(b['units'])} into baskets first."
    why = f"Stores take only lots with more than {w} days left."
    if b.get("units"):
        why += (f" Setting on: baskets ship within 7 days, so lots with over {b['minDays']} days left go in: "
                f"{plain.num(b['units'])} units ({plain.money0(b['value'])}).")
    elif (expiring.get("basketOption") or {}).get("units"):
        o = expiring["basketOption"]
        why += (f" Baskets follow the same rule; a setting lets this week's {plain.num(o['basketCount'])} baskets "
                f"take {plain.num(o['units'])} of these units.")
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

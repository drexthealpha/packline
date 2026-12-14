"""Before a mark-down: what of the stock too late for stores can still go into this week's baskets.

The lots with 21 days or fewer left cannot go to a store (task 2's rule). The data has no
other shelf-life rule, and a basket goes to a store too (sales shipments take 2 to 4 days to
arrive), so by default a basket takes only lots the stores would take, and none of these.
The setting BasketNearDated (Settings, ^Packline("BasketNearDated")) is the other reading:
this week's baskets are packed and shipped within 7 days and then need about a week on the
store shelf, so a lot still in date 7 days after the week ends (more than 14 days left) may
go into one, in place of fresher stock. Only what is left after that is marked down. The
baskets this week:

  orders  units still to ship on open store orders due within the week (packweek.basket_demand)
  plan    the demand plan's share of each plan period that falls within the week (a 7-day
          period of 120 baskets that has 3 of its days in the week counts 120 x 3/7)

per basket the larger of the two (the plan already counts the orders it expects), exploded
through the bill of materials into parts. Each part's need takes the near-dated lots that
qualify, soonest expiry first, so the stock closest to its date goes out first.
"""
from collections import defaultdict
from datetime import timedelta

from . import packweek
from .dates import to_date, to_number

WEEK_DAYS = 7      # baskets packed and shipped within this many days
SHELF_DAYS = 7     # and then this long on the store shelf
NEAR_DATED_DAYS = WEEK_DAYS + SHELF_DAYS   # with the setting on: a basket lot needs more than 14 days


def basket_min_days(window, near_dated=False):
    """Days a lot needs left to go into a basket: the stores' own rule (window) by default,
    NEAR_DATED_DAYS with the setting BasketNearDated."""
    return NEAR_DATED_DAYS if near_dated else window


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def plan_units(demand_plan, asof, days=WEEK_DAYS):
    """Baskets per product the demand plan puts within [asof, asof + days): each plan period's
    quantity times the share of its days that fall in that window."""
    start = to_date(asof)
    end = start + timedelta(days=days)
    out = defaultdict(float)
    for r in demand_plan:
        s = to_date(_get(r, "StartDate"))
        length = int(to_number(_get(r, "timeFrameDays")) or 0)
        if not s or length <= 0:
            continue
        overlap = (min(s + timedelta(days=length), end) - max(s, start)).days
        if overlap > 0:
            out[_get(r, "productId")] += to_number(_get(r, "Quantity")) * overlap / length
    return dict(out)


def week_baskets(data, asof, days=WEEK_DAYS):
    """Baskets per product this week: the larger of open orders due and the plan's share,
    whole baskets. Returns {product: {"orders", "plan", "baskets"}}."""
    orders = packweek.basket_demand(data["salesOrders"], data["salesOrderLines"],
                                    data["salesShipmentLines"], asof, days)
    plan = plan_units(data.get("demandPlan", ()), asof, days)
    out = {}
    for p in sorted(set(orders) | set(plan)):
        o, pl = orders.get(p, 0.0), int(plan.get(p, 0.0) + 0.5)     # whole baskets, half up
        out[p] = {"orders": o, "plan": pl, "baskets": max(o, pl)}
    return out


def basket_use(data, markdown, asof, days=WEEK_DAYS, min_days=NEAR_DATED_DAYS):
    """Split the lots too late for stores (lots.markdown_order) into what this week's baskets
    can still use and what is marked down. Returns:
      baskets   week_baskets() and their total
      parts     per part: need this week, units from near-dated lots
      lots      {lotId: units into baskets}
      units, value   what goes into baskets (value at cost)
      markdownUnits, markdownValue   the rest: marked down
      minDays   a lot needs more than this many days left to go into a basket"""
    names = {_get(p, "uid"): _get(p, "Name") for p in data["products"]}
    baskets = week_baskets(data, asof, days)
    need = packweek.explode({p: b["baskets"] for p, b in baskets.items()}, data["BOM"])
    by_part = defaultdict(list)
    for lot in markdown:
        if (lot.get("daysLeft") or 0) > min_days:
            by_part[lot["productId"]].append(lot)
    use, parts = {}, []
    for part in sorted(need):
        left, took = need[part], 0.0
        for lot in sorted(by_part.get(part, []), key=lambda l: (l["expirationDate"], l["lotId"] or "")):
            if left <= 0:
                break
            n = min(left, lot["quantity"])
            use[lot["lotId"]] = use.get(lot["lotId"], 0.0) + n
            left -= n
            took += n
        if took:
            parts.append({"productId": part, "name": names.get(part, part), "need": need[part], "units": took})
    cost = {l["lotId"]: l.get("unitCost") or 0 for l in markdown}
    units = sum(use.values())
    value = round(sum(n * cost.get(lid, 0) for lid, n in use.items()), 2)
    total_units = sum(l["quantity"] for l in markdown)
    total_value = sum(l.get("value") or 0 for l in markdown)
    return {"baskets": baskets, "basketCount": sum(b["baskets"] for b in baskets.values()),
            "parts": parts, "lots": use, "units": units, "value": value, "minDays": min_days,
            "markdownUnits": total_units - units, "markdownValue": round(total_value - value, 2)}

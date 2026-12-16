"""The SOPs (SCO issue analyses) for the issues that are not about damp air: why the issue is
there, what it puts at risk, what to do, and three plain options, the first recommended.

  lot_sop("markDown" | "packFirst", issue_data, description, asof)   a lot issue SCO's KPI raised
  supplier_sop(uid, description, "chase" | "call")                  a supplier call or the chase

SCO keeps them on the issue (its issue analysis: root cause, impact, recommendation and the
options), written by the business processes Packline.ExpiringLotSOP and
Packline.LateSupplierSOP through Packline.Workflow. The processes make the decisions as
steps of their own (which path, how urgent); these functions give the words for the path
taken. The damp-air SOP is weather.damp_sop. Fixed rules, no AI model: the words come from
the issue's own fields.
"""
from . import plain
from .dates import to_date

MARK_DOWN_NOW_DAYS = 7      # as lots.MARK_DOWN_NOW_DAYS: a lot this close to expiry is marked down this week
SHIP_WINDOW_DAYS = 21       # as lots.SHIP_WINDOW_DAYS: stores take only lots with more than this many days left
# An assumption, stated with each mark-down option: a mark-down sells the units at half their
# cost, so it loses half the lot's value at cost (selling locally at cost loses none, donating all).
MARK_DOWN_LOSS = 0.5


def _option(n, name, description, recommended=0, feasibility=8, hours=1, cost=None):
    """cost: what the option costs in dollars (SCO's costImpact), None when unknown."""
    out = {"n": str(n), "name": name, "description": description, "recommended": recommended,
           "feasibility": feasibility, "hours": hours}
    if cost is not None:
        out["cost"] = round(cost, 2)
        out["description"] = f"{description} Cost: {plain.money0(cost)}."
    return out


def _days_left(expiry, asof):
    e, a = to_date(expiry), to_date(asof)
    return (e - a).days if e and a else None


def lot_sop(kind, data, description="", asof=None, window=SHIP_WINDOW_DAYS, soon=None):
    """kind: "markDown" (StockExpiringRate: too late for stores) or "packFirst" (StockPackFirst:
    can still ship, pick it first). data: the issue's issueData as Packline.LotIssues wrote it
    (productId, quantity, expirationDate, lastShipDate), with the item's name in "name" when known.
    soon: Packline.ExpiringLotSOP's decision that the lot is marked down this week (True) or
    before it expires (False); None works it out from the days left."""
    qty = plain.num(data.get("quantity") or 0)
    exp = data.get("expirationDate")
    left = _days_left(exp, asof)
    item = data.get("name") or data.get("productId") or "this item"
    when = plain.day(exp) if exp else "its expiry"
    # The lot's value at cost (units x the item's PO unit cost, lots.unit_costs), when known.
    value = float(data.get("quantity") or 0) * float(data["unitCost"]) if data.get("unitCost") else None
    lose = lambda share: None if value is None else value * share
    if kind == "packFirst":
        last = plain.day(data["lastShipDate"]) if data.get("lastShipDate") else "its last ship day"
        return {
            "rootCause": (f"This lot of {qty} {item} expires {when}. Stores take only lots with more "
                          f"than {window} days left, so it can ship to stores until {last}, and not after."),
            "impact": (f"If newer lots are picked first, these {qty} units miss {last} and must then be "
                       f"marked down instead of sold at full price."),
            "recommendation": f"Option 1 until {last}: pick this lot first.",
            "options": [
                _option(1, "Pick this lot first",
                        f"Pick from this lot before any newer one for store orders until {last} "
                        f"(first expiring, first out).", 1, 9, 0, lose(0)),
                _option(2, "Move it to the front",
                        "Put the cases at the front of the pick face, so pickers reach them first.", 0, 8, 1, lose(0)),
                _option(3, "Save it for the next big order",
                        f"Hold the {qty} units for the next large store order before {last}.", 0, 6, 0, lose(0)),
            ],
        }
    if soon is None:
        soon = left is not None and left <= MARK_DOWN_NOW_DAYS
    return {
        "rootCause": (f"This lot of {qty} {item} expires {when}"
                      + (f", {plain.count(left, 'day')} from today" if left is not None and left >= 0 else "")
                      + f". Stores take only lots with more than {window} days left, so it can no longer ship to them."),
        "impact": (f"Unless it is sold another way, the {qty} units are thrown away after {when}."
                   + (" That is this week." if soon else "")),
        "recommendation": ("Option 1 this week: mark it down." if soon
                           else f"Option 1 before {when}: mark it down, or option 2."),
        "options": [
            _option(1, "Mark it down", f"Price the {qty} units down and sell them before {when}, at about half their cost.", 1, 9, 1,
                    lose(MARK_DOWN_LOSS)),
            _option(2, "Sell it locally",
                    "Offer the units at cost to a local shop, outlet or the staff shop, which can sell them in time.", 0, 7, 4, lose(0)),
            _option(3, "Donate it",
                    f"Give the units to a food bank before {when}, if they cannot be sold in time.", 0, 6, 4, lose(1)),
        ],
    }


def supplier_sop(uid, description="", kind=None):
    """A late-supplier issue Packline raised: a supplier to call (DO-...-call-SUP-...) or the
    overdue shipments to chase (DO-...-chase). description: the issue's text, which says
    which orders and how late. kind: Packline.LateSupplierSOP's decision, "chase" or "call";
    None works it out from the uid."""
    why = (description or "").strip() or "Supplier orders are late or due soon."
    if kind is None:
        kind = "chase" if "-chase" in uid else "call"
    if kind == "chase":
        return {
            "rootCause": why,
            "impact": ("Store orders that wait on these shipments stay late, and the stock they would refill "
                       "runs short."),
            "recommendation": "Option 1 today: ask each supplier for a new date and a tracking number.",
            "options": [
                _option(1, "Ask for dates and tracking",
                        "Call each supplier with an overdue shipment, ask for a new date and a tracking number, "
                        "and log it with Call: the date goes into SCO's order.", 1, 9, 2),
                _option(2, "Chase the carrier",
                        "Where there is a tracking number, ask the carrier where the shipment is.", 0, 7, 1),
                _option(3, "Buy elsewhere",
                        "For an item that is short on the shelf, order it from another supplier if no date comes "
                        "by the next working day.", 0, 5, 4),
            ],
        }
    return {
        "rootCause": why,
        "impact": "Without a date, the store orders that need these items cannot be promised, and may ship late.",
        "recommendation": "Option 1 today: call and log a date for each order.",
        "options": [
            _option(1, "Call and log the dates",
                    "Call the supplier, get a date for each order on the list, and log the call: "
                    "each date goes into SCO's purchase order.", 1, 9, 1),
            _option(2, "Ask for a part shipment",
                    "Ask them to send what is ready now, short items first, and the rest later.", 0, 7, 1),
            _option(3, "Buy elsewhere",
                    "For an item that is short on the shelf, order it from another supplier if no date comes "
                    "by the next working day.", 0, 5, 4),
        ],
    }

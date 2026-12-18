"""Suppliers: on-time record, what each still owes, whom to call and what to chase (task 1)."""
from collections import defaultdict
from datetime import timedelta

from . import forecast, packweek, plain
from .dates import to_date, to_number
from .common import SNAPSHOT, _g, po_name, po_names, ship_ref


def owed_pos(purchase_orders, po_lines, shipments, shipment_lines, asof=SNAPSHOT, window_days=7, products=()):
    """Per supplier, every PO it still owes units on, earliest due first: the Open and
    PartialShip PO lines with units left to ship that packweek.incoming_supply counts as
    incoming supply (ordered minus every shipment line against it), so the supplier sheet,
    the call and the shortage maths name the same units. A PO is due soon when its requested
    date is within window_days of asof (overdue ones included); value is what is still owed
    (line value / quantity x units left)."""
    asof = to_date(asof)
    horizon = asof + timedelta(days=window_days)
    names = {_g(p, "uid"): _g(p, "Name") for p in products}
    supply = packweek.incoming_supply(purchase_orders, po_lines, shipments, shipment_lines, (), asof)
    pos = {}
    for part, rows in supply.items():
        for r in rows:
            if r["kind"] != "po":
                continue
            due = to_date(r["date"])
            po = pos.setdefault(r["poId"], {
                "poId": r["poId"], "supplierId": r["supplierId"], "status": r["poStatus"],
                "partShipped": r["poStatus"] == "PartialShip",
                "requestedDeliveryDate": r["date"], "daysToDue": (due - asof).days if due else None,
                "dueSoon": bool(due and due <= horizon), "daysOverdue": r["daysOverdue"],
                "promised": r.get("promised"),
                "value": 0.0, "unitsLeft": 0.0, "lines": []})
            po["unitsLeft"] += r["quantity"]
            po["value"] += r["lineValue"] / r["ordered"] * r["quantity"] if r["ordered"] else 0.0
            po["lines"].append({"productId": part, "name": names.get(part, part),
                                "ordered": r["ordered"], "quantity": r["quantity"]})
    ordered = defaultdict(float)
    for line in po_lines:
        if _g(line, "purchaseOrderId") in pos:
            ordered[_g(line, "purchaseOrderId")] += to_number(_g(line, "Quantity"))
    out = defaultdict(list)
    for po in pos.values():
        po["value"] = round(po["value"], 2)
        po["unitsOrdered"] = ordered[po["poId"]]
        po["lines"].sort(key=lambda l: l["productId"])
        out[po["supplierId"]].append(po)
    for rows in out.values():
        rows.sort(key=lambda r: (r["requestedDeliveryDate"] or "9999", r["poId"]))
    return dict(out)


def supplier_scorecard(suppliers, shipments, shipment_lines, purchase_orders, asof=SNAPSHOT,
                       call_window_days=7, po_lines=()):
    """Each supplier's delivery record and what it still owes.

    delivered, lateDeliveries, avgDaysLate: shipments delivered by `asof` and those that
    arrived after the PO's requested delivery date (by calendar day), found through the
    shipment lines (packweek.shipment_due, the date overdue counts from too). The one
    percentage Sam reads is OTIF by PO line (scorecard.otif, SCO KPI SupplierOTIF), added by
    the board; these are counts behind it.
    """
    asof = to_date(asof)
    names = {_g(s, "uid"): _g(s, "Name") for s in suppliers}
    po_by_id = {_g(p, "uid"): p for p in purchase_orders}
    po_requested = defaultdict(list)
    for line in shipment_lines:
        po = po_by_id.get(_g(line, "purchaseOrderId"))
        if po is not None:
            d = to_date(_g(po, "requestedDeliveryDate"))
            if d:
                po_requested[_g(line, "supplyShipmentId")].append(d)

    blank = {"delivered": 0, "onTimeRequested": 0, "daysLate": 0, "inTransit": 0,
             "overdueInTransit": 0, "openPOsDueSoon": 0, "partShippedDueSoon": 0, "unitsOwedSoon": 0.0,
             "openPOValueDueSoon": 0.0}
    stats = {sid: dict(blank, supplierId=sid, name=name) for sid, name in names.items()}

    for s in shipments:
        st = stats.setdefault(_g(s, "SupplierId"), dict(blank, supplierId=_g(s, "SupplierId"),
                                                         name=_g(s, "SupplierId")))
        delivered = to_date(_g(s, "deliveredDateTime"))
        reqs = po_requested.get(_g(s, "uid"))
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        if delivered and delivered <= asof:
            st["delivered"] += 1
            if requested is None or delivered <= requested:
                st["onTimeRequested"] += 1
            else:
                st["daysLate"] += (delivered - requested).days
        else:
            st["inTransit"] += 1
            if packweek.days_overdue(packweek.shipment_due(s), delivered, asof):
                st["overdueInTransit"] += 1

    # What each supplier still owes this week: not shipped yet, or the balance of a part-shipped
    # PO (owed_pos, the units the shortage maths counts as incoming).
    for sid, rows in owed_pos(purchase_orders, po_lines, shipments, shipment_lines, asof,
                              call_window_days).items():
        st = stats.get(sid)
        for p in rows if st is not None else ():
            if p["dueSoon"]:
                st["openPOsDueSoon"] += 1
                st["partShippedDueSoon"] += p["partShipped"]
                st["unitsOwedSoon"] += p["unitsLeft"]
                st["openPOValueDueSoon"] += p["value"]

    out = []
    for st in stats.values():
        n = st["delivered"]
        late = n - st["onTimeRequested"]
        st["lateDeliveries"] = late
        st["avgDaysLate"] = round(st.pop("daysLate") / late, 1) if late else 0.0
        st["openPOValueDueSoon"] = round(st["openPOValueDueSoon"], 2)
        out.append(st)
    return out


CALL_STANDINGS = ("Very poor", "Poor")


CALL_RULE = ("First: a supplier late with an item we are short of. "
             "Then: Poor and Very poor suppliers owing POs this week, worst on time first.")

# The two reasons to call, in the order called, as the Plan's card and the Suppliers table
# head each group (call_group).
CALL_GROUPS = {"chase": "Chase today: overdue shipments of items we are short of",
               "review": "Review: lowest on time first"}

# The same order in a few words: the Suppliers page's subtitle.
CALL_ORDER = "Chase today comes first, then review."


def call_group(s):
    """Which of the two reasons puts a supplier on today's call list (CALL_GROUPS), or None."""
    if not s.get("callRank"):
        return None
    return "chase" if s.get("chase") else "review"


def call_why(s):
    """Why Sam calls this supplier today, in a few words, or None: the one rule (CALL_RULE) the
    plan's call cards, Suppliers and the supplier sheet use. Overdue and standing both count
    from the PO's requested date (packweek.shipment_due), so a Watch or Reliable supplier can
    still hold the shipment a short item waits on."""
    why = []
    if s.get("chase"):
        c = s["chase"][0]
        why.append(f"overdue {c['part']} {'shipment' if c['kind'] == 'shipment' else 'PO'}")
    if s["standing"] in CALL_STANDINGS and s["openPOsDueSoon"]:
        why.append(f"{s['standing']}, {plain.count(s['openPOsDueSoon'], 'PO')} due this week")
    return "; ".join(why) or None


def call_step(s, by):
    """The call card's next step: the overdue arrival a short item waits on first, then a date
    for every PO still owed by `by` (part-shipped balances too) and each overdue shipment."""
    out = ""
    if s.get("chase"):
        c = s["chase"][0]
        out = f"Start with {ship_ref(c)}: a firm date{'' if c.get('tracking') else ' and the tracking number'}. "
    return out + f"Then a date for each PO due by {plain.day(by)} and each overdue shipment."


def owed_text(s, by):
    """'11 POs owe 3,203 units by Fri 18 Dec (8 part-shipped)'."""
    part = f", {s['partShippedDueSoon']} part-shipped" if s.get("partShippedDueSoon") else ""
    return f"{plain.count(s['openPOsDueSoon'], 'PO')} ({plain.num(s['unitsOwedSoon'])} units) due by {plain.day(by)}{part}"


def call_text(s, by):
    """A call card: why Sam calls first (call_why, in the first sentence, which SCO's 128
    characters keep), then the record and what Sam holds them to on the phone: the shipments
    past the PO date and what is owed by `by`, part-shipped balances included."""
    rest = [f"On time: {plain.pct(s['otifPct'])}" if s.get("otifPct") is not None else "No PO line due yet"]
    if s.get("chase"):
        c = s["chase"][0]
        po = po_name(c["poId"]) if c.get("poId") else ship_ref(c)
        why = f"{po} for short {c['part']} is {plain.count(c['daysOverdue'], 'day')} overdue"
    else:
        why = owed_text(s, by)
    if s["overdueInTransit"]:
        rest.append(f"{plain.count(s['overdueInTransit'], 'shipment')} overdue")
    if s.get("chase") and s["openPOsDueSoon"]:
        rest.append(owed_text(s, by))
    return f"Call {s['name']} ({s['standing']}): {why}. " + "; ".join(rest) + "."


def chase_by_supplier(week):
    """Everything Monday's card 1 says to chase for this week's short parts (the overdue
    arrival it names first and the others under "Also chase"), per supplier, most overdue
    first. One list, so the card, the supplier sheet and the call dialog name the same."""
    out = defaultdict(list)
    for r in week["atRisk"]:
        rows = [c for c in r["cover"] if c["overdue"]][:1] + (r.get("reorder") or {}).get("chase", [])
        for c in rows:
            out[c["supplierId"]].append({"kind": c["kind"], "shipmentId": c.get("shipmentId"),
                                         "poId": c["poId"], "carrier": c.get("carrier"),
                                         "tracking": c.get("tracking"),
                                         "quantity": c["quantity"], "date": c["date"],
                                         "daysOverdue": c["daysOverdue"], "productId": r["productId"],
                                         "part": r["name"]})
    for rows in out.values():
        rows.sort(key=lambda c: (-c["daysOverdue"], c["shipmentId"] or c["poId"]))
    return dict(out)


def chase_line(c):
    """'Chase PO 2f68421d (FedEx d9882c88): 440 Candy Canes (12 ct), due Thu 10 Dec, 1 day overdue.'"""
    late = f"{plain.day(c['date'])}, {plain.count(c['daysOverdue'], 'day')} overdue"
    return f"Chase {ship_ref(c)}: {plain.num(c['quantity'])} {c['part']}, due {late}."


def chase_advice(chase, overdue_in_transit=0):
    """A supplier with something to chase starts with it, never with "No action.". Then how
    many more there are: card 1's other arrivals, and the supplier's other shipments past
    the PO date (all listed on its sheet and on the plan's overdue line)."""
    more = len(chase) - 1
    others = overdue_in_transit - sum(1 for c in chase if c["kind"] == "shipment")
    c = chase[0]
    # What it is in words; its PO and tracking numbers are on the sheet, under Details.
    what = f"the {c['carrier']} shipment" if c["kind"] == "shipment" and c.get("carrier") else "the PO"
    out = (f"Chase {what} of {plain.num(c['quantity'])} {c['part']}, {plain.count(c['daysOverdue'], 'day')} overdue."
           + (f" {more} more below." if more else ""))
    if others > 0:
        out += f" Also {plain.count(others, 'other overdue shipment')}."
    return out


def apply_otif(suppliers, counts, source):
    """Use the OTIF counts SCO's KPI SupplierOTIF reports (by supplier name), so the table,
    the standings, the calls and the KPI are one number. counts: {name: {"due", "otif"}}.
    Python's own count (scorecard.otif) stays the offline fallback; the in-IRIS tests check
    the two agree."""
    for s in suppliers:
        k = counts.get(s["name"]) or counts.get(s["supplierId"])
        if not k or not k.get("due"):
            continue
        s.update(linesDue=int(k["due"]), linesOtif=int(k["otif"]),
                 otifPct=round(100.0 * k["otif"] / k["due"], 1), otifSource=source)
    return suppliers


def overdue_shipments(data, asof=SNAPSHOT):
    """Every supply shipment on its way and past its PO's requested date
    (packweek.days_overdue on packweek.shipment_due, the rule card 1 and the scorecard's
    overdueInTransit use), per supplier, oldest first: shipment id, its POs, carrier,
    tracking number (None when SCO has none), committed and PO requested dates, days late."""
    asof_d = to_date(asof)
    pos = {_g(p, "uid"): p for p in data["purchaseOrders"]}
    carriers = {_g(c, "uid"): _g(c, "Name") for c in data.get("carriers", ())}
    po_ids = defaultdict(set)
    for line in data["supplyShipmentLines"]:
        po_ids[_g(line, "supplyShipmentId")].add(_g(line, "purchaseOrderId"))
    out = defaultdict(list)
    # Each with when it is likely in, from its supplier's own record (forecast.overdue_odds):
    # the words the plan's card 1 uses for the same shipment.
    fc = forecast.forecasts(data, asof_d)
    for s in data["supplyShipments"]:
        late = packweek.days_overdue(packweek.shipment_due(s), _g(s, "deliveredDateTime"), asof_d)
        if not late:
            continue
        ids = sorted(i for i in po_ids.get(_g(s, "uid"), ()) if i in pos)
        reqs = [d for d in (to_date(_g(pos[i], "requestedDeliveryDate")) for i in ids) if d]
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        committed = to_date(_g(s, "committedTimeOfArrival"))
        out[_g(s, "SupplierId")].append({
            "shipmentId": _g(s, "uid"), "poIds": ids, "supplierId": _g(s, "SupplierId"),
            "carrier": carriers.get(_g(s, "CarrierID"), _g(s, "CarrierID")),
            "tracking": packweek.tracking(s),
            "requestedDate": requested.isoformat() if requested else None,
            "committedDate": committed.isoformat() if committed else None, "daysLate": late,
            "promised": packweek.promised(s),
            "odds": (forecast.overdue_odds(fc.get(_g(s, "SupplierId")), late, asof_d) or {}).get("text")})
    for rows in out.values():
        rows.sort(key=lambda r: (-r["daysLate"], r["shipmentId"]))
    return dict(out)


def chase_overdue(overdue, names):
    """The plan's line for the overdue shipments: (text, lines, next step), one line per
    supplier, the supplier with the oldest first, with its count and its oldest (the
    shipments themselves, by PO and carrier, are on its sheet). None when nothing is overdue."""
    if not overdue:
        return None
    sups = sorted(overdue, key=lambda sid: (-overdue[sid][0]["daysLate"], -len(overdue[sid]), sid))
    total = sum(len(v) for v in overdue.values())
    first = overdue[sups[0]][0]
    text = (f"{plain.count(total, 'supplier shipment')} from {plain.count(len(sups), 'supplier')} "
            f"{'is' if total == 1 else 'are'} overdue; oldest {plain.count(first['daysLate'], 'day')} "
            f"({names.get(sups[0], sups[0])}).")
    lines = []
    for sid in sups:
        rows = overdue[sid]
        # Scannable: the count and the oldest; each shipment, by PO and carrier, is on the sheet.
        lines.append({"supplierId": sid, "name": names.get(sid, sid), "count": len(rows),
                      "oldest": rows[0]["daysLate"],
                      "text": f"{names.get(sid, sid)}: {plain.count(len(rows), 'shipment')}, oldest "
                              f"{plain.count(rows[0]['daysLate'], 'day')} late"})
    tracked = any(r["tracking"] for v in overdue.values() for r in v)
    step = ("Ask each supplier for a new date" + ("" if tracked else " and tracking number")
            + "; log it with Call.")
    return text, lines, step


def supplier_detail(data, supplier_id, asof=SNAPSHOT, window_days=7):
    """What Sam needs on the phone with one supplier: its late deliveries (latest first,
    against the PO requested date, as in the scorecard), shipments still on the way that
    are overdue (packweek.days_overdue: PO date passed, not delivered, Monday's card 1 rule),
    and every PO it still owes units on, part-shipped ones included (owed_pos, earliest due first)."""
    asof_d = to_date(asof)
    names = {_g(s, "uid"): _g(s, "Name") for s in data["suppliers"]}
    pos = {_g(p, "uid"): p for p in data["purchaseOrders"]}
    po_ids = defaultdict(set)
    for line in data["supplyShipmentLines"]:
        po_ids[_g(line, "supplyShipmentId")].add(_g(line, "purchaseOrderId"))
    late = []
    for s in data["supplyShipments"]:
        if _g(s, "SupplierId") != supplier_id:
            continue
        ids = sorted(i for i in po_ids.get(_g(s, "uid"), ()) if i in pos)
        reqs = [to_date(_g(pos[i], "requestedDeliveryDate")) for i in ids]
        reqs = [d for d in reqs if d]
        requested = min(reqs) if reqs else to_date(_g(s, "requestedTimeOfArrival"))
        committed = to_date(_g(s, "committedTimeOfArrival"))
        delivered = to_date(_g(s, "deliveredDateTime"))
        row = {"shipmentId": _g(s, "uid"), "poIds": ids,
               "requestedDate": requested.isoformat() if requested else None,
               "committedDate": committed.isoformat() if committed else None}
        if delivered and delivered <= asof_d and requested and delivered > requested:
            late.append(dict(row, deliveredDate=delivered.isoformat(),
                             daysLate=(delivered - requested).days))
    late.sort(key=lambda r: (r["deliveredDate"], r["shipmentId"]), reverse=True)
    # On the way and overdue: the plan's list (overdue_shipments), oldest first.
    overdue = overdue_shipments(data, asof_d).get(supplier_id, [])
    # Everything it still owes, part-shipped balances included (owed_pos: the shortage maths' units).
    open_pos = owed_pos(data["purchaseOrders"], data["purchaseOrderLines"], data["supplyShipments"],
                        data["supplyShipmentLines"], asof_d, window_days, data["products"]).get(supplier_id, [])
    # How late each PO it owes is likely to be, from its own last deliveries (forecast.py).
    f = forecast.forecasts(data, asof_d).get(supplier_id)
    for p in open_pos:
        p["forecast"] = forecast.po_forecast(p, f, asof_d)
    out = {"supplierId": supplier_id, "name": names.get(supplier_id), "asof": asof_d.isoformat(),
           "late": late, "overdueInTransit": overdue, "openPOs": open_pos,
           "poNames": po_names(data["purchaseOrders"], supplier_id),
           "forecast": dict(f, line=forecast.summary(open_pos, f)) if f else None}
    # What a call asks about (call_asks): the call's line closes once each has an answer.
    out["asks"] = call_asks(out)
    return out


# ------------------------------------------------- a call's answers, order by order
# The call card asks Sam to confirm a date for each PO owed by the week's end and each
# shipment past its PO date. The call's SCO issue stays open until every one of them has an
# answer: a new date (saved on SCO's PO or shipment), or "on time as planned". One call can
# answer several at once; a later call answers the rest.
ON_TIME = "onTime"


def call_asks(detail):
    """What one supplier's call asks about, from supplier_detail: each shipment on its way past
    its PO date (oldest first), then each PO owed by the week's end (earliest due first).
    [{"ref": full uid, "kind": "shipment" | "PO", "label", "late": past its date on the day}]."""
    asof = detail.get("asof") or ""
    out = [{"ref": t["shipmentId"], "kind": "shipment", "label": ship_ref(t), "poId": (t.get("poIds") or [None])[0], "late": True}
           for t in detail["overdueInTransit"]]
    out += [{"ref": p["poId"], "kind": "PO", "label": po_name(p["poId"]),
             "late": bool(p.get("requestedDeliveryDate")) and str(p["requestedDeliveryDate"])[:10] < asof}
            for p in detail["openPOs"] if p["dueSoon"]]
    return out


def find_ask(asks, ref):
    """The ask a ref names: its full uid, or its first 8 characters as the pages show it; else
    the shipment of the PO it names, as its label reads ("PO 26af9348 (DHL ac0411e8)")."""
    ref = (ref or "").strip()
    if not ref:
        return None

    def hit(uid):
        return bool(uid) and (uid == ref or uid.startswith(ref + "-") or uid[:8] == ref)
    return next((a for a in asks if hit(a["ref"])), None) or next((a for a in asks if hit(a.get("poId"))), None)


def call_progress(asks, answers):
    """How far the call has got: answers is {full ref: "YYYY-MM-DD" | ON_TIME}. {"asked",
    "answered", "left": [labels of the asks still open], "leftRefs"}."""
    left = [a for a in asks if a["ref"] not in answers]
    return {"asked": len(asks), "answered": len(asks) - len(left),
            "left": [a["label"] for a in left], "leftRefs": [a["ref"] for a in left]}


def answers_note(given, asks):
    """One call's answers in words for SCO's note: "New date Thu 17 Dec for PO 9c2e279b, saved
    in SCO. On time as planned: 13 orders." given: [(ref, value)] in the order given."""
    label = {a["ref"]: a["label"] for a in asks}
    dated = [f"{plain.day(v)} for {label.get(r, po_name(r))}" for r, v in given if v != ON_TIME]
    # An order already past its date that is "as planned" is still coming, not on time.
    late = {a["ref"] for a in asks if a.get("late")}
    on_time = [label.get(r, po_name(r)) for r, v in given if v == ON_TIME and r not in late]
    coming = [label.get(r, po_name(r)) for r, v in given if v == ON_TIME and r in late]
    out = []
    if len(dated) == 1:
        out.append(f"New date {dated[0]}, saved in SCO.")
    elif dated:
        out.append("New dates, saved in SCO: " + "; ".join(dated) + ".")
    if on_time:
        out.append("On time as planned: " + (", ".join(on_time) if len(on_time) <= 3 else plain.count(len(on_time), "order")) + ".")
    if coming:
        out.append("Late, still coming, no new date: " + (", ".join(coming) if len(coming) <= 3 else plain.count(len(coming), "order")) + ".")
    return " ".join(out)


def still_to_confirm(progress):
    """The call issue's next step while answers are missing (SCO's issueData keeps 512)."""
    left = progress["left"]
    names = "; ".join(left[:4]) + (f" and {len(left) - 4} more" if len(left) > 4 else "")
    return (f"{progress['answered']} of {progress['asked']} answered. Still to confirm: {names}. "
            f"Log the next call with a date or on time for each.")


def all_answered(progress):
    """The call issue's next step once every order it asks about has an answer."""
    n = progress["asked"]
    return f"{n} of {n} answered: nothing left to confirm."

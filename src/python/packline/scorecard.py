"""Supplier OTIF (on time in full), counted by purchase order line, and the standing it gives.

The unit is the PO line, the usual way buyers count OTIF:
  due           a line is due once its PO's requested delivery date is before the as-of
                date (the day overdue counts from too, packweek.days_overdue)
  on time in    the shipments delivered on or before that date (by calendar day) carried
  full          at least the line's ordered quantity
  OTIF %        lines on time in full / lines due x 100
A line that came late, came short or is not in yet is a miss. One line, one vote: a large
line does not outweigh a small one, and part of a line on time does not count as part OTIF.
In the contest data no delivered line came short, so every miss is late or still missing
(tests/test_scorecard.py checks it). SCO's Business KPI SupplierOTIF counts the same lines
from the cube PacklineSupplierOTIF; the screens show SCO's figure, this is the offline one.
"""
from collections import defaultdict

from .dates import to_date, to_number

# (lower bound, standing, what Sam does). Bands cover 0-100 with no gaps; the top band
# includes 100. They sit on the same lines as the colours on the screens (red under 80,
# amber 80-90, green 90 and over).
STANDINGS = [
    (0, "Very poor", "Call now; move open POs to another supplier where you can."),
    (60, "Poor", "Call before the next PO; ask for firm ship dates."),
    (80, "Watch", "Chase open POs due within 7 days."),
    (90, "Reliable", "No action."),
]
RULE = ("On time in full: PO lines due before today that arrived in full by the PO's requested date, as a share of all "
        "lines due. Under 60% Very poor, 60 to 80 Poor (red), 80 to 90 Watch (amber), 90 or more Reliable (green).")
# The date a line is judged by. "requested" (the default, SCO's KPI SupplierOTIF): the PO's requested
# delivery date. "committed": the date the supplier committed to, the earliest committed arrival of
# the shipments carrying the line; a line with none keeps its requested date. The lines due are the
# same on both bases, so the two shares sit side by side on one count.
BASES = ("requested", "committed")


def _get(row, key):
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


def validate(standings=STANDINGS):
    bounds = [s[0] for s in standings]
    if bounds[0] != 0 or bounds != sorted(bounds) or len(set(bounds)) != len(bounds):
        raise ValueError("standings must start at 0 and rise without overlaps")


def standing(pct, standings=STANDINGS):
    """The standing for an OTIF %, or "No data" when the supplier has no line due."""
    if pct is None:
        return {"standing": "No data", "advice": ""}
    current = standings[0]
    for band in standings:
        if pct >= band[0]:
            current = band
    return {"standing": current[1], "advice": current[2]}


def committed_dates(shipments, shipment_lines):
    """Each PO line's committed date: the earliest committed arrival (committedTimeOfArrival)
    of the shipments carrying it. Lines on no shipment, or on shipments with none, are left out."""
    commit = {_get(s, "uid"): to_date(_get(s, "committedTimeOfArrival")) for s in shipments}
    out = {}
    for sl in shipment_lines:
        d = commit.get(_get(sl, "supplyShipmentId"))
        lid = _get(sl, "purchaseOrderLineId")
        if d and (lid not in out or d < out[lid]):
            out[lid] = d
    return out


def lines(shipments, shipment_lines, purchase_orders, po_lines, asof, basis="requested"):
    """Every PO line due by asof (its PO's requested date before asof): {"lineId",
    "supplierId", "due", "ordered", "onTime", "received", "otif"}. onTime: units delivered on
    or before the date the line is judged by (`basis`, see BASES); received: units delivered
    by asof."""
    if basis not in BASES:
        raise ValueError(f"basis must be one of {BASES}")
    asof = to_date(asof)
    po = {_get(p, "uid"): p for p in purchase_orders}
    delivered = {_get(s, "uid"): to_date(_get(s, "deliveredDateTime")) for s in shipments}
    committed = committed_dates(shipments, shipment_lines) if basis == "committed" else {}

    def judged_by(lid, p):
        return committed.get(lid) or (to_date(_get(p, "requestedDeliveryDate")) if p else None)

    on_time, received = defaultdict(float), defaultdict(float)
    for sl in shipment_lines:
        day = delivered.get(_get(sl, "supplyShipmentId"))
        if not day or day > asof:
            continue
        lid = _get(sl, "purchaseOrderLineId")
        qty = to_number(_get(sl, "quantityShipped"))
        received[lid] += qty
        by = judged_by(lid, po.get(_get(sl, "purchaseOrderId")))
        if by and day <= by:
            on_time[lid] += qty
    out = []
    for line in po_lines:
        p = po.get(_get(line, "purchaseOrderId"))
        due = to_date(_get(p, "requestedDeliveryDate")) if p else None
        if not due or due >= asof:
            continue
        lid, ordered = _get(line, "uid"), to_number(_get(line, "Quantity"))
        out.append({"lineId": lid, "supplierId": _get(p, "SupplierId"), "due": due, "ordered": ordered,
                    "onTime": on_time[lid], "received": received[lid],
                    "otif": ordered > 0 and on_time[lid] >= ordered})
    return out


def otif(suppliers, shipments, shipment_lines, purchase_orders, po_lines, asof, basis="requested"):
    """Per supplier: {"supplierId", "name", "linesDue", "linesOtif", "otifPct", "missedLate",
    "missedShort", "weeks"}. missedLate: in full by asof but after the due date; missedShort:
    not in full by asof. weeks: OTIF per week due, week 0 = the 7 days before asof."""
    asof_d = to_date(asof)
    names = {_get(s, "uid"): _get(s, "Name") for s in suppliers}
    acc = {sid: {"due": 0, "otif": 0, "late": 0, "short": 0, "weeks": defaultdict(lambda: [0, 0])} for sid in names}
    for l in lines(shipments, shipment_lines, purchase_orders, po_lines, asof, basis):
        a = acc.setdefault(l["supplierId"], {"due": 0, "otif": 0, "late": 0, "short": 0,
                                             "weeks": defaultdict(lambda: [0, 0])})
        w = a["weeks"][(asof_d - l["due"]).days // 7]
        a["due"] += 1
        w[0] += 1
        if l["otif"]:
            a["otif"] += 1
            w[1] += 1
        elif l["received"] >= l["ordered"]:
            a["late"] += 1
        else:
            a["short"] += 1
    out = []
    for sid in sorted(acc):
        a = acc[sid]
        pct = round(100.0 * a["otif"] / a["due"], 1) if a["due"] else None
        out.append({"supplierId": sid, "name": names.get(sid, sid), "linesDue": a["due"], "linesOtif": a["otif"],
                    "otifPct": pct, "missedLate": a["late"], "missedShort": a["short"],
                    "weeks": [{"week": n, "due": d, "otif": o, "otifPct": round(100.0 * o / d, 1)}
                              for n, (d, o) in sorted(a["weeks"].items())],
                    **standing(pct)})
    out.sort(key=lambda c: (c["otifPct"] is None, c["otifPct"] or 0))
    return out

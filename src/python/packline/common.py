"""What the board modules share: the snapshot day, column lookup, how an arrival is named,
and who acts on each "Do first" line and what they do."""

# The contest data is a snapshot as of Friday 11 Dec 2026 (CONTEST_DESCRIPTION.md),
# and the organisers said 11 Dec may be treated as today.
SNAPSHOT = "2026-12-11"
SHIP_WINDOW_DAYS = 21          # task 2: "within the next 3 weeks"
OPEN_SALES_STATUSES = {"Open", "PartialShip"}


def _g(row, key):
    """Column lookup that ignores case, since SQL and CSV spell some names differently."""
    if key in row:
        return row[key]
    low = key.lower()
    for k, v in row.items():
        if k.lower() == low:
            return v
    return None


# How Sam names a PO on the phone. SCO's PO record holds a field for the supplier's own
# order number (sourceOrderId), but the contest data leaves it empty on every PO, and SCO's
# uid means nothing to a supplier. So a PO is named by what both sides have on paper: the day
# it was placed and its value ("5 Dec PO ($450)"), with its due day when one supplier has
# two such POs. Filled by name_pos each time the data is read (csvdata.load, scdata.load).
PO_NAMES = {}
_MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


def _short_day(iso):
    return f"{int(iso[8:10])} {_MONTHS[int(iso[5:7]) - 1]}" if iso and len(iso) >= 10 else "an unknown day"


def name_pos(purchase_orders):
    """PO uid -> how Sam says it (PO_NAMES). The supplier's own number when SCO holds one."""
    from collections import Counter
    key = lambda p: (_g(p, "SupplierId") or _g(p, "supplierId"), (_g(p, "orderPlacedDate") or "")[:10],
                     round(float(_g(p, "OrderValue") or 0), 2))
    seen = Counter(key(p) for p in purchase_orders)
    # Added to, not cleared: uids are unique, and a test or a second load of other rows keeps the first names.
    for p in purchase_orders:
        own = (_g(p, "sourceOrderId") or "").strip()
        if own:
            PO_NAMES[_g(p, "uid")] = f"PO {own}"
            continue
        sup, placed, value = key(p)
        due = f", due {_short_day((_g(p, 'requestedDeliveryDate') or '')[:10])}" if seen[(sup, placed, value)] > 1 else ""
        PO_NAMES[_g(p, "uid")] = f"{_short_day(placed)} PO (${value:,.0f}{due})"
    return PO_NAMES


def po_name(uid):
    """'5 Dec PO ($450)' (PO_NAMES); 'a PO' if the data was not read through a loader."""
    return PO_NAMES.get(uid or "", "a PO") if uid else "no PO"


def po_names(purchase_orders, supplier_id=None):
    """{uid: name} for the screens' labels (format.ts shipRef): every PO but the closed ones;
    with supplier_id, every PO of that supplier (its late deliveries are on closed POs)."""
    if supplier_id is not None:
        return {_g(p, "uid"): po_name(_g(p, "uid")) for p in purchase_orders
                if (_g(p, "SupplierId") or _g(p, "supplierId")) == supplier_id}
    return {_g(p, "uid"): po_name(_g(p, "uid")) for p in purchase_orders if (_g(p, "orderStatus") or "") != "Closed"}


def ship_ref(c):
    """How a supplier or carrier knows an arrival: its PO (po_name), then, for a shipment on
    its way, the carrier and the tracking number when SCO has one:
    '5 Dec PO ($450) by DHL'. No SCO record ids: they mean nothing on the phone."""
    po = c.get("poId") or (c.get("poIds") or [None])[0]
    ref = po_name(po)
    if c.get("kind", "shipment") == "shipment" and c.get("shipmentId"):
        track = f", tracking {c['tracking']}" if c.get("tracking") else ""
        ref += f" by {c.get('carrier') or 'carrier'}{track}"
    return ref


# Who acts on each line, and what they do. Each line is also an SCO issue (uid below),
# so the owner and the next step travel with it into SCO.
OWNER = {"short": "Purchasing", "chase": "Purchasing", "call": "Sam", "pull": "Warehouse floor", "expiring": "Sam",
         "late": "Dispatch", "damp": "Warehouse floor"}


# What to do about damp air, in one wording for every screen and SCO issue that says it: the
# plan card's step, the Weather page, the damp-air issue, its SOP option and the zone issue.
DAMP_STEP = "Keep dock doors shut and cover candy and cookies."
# Humidity inside from the forecast is a model (outdoor air brought to the warehouse's
# temperature), not a reading: every figure of it says so on its face.
ESTIMATED = "estimated from forecast"
# How the modelled inside humidity is labelled where Sam sees its number (the damp card's face,
# its SCO issue, the Weather page): the estimate is a worst case, as weather.estimate_line says.
WORST_CASE = "Worst case"
DAMP_MORE = "While receiving, use one door and shut it between trucks; move soft goods off the outer wall."
# Sam's setting "The chocolate room has a dehumidifier or air conditioning" (off by default,
# as the estimate assumes none): the estimate is then likely too damp, so a spell that only
# the forecast shows is one severity lower and the card asks for a meter reading first.
DEHUMIDIFIER_NOTE = ("Your dehumidifier or air conditioning likely keeps the room drier than this.",
                     "Type in a meter reading on Weather to confirm.")
DEHUMIDIFIER_STEP = "Check the chocolate room with your meter and type the reading in on Weather."


NEXT_STEP = {
    "short": "Chase the overdue shipment (carrier, shipment id) or PO for a firm date; if what is due within 7 days does not cover the gap, order now.",
    "chase": "Ask each supplier or carrier for a new date; log what they say with Call on the supplier.",
    "call": "Call the supplier, confirm ship dates of the POs due this week, part-shipped balances too; log the call.",
    "pull": "Use the pull list on Lots; book the lots as write-off.",
    "expiring": "Mark down the lots in the order on the Issues page (soonest expiry, then value); pack the lots at their alert date first.",
    "late": "Ship the oldest late store orders first; tell the stores the new date.",
    "damp": f"{DAMP_STEP} {DAMP_MORE}",
}


def split_first(text):
    """(first sentence, the rest) of a line, at the first sentence end (not after "Nut Co.")."""
    import re
    parts = re.split(r"(?<=[.!?])(?<!Co\.)\s+(?=[A-Z])", (text or "").strip(), maxsplit=1)
    return parts[0], (parts[1] if len(parts) > 1 else "")


# SCO's Business KPI thresholds behind the plan's cards (kpi/*.json; tests/test_board.py keeps
# them equal): (watching, warning, higher is worse). A card's severity and badge follow its
# KPI's level, so the Plan and SCO agree (panel 57: 82 late orders, past the warning of 50,
# had no badge).
KPI_THRESHOLDS = {"LateStoreOrders": (20, 50, True), "StockExpiringRate": (10, 25, True),
                  "SupplierOTIF": (90, 80, False)}


def kpi_level(name, value):
    """1 at the KPI's warning level or past it (High), 2 at its watching level (Watch), 3 under
    it; None without a value."""
    if value is None:
        return None
    watch, warn, up = KPI_THRESHOLDS[name]
    past = (lambda t: value >= t) if up else (lambda t: value <= t)
    return 1 if past(warn) else 2 if past(watch) else 3

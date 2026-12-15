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


def ship_ref(c):
    """How a supplier or carrier knows an arrival: its PO number first, then, for a shipment
    on its way, the carrier with SCO's shipment id and the tracking number when SCO has one:
    'PO 2f68421d (FedEx d9882c88)'. The ids are the first 8 characters, as on every page."""
    po = c.get("poId") or (c.get("poIds") or [None])[0]
    ref = f"PO {po[:8]}" if po else "no PO"
    if c.get("kind", "shipment") == "shipment" and c.get("shipmentId"):
        track = f", tracking {c['tracking']}" if c.get("tracking") else ""
        ref += f" ({c.get('carrier') or 'carrier'} {c['shipmentId'][:8]}{track})"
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
DAMP_MORE = "While receiving, use one door and shut it between trucks; move soft goods off the outer wall."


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

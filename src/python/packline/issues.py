"""Each "Do first" line as an SCO issue: its uid and the body SCO's issue API takes."""

from .dates import to_date


# The prefix of a line's uid: "DO-"; in the ObjectScript tests' sandbox, their own (set by
# Packline.Board for its process, so the tests' lines are never the reviewer's).
LINE = "DO-"


def action_uid(kind, ref, asof):
    """The SCO issue uid of one "Do first" line: the same line on the same day is one issue."""
    return f"{LINE}{to_date(asof).isoformat()}-{kind}" + (f"-{ref}" if ref else "")


def damp_uid(spell, location="LOC-WARE-001"):
    """The SCO issue of one damp spell: the one Packline.Humidity found by the spell's time
    window ("issue"), else the uid a new issue for it gets (HUM-<location>-<start>)."""
    return spell.get("issue") or f"HUM-{location}-" + spell["start"].replace(":", "")


def line_issues(kind, ref, asof, humidity):
    """The SCO issues one "Do first" line stands for. A line about an event that already has
    its own issue points at it instead of filing it again: the damp line at its damp-spell
    issue. The expiring line stands for the mark-down issues SCO's StockExpiringRate KPI
    raises, one per lot; their uids are SCO's, filled in by Packline.Board on the stack."""
    if kind == "damp" and humidity and humidity.get("spells"):
        # A zone reading damp now: the card is that zone's spell issue first (High), then the
        # forecast's watch issue.
        from .zones import act_now
        threshold = humidity.get("threshold") or (humidity.get("rule") or {}).get("threshold") or 65
        now = humidity.get("actNow") or act_now(humidity.get("fromReadings"), threshold) or {}
        mine = [m["issue"] for m in humidity.get("measured") or ()
                if now and m.get("issue") and m.get("zoneId") == now.get("zoneId")
                and m["start"] <= now["time"][:16] <= m["end"]]
        return mine[-1:] + [damp_uid(humidity["spells"][0])]
    if kind == "expiring":
        return []
    return [action_uid(kind, ref, asof)]


def damp_severity(peak, dehumidifier=False):
    """One rule for a damp spell's severity, wherever it shows: the SCO issue its KPI raised
    (zones.spell_issue, the Issues page) and the plan's damp card. An estimate alone is a watch
    (2), one level under high: only a real reading at the threshold or over makes it high
    (zones.damp_level). dehumidifier: Sam's setting says the room has a dehumidifier or air
    conditioning, so the estimate is likely too damp: one level lower again (low). A spell a
    meter or sensor measured never passes it."""
    return 3 if dehumidifier else 2


SEVERITY = {"short": 1, "chase": 2, "call": 2, "pull": 2, "expiring": 2, "late": 2, "damp": 2}


LABEL = {"short": "Short on the shelf", "chase": "Overdue shipments", "call": "Supplier", "pull": "Pull expired stock",
         "expiring": "Expiring soon", "late": "Late store orders", "damp": "Weather"}


SCO_DESCRIPTION = 128   # SC_Data.Issue.description, characters


SCO_ISSUE_DATA = 512    # SC_Data.Issue.issueData


def fit(text, n=SCO_DESCRIPTION):
    """Cut at a word so it fits SCO's description (128 characters), with an ellipsis."""
    if len(text) <= n:
        return text
    return text[:n - 1].rsplit(" ", 1)[0].rstrip(",;:") + "…"


def sco_description(label, text, n=SCO_DESCRIPTION):
    """What fits SCO's description whole, so it reads as a sentence in SCO too: the label and
    the text; else the text alone; else its first whole sentences; else its first clause
    (up to a ";"); only then a cut with an ellipsis."""
    import re
    for whole in ((f"{label}: {text}",) if label else ()) + (text,):
        if len(whole) <= n:
            return whole
    out = ""
    for s in re.split(r"(?<=[.!?])(?<!Co\.)\s+(?=[A-Z])", text):   # not after "Nut Co."
        if len((out + " " + s).strip()) > n:
            break
        out = (out + " " + s).strip()
    if out:
        return out
    first = text.split("; ")[0].rstrip(".") + "."
    return first if len(first) <= n else fit(text, n)


def action_issue(item):
    """The SCO issue body for one "Do first" line (POST /api/SC/scdata/v1/issues). The
    description is whole sentences that fit SCO's field; the full line, when longer, is in
    issueData ("text"), which Packline's Issues page shows."""
    import json
    obj = {"short": "Product", "call": "Supplier"}.get(item["kind"], "Location")
    desc = sco_description(LABEL[item["kind"]], item["text"])
    data = {"owner": item["owner"], "nextStep": item["nextStep"], "raisedBy": "Packline"}
    if desc != item["text"] and not desc.startswith(f"{LABEL[item['kind']]}: "):
        data["text"] = item["text"]
        # issueData holds 512 characters: the next step keeps its first whole sentences.
        room = SCO_ISSUE_DATA - len(json.dumps(dict(data, nextStep="")))
        data["nextStep"] = sco_description("", item["nextStep"], room)
    return {"uid": item["uid"], "description": desc,
            "severity": item.get("severity") or SEVERITY[item["kind"]], "impactedObjectType": obj,
            "impactedObjectId": (item["ref"] if obj != "Location" else None) or "LOC-WARE-001", "triggerType": "API",
            "triggerObjectId": "PacklineDoFirst", "issueData": json.dumps(data)}

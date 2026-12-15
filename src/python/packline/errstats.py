"""Error stats for an interoperability production: how many errors and warnings, of which
kind, from which component, out of how many messages. InterSystems Ideas DPI-I-772
(https://ideas.intersystems.com/ideas/DPI-I-772): instead of opening each logged error one by
one, count them by kind.

Two log entries are the same kind when their texts differ only in numbers, ids, quoted
values and web addresses (error codes stay): "fetch failed: http://a:8080 timed out after 20 s" and
"fetch failed: http://b:8080 timed out after 15 s" are one kind, counted twice.
Packline.ProductionErrors reads the production's event log (Ens_Util.Log) and message
headers (Ens.MessageHeader) and calls stats() here.
"""
import re

from . import plain

_URL = re.compile(r"\b[a-z][a-z0-9+.-]*://\S+", re.I)
_QUOTED = re.compile(r"'[^']*'|\"[^\"]*\"")
_HEX = re.compile(r"\b(?=[0-9a-f-]*\d)[0-9a-f]{6,}(?:-[0-9a-f]{2,})*\b", re.I)
# Error codes ("ERROR #5001", "[Errno 111]") stay: a different code is a different kind.
_NUM = re.compile(r"(?<![#\d])(?<!Errno )(?<!Errno -)\d+(?:[.,:]\d+)*")


# IRIS wraps a Python exception in two prefixes; what follows them says what went wrong.
_WRAP = re.compile(r"^(?:ERROR #\d+: )?(?:ObjectScript error: )?(?:<PYTHON EXCEPTION> \*?)?(?:<class '([\w.]+)'>: )?")


def label(text):
    """What a person reads: the error without IRIS's wrapping, and its code apart.
    ("ERROR #5002: ObjectScript error: <PYTHON EXCEPTION> *<class 'urllib.error.URLError'>:
    <urlopen error ...>" -> ("URLError: <urlopen error ...>", "5002"))."""
    t = text or ""
    code = re.match(r"ERROR #(\d+)", t)
    m = _WRAP.match(t)
    rest = t[m.end():] if m else t
    exc = m.group(1).rsplit(".", 1)[-1] + ": " if m and m.group(1) else ""
    return (exc + rest).strip() or t, code.group(1) if code else None


# What Sam reads on the Weather page instead of the raw text (kept in "label" for the API).
_SAID = [
    (re.compile(r"urlopen|URLError|Connection refused|Name or service not known|timed out|HTTP Error 5"
                r"|TCP/IP socket|SSL/TLS|ErrOutConnect|HTTP 5\d\d from|weather source answered with no", re.I),
     "Weather site did not answer, so the last forecast was kept."),
    (re.compile(r"open user transaction", re.I),
     "SCO's scheduler found a half-finished save and finished it. Nothing to do."),
]


def said(text, component=None):
    """A plain sentence for a logged error or warning; the raw text stays in the API."""
    for pattern, sentence in _SAID:
        if pattern.search(text or ""):
            return sentence
    return f"{component or 'A part of SCO'} logged a problem. Details are in the API."


def kind(text):
    """The text with what varies from one occurrence to the next taken out."""
    t = _URL.sub("<url>", text or "")
    t = _QUOTED.sub("'…'", t)
    t = _HEX.sub("<id>", t)
    t = _NUM.sub("#", t)
    t = " ".join(t.split())
    return t[:160] if t else "(no text)"


# The production component that fetches the forecast every hour (Packline.HumidityService);
# the "Check the forecast now" button logs its failures under the same name.
WEATHER_SERVICE = "Packline.HumidityService"


def _stamp(t):
    """A log time ("2026-12-10 11:00:12") or a fetch time ("2026-12-10T13:00:05Z") as one
    comparable UTC text."""
    return (t or "").replace("T", " ").replace("Z", "")[:19]


def weather_check(entries, fetched=None, days=7, service=WEATHER_SERVICE):
    """What the error counts mean for Sam's damp-air warning, in his words: is the hourly
    weather check working, so the warning is current, or failing, so it rests on an older
    forecast, and what to do then. entries: the event log rows (as stats takes them); fetched:
    when a forecast last came in (UTC). Failures after that fetch are the current run of them.
    Returns {"state": "working" | "recovered" | "failing", "failed", "inRow", "text"}."""
    failed = sorted(_stamp(e.get("time")) for e in entries
                    if e.get("type") == "error" and e.get("component") == service)
    last_ok = _stamp(fetched)
    in_row = [t for t in failed if not last_ok or t > last_ok] if failed else []
    if failed and (not last_ok or in_row):
        n = len(in_row) or len(failed)
        text = (f"Not working: the last {plain.count(n, 'weather check')} could not get the forecast, "
                "so the damp-air warning uses an older forecast. Press Check the forecast now; "
                "if it fails again, tell IT.")
        return {"state": "failing", "failed": len(failed), "inRow": n, "text": text}
    if failed:
        text = (f"Working: {plain.count(len(failed), 'weather check')} failed in the last "
                f"{plain.count(days, 'day')}, but the latest got the forecast, so the damp-air warning is current.")
        return {"state": "recovered", "failed": len(failed), "inRow": 0, "text": text}
    return {"state": "working", "failed": 0, "inRow": 0,
            "text": f"Working: every weather check in the last {plain.count(days, 'day')} got the forecast, so the damp-air warning is current."}


def stats(entries, messages=0, errored=0, days=7, fetched=None):
    """entries: [{"component", "type" ("error" or "warning"), "text", "time"}] from the event
    log; messages and errored: message headers in the same days, and how many are marked as
    errors; fetched: when a forecast last came in (UTC), for the line Sam reads (weather_check).
    Returns the counts and one group per component and kind, most frequent first."""
    groups = {}
    for e in entries:
        key = (e.get("component") or "(no component)", e["type"], kind(e.get("text")))
        g = groups.setdefault(key, {"component": key[0], "type": key[1], "kind": key[2], "count": 0,
                                    "first": e.get("time"), "last": e.get("time"), "example": e.get("text") or ""})
        g["count"] += 1
        if e.get("time"):
            if not g["first"] or e["time"] < g["first"]:
                g["first"] = e["time"]
            if not g["last"] or e["time"] > g["last"]:
                g["last"], g["example"] = e["time"], e.get("text") or ""
    for g in groups.values():
        g["label"], g["code"] = label(g["example"])      # the latest text of the kind, unwrapped
        g["said"] = said(g["example"], g["component"])
    rows = sorted(groups.values(), key=lambda g: (g["type"] != "error", -g["count"], g["component"], g["kind"]))
    errors = sum(g["count"] for g in rows if g["type"] == "error")
    warnings = sum(g["count"] for g in rows if g["type"] == "warning")
    kinds = len({(g["type"], g["kind"]) for g in rows if g["type"] == "error"})
    # Logged errors and failed messages are counted apart: a fetch that fails logs an error
    # but sends no message, so "2 errors" beside "no message failed" is not a contradiction.
    if errors:
        text = (f"{plain.count(errors, 'error')} logged in {plain.count(days, 'day')} "
                f"({plain.count(kinds, 'kind')}), {plain.count(warnings, 'warning')}.")
    else:
        text = f"No errors logged in {plain.count(days, 'day')}, {plain.count(warnings, 'warning')}."
    if not messages:
        text += " No messages inside SCO's production yet."
    elif errored:
        text += f" Separately, {plain.num(errored)} of {plain.count(messages, 'message')} inside SCO's production failed."
    else:
        text += f" Separately, all {plain.count(messages, 'message')} inside SCO's production went through."
    return {"days": days, "messages": messages, "erroredMessages": errored, "errors": errors,
            "warnings": warnings, "errorKinds": kinds, "groups": rows, "text": text,
            "weatherCheck": weather_check(entries, fetched, days)}

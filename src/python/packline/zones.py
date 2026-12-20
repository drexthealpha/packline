"""The warehouse's zone sensors: hourly humidity readings a real sensor sends to
POST /packline/zones/readings, kept in SCO's custom object ZoneReading (Packline.Zones).

Setup loads only Packline's generated sample readings (samples.py, source "sample"): they are
shown apart, labelled as samples, and never count for an hour, raise an issue or calibrate a
zone. Real readings (a sensor, or a meter reading Sam types in) do: a storage zone's reading
counts for its hour instead of the estimate, and three damp readings in a row raise that zone's
own SCO issue. Card: docs/DATASET.md.
"""
from datetime import datetime, timedelta

from . import plain, weather
from .common import DAMP_MORE, DAMP_STEP, DEHUMIDIFIER_STEP

LOCATION = weather.HOME       # offline default; on the stack, Packline.Humidity.Home()

# The warehouse's zones: id, name, what is stored there. A sensor may send any zone id; these
# get their names and what to check.
ZONES = [
    ("DOCK", "Receiving dock", "pallets before put-away"),
    ("CANDY", "Candy aisle", "candy"),
    ("COOKIE", "Cookie aisle", "cookie and gingerbread"),
    ("CHOC", "Chocolate room", "chocolate"),
]


READING_EXAMPLE = '{"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 71, "temperatureC": 14.8}'

# How a reading was taken (ZoneReading.source): sent by a sensor, or typed in on the Weather
# page from a handheld humidity meter, the check warehouses do by hand without sensors. Both
# go the same way: a storage zone's reading counts for its hour instead of the estimate.
SOURCES = ("sensor", "meter")
SOURCE_WORDS = {"sensor": "sensor", "meter": "your meter reading"}


def readings_from(body, location=LOCATION):
    """A real sensor feed (POST /packline/zones/readings): one reading or a list of them, as
    ZoneReading rows, or the reason they cannot be saved. Each is {"zone", "time" (warehouse
    local, to the hour), "humidity" (%), "temperatureC" (optional), "source" (optional: "sensor",
    the default, or "meter" for a reading typed in from a handheld meter)}. A row's uid is its
    zone and hour, so a second reading for the same hour replaces the first."""
    import re
    items = body if isinstance(body, list) else [body]
    if not items or len(items) > 1000:
        return None, "send one reading or a list of 1 to 1000, e.g. " + READING_EXAMPLE
    names = {z[0]: z[1] for z in ZONES}
    rows = []
    for n, r in enumerate(items, 1):
        where = f"reading {n}: " if len(items) > 1 else ""
        if not isinstance(r, dict):
            return None, f"{where}each reading is a JSON object, e.g. {READING_EXAMPLE}"
        zone = str(r.get("zone") or "").strip().upper()
        if not re.fullmatch(r"[A-Z0-9_]{1,32}", zone):
            return None, f"{where}zone is missing or not a zone id (letters, digits, _), e.g. {READING_EXAMPLE}"
        m = re.fullmatch(r"(\d{4}-\d{2}-\d{2})[ T](\d{2}):(\d{2})(:\d{2}(\.\d+)?)?", str(r.get("time") or "").strip())
        try:
            hour = datetime.strptime(f"{m.group(1)} {m.group(2)}", "%Y-%m-%d %H") if m else None
        except ValueError:
            hour = None
        if hour is None:
            return None, f"{where}time must be warehouse local time like 2026-12-11 07:00, e.g. {READING_EXAMPLE}"
        rh, tc = r.get("humidity"), r.get("temperatureC")
        if isinstance(rh, bool) or not isinstance(rh, (int, float)) or not 0 <= rh <= 100:
            return None, f"{where}humidity must be a number from 0 to 100 (%), e.g. {READING_EXAMPLE}"
        if tc is not None and (isinstance(tc, bool) or not isinstance(tc, (int, float)) or not -40 <= tc <= 60):
            return None, f"{where}temperatureC must be a number from -40 to 60, or left out, e.g. {READING_EXAMPLE}"
        src = str(r.get("source") or "sensor").strip().lower()
        if src not in SOURCES:
            return None, f"{where}source must be sensor or meter (a handheld meter reading), or left out, e.g. {READING_EXAMPLE}"
        rows.append({"uid": f"{zone}-{hour:%Y%m%d%H}", "zoneId": zone, "zoneName": names.get(zone, zone),
                     "locationId": location, "readingTime": f"{hour:%Y-%m-%d %H}:00:00",
                     "relativeHumidity": int(round(rh)), "temperatureC": None if tc is None else round(float(tc), 1),
                     "source": src})
    return rows, None


CSV_EXAMPLE = "zone,time,humidity,temperatureC\nCANDY,2026-12-11 08:00,72,15.0"


def readings_from_csv(text, location=LOCATION):
    """A CSV file of readings, as a sensor logger or a meter log exports it, for the file
    source of SCO's Data Integration pipeline Readings (Packline.Integration.BS.ReadingsFileService):
    a header row naming the columns (zone, time, humidity; temperatureC and source if there),
    then one reading per row. Returns (rows, None) as readings_from does, or (None, reason);
    a file with one bad row loads nothing, so a half-read file never counts."""
    import csv
    import io
    lines = [l for l in (text or "").lstrip("﻿").splitlines() if l.strip()]
    if len(lines) < 2:
        return None, "the file needs a header row and at least one reading, e.g. " + CSV_EXAMPLE.replace("\n", " / ")
    reader = csv.DictReader(io.StringIO("\n".join(lines)))
    head = {(h or "").strip().lower(): h for h in reader.fieldnames or ()}
    missing = [c for c in ("zone", "time", "humidity") if c not in head]
    if missing:
        return None, "the header row has no " + ", ".join(missing) + " column, e.g. " + CSV_EXAMPLE.splitlines()[0]
    col = lambda r, name: (r.get(head[name]) or "").strip() if name in head else ""
    items = []
    for n, r in enumerate(reader, 2):
        try:
            rh = float(col(r, "humidity"))
            tc = col(r, "temperaturec")
            tc = float(tc) if tc else None
        except ValueError:
            return None, f"row {n}: humidity and temperatureC must be numbers"
        items.append({"zone": col(r, "zone"), "time": col(r, "time"), "humidity": rh, "temperatureC": tc,
                      "source": col(r, "source") or "sensor"})
    import re
    rows, err = readings_from(items, location)
    if rows:
        return rows, None
    # "reading 2: ..." is the file's row 3 (the header is row 1); a one-row file says "row 2".
    m = re.match(r"reading (\d+): ", err or "")
    return None, (f"row {int(m.group(1)) + 1}: " + err[m.end():]) if m else ("row 2: " + (err or ""))


NO_SENSORS = "No readings yet. Damp-air alerts use the forecast estimate."


def feed_state(rows):
    """"none" before any sensor has sent a reading, then "yours"."""
    return "yours" if rows else "none"


def estimate_check(rows, estimate):
    """The forecast estimate checked against real readings: for each storage-zone reading whose
    hour also has an estimate (estimate: {"time", "inRH"} rows, Packline.Humidity.Rows), the two
    side by side, averaged. None when no hour has both, as on a fresh install."""
    est = {e["time"][:13].replace(" ", "T"): e["inRH"] for e in estimate or () if e.get("inRH") is not None}
    keep = {z[0] for z in ZONES if z[0] != "DOCK"}
    pairs = [(int(r["relativeHumidity"]), est[k]) for r in rows
             if r["zoneId"] in keep and r.get("relativeHumidity") not in (None, "")
             and (k := str(r["readingTime"])[:13].replace(" ", "T")) in est]
    if not pairs:
        return None
    read = round(sum(m for m, _ in pairs) / len(pairs))
    guess = round(sum(e for _, e in pairs) / len(pairs))
    gap = max(abs(m - e) for m, e in pairs)
    how = ("the same" if read == guess
           else f"{plain.count(abs(read - guess), 'point')} {'low' if guess < read else 'high'}")
    return {"hours": len(pairs), "read": read, "estimate": guess, "largestGap": gap,
            "text": f"Estimate check, {plain.count(len(pairs), 'hour')}: your readings {read}%, the estimate {guess}%, {how}."}


# ------------------------------------------------- readings first, the estimate second
# Once real readings exist for a storage zone, every place that shows the damp-air figure (the
# plan's card, the SCO issue, the Weather page, the dashboard) shows the measured figure first,
# and the warning is rated by it against the threshold (damp_level). Where 3 or more hours have
# both a reading and an estimate, the readings also say how far off the estimate ran there (the
# gap, in points), in one plain line (gap_text). The gap does not move the forecast's figure: a
# gap seen at 42% does not carry over to 94% (humidity stops at 100%, and three hours are too
# few to calibrate on), so the forecast stays a labelled estimate. The estimate still says when
# the damp air comes; the readings say how damp it is now.
MIN_PAIRED = 3


def _hour_key(t):
    return str(t)[:13].replace(" ", "T")


def from_readings(rows, estimate=None):
    """What the real readings say, per storage zone: the last reading and the highest (measured),
    and, with MIN_PAIRED hours that also have an estimate, the gap (readings minus estimate, in
    points, averaged). rows: SC_Data.ZoneReading rows; estimate: {"time", "inRH"} hours.
    None without real readings in a storage zone (a fresh install: the samples never count)."""
    keep = {z[0] for z in STORAGE}
    rows = [r for r in rows or () if not is_sample(r) and r.get("zoneId") in keep
            and r.get("relativeHumidity") not in (None, "")]
    if not rows:
        return None
    est = {_hour_key(e["time"]): e["inRH"] for e in estimate or () if e.get("inRH") is not None}
    names = {z[0]: z[1] for z in ZONES}
    out = []
    for zid in [z[0] for z in STORAGE]:
        rs = sorted((r for r in rows if r["zoneId"] == zid), key=lambda r: str(r["readingTime"]))
        if not rs:
            continue
        last = rs[-1]
        pairs = [(int(r["relativeHumidity"]), est[k]) for r in rs if (k := _hour_key(r["readingTime"])) in est]
        gap = (round(sum(m for m, _ in pairs) / len(pairs) - sum(e for _, e in pairs) / len(pairs))
               if len(pairs) >= MIN_PAIRED else None)
        how = last.get("source") or "sensor"
        out.append({"zoneId": zid, "name": names.get(zid, zid), "readings": len(rs),
                    "last": {"time": _hour_key(last["readingTime"]) + ":00", "rh": int(last["relativeHumidity"]),
                             "from": SOURCE_WORDS.get(how, how)},
                    "peak": max(int(r["relativeHumidity"]) for r in rs), "paired": len(pairs), "gap": gap})
    top = max(out, key=lambda z: (z["last"]["rh"], -out.index(z)))
    return {"zones": out, "top": top["zoneId"], "measured": top["last"]["rh"], "text": measured_text(top)}


def measured_text(z):
    """"Candy aisle: 72% measured Fri 11 Dec, 10:00 (sensor)."."""
    return f"{z['name']}: {z['last']['rh']}% measured {plain.at(z['last']['time'])} ({z['last']['from']})."


def top_zone(fr):
    """The zone whose figure leads (the dampest last reading), or None."""
    return next((z for z in (fr or {}).get("zones", ()) if z["zoneId"] == fr.get("top")), None)


def gap_text(z):
    """How far the estimate ran from the readings, in one plain line: "Your candy aisle readings
    ran 30 points above the estimate (3 hours), so it may be low there.". The
    forecast's figure itself is left as it is. None without a gap."""
    if not z or z.get("gap") is None:
        return None
    hours = plain.count(z["paired"], "hour")
    if z["gap"] == 0:
        return f"Your {z['name'].lower()} readings matched the estimate ({hours})."
    way, guess = ("above", "low") if z["gap"] > 0 else ("below", "high")
    return (f"Your {z['name'].lower()} readings ran {plain.count(abs(z['gap']), 'point')} {way} the estimate "
            f"({hours}), so it may be {guess} there.")


# A reading counts as "now" for this long after it was taken (the Mon 14 Dec preview
# said "Damp air now" from a Fri 11 Dec 07:00 reading).
NOW_HOURS = 12


def act_now(fr, threshold=weather.DEFAULT_THRESHOLD, now=None):
    """A zone whose last real reading is at the damp line or over is damp now: the precautions
    are for now, not for the forecast spell's start. The damp card, its SCO issue, the issue's
    SOP and the Weather page all say it from here, so they agree. Returns {"zoneId", "zone",
    "rh", "time", "step", "when", "text"}, or None (no reading, or the last one under the line:
    then the forecast spell's start is the deadline)."""
    z = top_zone(fr)
    if not z or z["last"]["rh"] < threshold:
        return None
    if now:
        from datetime import datetime, timedelta
        try:
            if datetime.fromisoformat(str(z["last"]["time"])[:16]) < datetime.fromisoformat(str(now)[:16]) - timedelta(hours=NOW_HOURS):
                return None
        except ValueError:
            pass
    name, rh, at = z["name"].lower(), z["last"]["rh"], plain.at(z["last"]["time"])
    return {"zoneId": z["zoneId"], "zone": z["name"], "rh": rh, "time": z["last"]["time"],
            "step": f"Now: {DAMP_STEP[0].lower()}{DAMP_STEP[1:]}",
            "when": f"Do it now: the {name} read {rh}% at {at}.",
            "text": f"Damp now: the {name} read {rh}% at {at}. {DAMP_STEP[:-1]} now."}


def damp_level(peak, fr, threshold=weather.DEFAULT_THRESHOLD, dehumidifier=False):
    """The damp-air warning's severity (1 high, 2 normal, 3 low). Real readings lead: a storage
    zone whose last reading is at the threshold or over is damp now, so high. Otherwise the
    forecast's estimated peak rates it (issues.damp_severity); Sam's dehumidifier setting lowers
    only an estimate no reading has checked. peak: the forecast spell's peak, or None."""
    from .issues import damp_severity
    measured = (fr or {}).get("measured")
    if measured is not None and measured >= threshold:
        return 1
    if peak is None:
        return 2
    return damp_severity(peak, dehumidifier and not fr)


SAMPLE = "sample"       # ZoneReading.source of Packline's generated sample readings (samples.py)


def is_sample(r):
    return (r.get("source") or "") == SAMPLE


def sample_view(rows, estimate=None, dehumidifier=False):
    """The generated sample readings, apart from the real ones: per zone the hours, the range and
    the temperature, and the chocolate room's sample beside the estimate for the same hours (the
    estimate is for that room). None when there are none."""
    rows = [r for r in rows if is_sample(r)]
    if not rows:
        return None
    names = {z[0]: z[1] for z in ZONES}
    order = [z[0] for z in ZONES]
    by = {}
    for r in rows:
        by.setdefault(r["zoneId"], []).append(r)
    out = []
    for zid in sorted(by, key=lambda z: order.index(z) if z in order else len(order)):
        rh = [int(r["relativeHumidity"]) for r in by[zid]]
        temps = {float(r["temperatureC"]) for r in by[zid] if r.get("temperatureC") not in (None, "")}
        out.append({"zoneId": zid, "name": names.get(zid, zid), "hours": len(rh), "low": min(rh), "high": max(rh),
                    "average": round(sum(rh) / len(rh)), "tempC": min(temps) if temps else None})
    times = sorted(str(r["readingTime"])[:16].replace(" ", "T") for r in rows)
    est = {e["time"][:13].replace(" ", "T"): e["inRH"] for e in estimate or () if e.get("inRH") is not None}
    pairs = [(int(r["relativeHumidity"]), est[k]) for r in by.get("CHOC", ())
             if (k := str(r["readingTime"])[:13].replace(" ", "T")) in est]
    check = None
    if pairs:
        read = round(sum(m for m, _ in pairs) / len(pairs))
        guess = round(sum(e for _, e in pairs) / len(pairs))
        top = max(m for m, _ in pairs), max(e for _, e in pairs)
        check = {"hours": len(pairs), "read": read, "estimate": guess, "readPeak": top[0], "estimatePeak": top[1],
                 "text": (f"Chocolate room, {plain.count(len(pairs), 'hour')}: the sample peaks at {top[0]}%, "
                          f"the estimate at {top[1]}%. "
                          + ("With your dehumidifier setting on, the sample's air is held at 55% or less." if dehumidifier
                             else "Both assume no dehumidifier, so they agree by design: only a meter reading tests the estimate."))}
    return {"rows": len(rows), "from": times[0], "to": times[-1], "zones": out, "check": check,
            "label": "Generated sample readings, not a real site's sensors. They raise no issue."}


def summary(rows, threshold=weather.DEFAULT_THRESHOLD, min_hours=weather.MIN_HOURS, last=None, estimate=None, dehumidifier=False):
    """Per zone: the last reading, hours at the threshold or more, and the damp spells
    (min_hours or more in a row at the threshold, the forecast's rule, measured here),
    each with what to check. rows: readings as SC_Data.ZoneReading gives them (sent by a sensor,
    or typed in from a handheld meter: source). estimate: the forecast estimate's hours, for the
    check of it against the readings (estimate_check). feed: how many hours there are, how many of them
    each way, when the last one came, and the state."""
    sample = sample_view(rows, estimate, dehumidifier)
    rows = [r for r in rows if not is_sample(r)]      # the samples are shown apart, and count for nothing
    sent = last
    state = feed_state(rows)
    stored = {z[0]: z[2] for z in ZONES}
    by_zone = {}
    for r in sorted(rows, key=lambda r: (r["zoneId"], r["readingTime"])):
        by_zone.setdefault(r["zoneId"], []).append(r)
    zones, first, last = [], None, None
    for zid, rs in by_zone.items():
        hourly = [{"time": r["readingTime"][:16].replace(" ", "T"), "inRH": int(r["relativeHumidity"])} for r in rs]
        spells = [{k: s[k] for k in ("start", "end", "hours", "peak")} for s in weather.damp_spells(hourly, threshold, min_hours)]
        storage = zid != "DOCK"
        for s in spells:
            when = plain.span(s["start"], plain.hour_after(s["end"]))
            s["text"] = (f"{when}, peak {s['peak']}%: check the {stored.get(zid, 'stock')} cases put away that day."
                         if storage else f"{when}, peak {s['peak']}%: move pallets in from the dock sooner.")
        lr = rs[-1]
        # Where the last number comes from, said plainly beside it (an older install's rows
        # carry no source: a sensor sent them).
        how = lr.get("source") or "sensor"
        zones.append({"zoneId": zid, "name": rs[0]["zoneName"], "stores": stored.get(zid, ""), "storage": storage,
                      "readings": len(rs), "last": {"time": hourly[-1]["time"], "rh": int(lr["relativeHumidity"]),
                                                   "source": how, "from": SOURCE_WORDS.get(how, how),
                                                   # A sensor may send no temperature (SQL NULL reads as "").
                                                   "tempC": None if lr.get("temperatureC") in (None, "") else float(lr["temperatureC"])},
                      "hoursDamp": sum(1 for h in hourly if h["inRH"] >= threshold),
                      "peak": max(h["inRH"] for h in hourly), "spells": spells})
        first = min(first or hourly[0]["time"], hourly[0]["time"])
        last = max(last or hourly[-1]["time"], hourly[-1]["time"])
    order = [z[0] for z in ZONES]
    zones.sort(key=lambda z: order.index(z["zoneId"]) if z["zoneId"] in order else len(order))
    damp = [z for z in zones if z["storage"] and z["spells"]]
    if not zones:
        text = NO_SENSORS
    elif damp:
        text = "Damp inside: " + "; ".join(
            f"{z['name']} {plain.count(len(z['spells']), 'spell')}" for z in damp) + ". Check the stock stored there."
    else:
        text = f"No storage zone was at {threshold}% or more for {min_hours} hours."
    # The dock too, so its damp hours in the table are not left unexplained.
    for z in zones:
        if not z["storage"] and z["spells"]:
            text += (f" {z['name']}: {plain.count(len(z['spells']), 'damp spell')}, {z['hoursDamp']} damp hours,"
                     f" expected while the doors are open for receiving; move pallets in from the dock sooner.")
    meter = sum(1 for r in rows if r.get("source") == "meter")
    return {"threshold": threshold, "minHours": min_hours, "from": first, "to": last, "zones": zones, "text": text,
            "check": estimate_check(rows, estimate), "sample": sample,
            "feed": {"state": state, "yours": len(rows), "rows": len(rows), "last": sent,
                     "meter": meter, "sensor": len(rows) - meter}}


# ------------------------------------------------- the hours SCO's damp-air KPI reads
# SCO's KPI engine raises one issue per record of the KPI's base object that its condition
# picks (and never again for that record once the issue is closed). So the damp-air KPI reads
# one record per hour and place, in SCO's custom object InsideHumidity: each storage zone's
# sensor reading, and the warehouse's estimate from the forecast (outdoor air warmed to the
# warehouse's temperature) as zone ALL. The cube marks the first hour of each damp spell
# (damp_keys); the KPI's condition picks those hours, so each spell is one SCO issue.
ESTIMATE = "ALL"
ESTIMATE_NAME = "Whole warehouse (forecast)"
STORAGE = [z for z in ZONES if z[0] != "DOCK"]      # the dock holds no stock: its readings raise nothing


def hour_uid(zone, time, location=LOCATION):
    """The record of one zone and hour: "CANDY-2026120910" (the ZoneReading uid of the same
    hour), "ALL-2026121506" for the estimate; another location's records carry its id first."""
    stamp = time[:13].replace("-", "").replace("T", "").replace(" ", "")
    return ("" if location == LOCATION else location + "-") + f"{zone}-{stamp}"


SENSOR = "sensor"       # InsideHumidity.source of a reading a real sensor sent (POST /packline/zones/readings)


def inside_rows(estimate, sensors, location=LOCATION):
    """The InsideHumidity records, the hours SCO's damp-air KPI reads: estimate, the forecast
    hours ({"time", "inRH"}, as Packline.Humidity.Rows gives them); sensors, the readings a
    sensor sent ({"zoneId", "zoneName", "readingTime", "relativeHumidity"}). The storage zones'
    readings are kept; the dock holds no stock."""
    names = {z[0]: z[1] for z in ZONES}
    out = [{"uid": hour_uid(ESTIMATE, r["time"], location), "zoneId": ESTIMATE, "zoneName": ESTIMATE_NAME,
            "locationId": location, "readingTime": r["time"][:16].replace("T", " ") + ":00",
            "relativeHumidity": r["inRH"], "source": "estimate"}
           for r in estimate if r.get("inRH") is not None]
    keep = {z[0] for z in STORAGE}
    out += [{"uid": hour_uid(r["zoneId"], r["readingTime"], location), "zoneId": r["zoneId"],
             "zoneName": r.get("zoneName") or names.get(r["zoneId"], r["zoneId"]), "locationId": location,
             "readingTime": r["readingTime"][:16].replace("T", " ") + ":00",
             "relativeHumidity": int(r["relativeHumidity"]), "source": SENSOR}
            for r in sensors if r["zoneId"] in keep and not is_sample(r)
            and r.get("relativeHumidity") not in (None, "")]
    return out


def damp_keys(rows, now, threshold=weather.DEFAULT_THRESHOLD, min_hours=weather.MIN_HOURS, open_keys=()):
    """The damp spells in the InsideHumidity records, one per issue, each keyed by the record
    of its first hour. Per storage zone, an hour counts by the zone's sensor reading where it
    has one, else by the warehouse estimate: a real reading beats the assumption. A spell with
    a sensor hour is the zone's (key: its first sensor hour); a spell of estimates only is the
    whole warehouse's, the same for every zone, so one spell (key: its ALL hour). A forecast
    spell that moves keeps the key of the open issue whose window it overlaps (open_keys:
    {impacted record: (start, end)} of the open issues), so it stays one issue. state "open": a spell not ended by `now`, or one the
    sensors measured (last week's readings: check the stock); "passed": a forecast spell over.
    Returns [{"key", "zoneId", "zoneName", "start", "end", "hours", "peak", "source", "state"}]."""
    est = {r["readingTime"][:16].replace(" ", "T"): r for r in rows if r["zoneId"] == ESTIMATE}
    sens = {}
    for r in rows:
        if r["zoneId"] != ESTIMATE:
            sens.setdefault(r["zoneId"], {})[r["readingTime"][:16].replace(" ", "T")] = r
    zones_ = [z[0] for z in STORAGE]
    names = {z[0]: z[1] for z in ZONES}
    windows = open_keys if isinstance(open_keys, dict) else {k: (None, None) for k in open_keys}
    used, whole = set(), {}
    found = {}
    for zid in zones_:
        mine = sens.get(zid, {})
        hours = sorted(set(est) | set(mine))
        series = [dict(time=t, inRH=int((mine.get(t) or est[t])["relativeHumidity"]), rec=(mine.get(t) or est[t]))
                  for t in hours]
        for s in _runs(series, threshold, min_hours):
            recs = [h["rec"] for h in s]
            sensed = [r for r in recs if r["source"] == SENSOR]
            if sensed:
                key, zone, name = sensed[0]["uid"], zid, names.get(zid, zid)
                source = SENSOR if len(sensed) == len(recs) else SENSOR + " and forecast"
            else:
                start, end = s[0]["time"], s[-1]["time"]
                if (start, end) in whole:       # the same spell, met in another zone
                    continue
                mine_ = {r["uid"] for r in recs}
                prefix = recs[0]["uid"][:recs[0]["uid"].index(f"{ESTIMATE}-") + len(ESTIMATE) + 1]
                kept = [k for k, (a, b) in sorted(windows.items())
                        if k not in used and k.startswith(prefix)
                        and (k in mine_ or (a and b and weather.overlaps(start, end, a, b)))]
                key = kept[0] if kept else recs[0]["uid"]
                whole[(start, end)] = key
                zone, name, source = ESTIMATE, ESTIMATE_NAME, "forecast"
            used.add(key)
            start, end = s[0]["time"], s[-1]["time"]
            state = "open" if sensed or end >= now[:13] + ":00" else "passed"
            found.setdefault(key, {"key": key, "zoneId": zone, "zoneName": name, "start": start, "end": end,
                                   "hours": len(s), "peak": max(h["inRH"] for h in s), "source": source,
                                   "state": state})
    return sorted(found.values(), key=lambda s: (s["start"], s["zoneId"]))


def _runs(series, threshold, min_hours):
    """Runs of consecutive hours (one hour apart) at the threshold or more, min_hours long."""
    from datetime import datetime, timedelta
    runs, cur = [], []
    for h in series:
        t = datetime.fromisoformat(h["time"])
        gap = cur and datetime.fromisoformat(cur[-1]["time"]) + timedelta(hours=1) != t
        if h["inRH"] >= threshold and not gap:
            cur.append(h)
            continue
        if len(cur) >= min_hours:
            runs.append(cur)
        cur = [h] if h["inRH"] >= threshold else []
    if len(cur) >= min_hours:
        runs.append(cur)
    return runs


def spell_issue(spell, inside_c=weather.WAREHOUSE_TEMP_C, threshold=weather.DEFAULT_THRESHOLD, dehumidifier=False, readings=None):
    """The words of the issue SCO's damp-air KPI raised for one spell: {"description",
    "severity", "issueData"}. A forecast spell: shut the dock before it; a measured one: check
    the stock stored in that zone (only readings a real sensor sent make one). dehumidifier
    (Sam's setting) lowers only a forecast spell, and asks for a meter reading first; a
    measured spell (readings at the threshold or over) is high, whatever the setting (damp_level)."""
    import json
    from .issues import damp_severity, sco_description
    when = plain.span(spell["start"], plain.hour_after(spell["end"]))
    stored = {z[0]: z[2] for z in ZONES}
    estimate = spell["zoneId"] == ESTIMATE
    owner = "Warehouse floor"
    if estimate:
        # The forecast's spell keeps its own words and its watch severity: readings open or
        # update their own zone's spell issue, never this one.
        text = weather.issue_text(spell, threshold, inside_c)
        step = f"Before {plain.at(spell['start'])}: {weather.warm_step(spell, threshold, inside_c) or DAMP_STEP} {DAMP_MORE}"
        if dehumidifier:
            step = f"Before {plain.at(spell['start'])}: {DEHUMIDIFIER_STEP} If it reads {threshold}% or more: {DAMP_STEP}"
    else:
        text = (f"Damp air measured in the {spell['zoneName'].lower()} {when}: up to {spell['peak']}% "
                f"(measured). Check the {stored.get(spell['zoneId'], 'stock')} cases stored there.")
        step = (f"Open and check the {stored.get(spell['zoneId'], 'stock')} cases put away in the "
                f"{spell['zoneName'].lower()} that day for sticky or soft goods; close this issue when done.")
        # This zone reads damp now, in this spell: act now first (act_now, as the card says).
        now = act_now(readings, threshold)
        if now and now["zoneId"] == spell["zoneId"] and spell["start"] <= now["time"][:16] <= spell["end"]:
            step = f"{now['step']} {step}"
    data = {"owner": owner, "nextStep": step, "raisedBy": "SCO KPI WarehouseHumidityHigh", "wordedBy": "Packline",
            "zoneId": spell["zoneId"], "source": spell["source"], **weather.window_data(spell),
            "hours": spell["hours"], "peak": spell["peak"]}
    return {"description": sco_description("", text),
            # The forecast's estimate alone is a watch (issues.damp_severity); a measured spell is
            # real readings over the threshold: high, like a reading on the card.
            "severity": (damp_severity(spell["peak"], dehumidifier) if estimate
                         else 1 if spell["peak"] >= threshold else damp_severity(spell["peak"])),
            "issueData": json.dumps(data)}


def recorded_view(rows, now, threshold=weather.DEFAULT_THRESHOLD, sensors=None):
    """The damp-air part of the humidity answer without the stack (the screen fixtures and
    their test): the forecast's spells ahead, each with the uid its SCO issue gets here
    ("KPI-DAMP-0001", ...), the spells the zone sensors measured, and the basis line.
    rows: the forecast readings (weather.readings)."""
    since = now[:11] + "00:00"
    keys = damp_keys(inside_rows([r for r in rows if r["time"] >= since], sensors or []), now, threshold)
    uid = {k["key"]: f"KPI-DAMP-{n + 1:04d}" for n, k in enumerate(keys)}
    spells = weather.damp_spells(rows, threshold, since=since)
    for s in spells:
        s["issue"] = next((uid[k["key"]] for k in keys if k["zoneId"] == ESTIMATE
                           and weather.overlaps(s["start"], s["end"], k["start"], k["end"])), None)
    return {"spells": spells, "measured": [dict(k, issue=uid[k["key"]]) for k in keys if k["zoneId"] != ESTIMATE],
            "basis": weather.basis_line(), "keys": keys, "uids": uid}

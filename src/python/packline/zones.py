"""Packline's own dataset: a week of hourly readings from four humidity sensors inside the
CrunchCo warehouse (LOC-WARE-001), to Fri 11 Dec 2026 06:00, the contest's "today".

The contest data has no readings from inside the warehouse; the forecast says what the air
outside will do. These sensors say what the air inside did, zone by zone. The readings are
made up, by generate() below, from a fixed seed: the same file every run. The story in them:
dock doors open for receiving on weekdays 07:00-15:00, and a warm, wet front on Wed 9 Dec
from 10:00 to 15:00 pushes damp air from the dock into the candy aisle next to it.
Card: docs/DATASET.md.

    python3 -m packline zones --out DIR      writes DIR/zoneReadings.csv (672 rows)
"""
import csv
import os
import random
from datetime import datetime, timedelta

from . import plain, weather
from .common import DAMP_MORE, DAMP_STEP

SEED = 11
END = "2026-12-11T06:00"          # the last reading: Fri 11 Dec 2026, 06:00
HOURS = 168
LOCATION = weather.WAREHOUSE["id"]
FILE = "zoneReadings.csv"
COLUMNS = ["uid", "zoneId", "zoneName", "locationId", "readingTime", "relativeHumidity", "temperatureC"]

# id, name, what is stored there, base humidity %, share of the dock's extra damp it takes,
# air temperature C
ZONES = [
    ("DOCK", "Receiving dock", "pallets before put-away", 52, 1.0, 9.0),
    ("CANDY", "Candy aisle", "candy", 45, 0.6, 15.0),
    ("COOKIE", "Cookie aisle", "cookie and gingerbread", 47, 0.35, 15.0),
    ("CHOC", "Chocolate room", "chocolate", 42, 0.1, 12.0),
]
WET_FRONT = ("2026-12-09T10:00", "2026-12-09T15:00")   # first and last wet hour


def _hours():
    end = datetime.strptime(END, "%Y-%m-%dT%H:%M")
    return [end - timedelta(hours=HOURS - 1 - i) for i in range(HOURS)]


def _dock_extra(t):
    """Damp the dock takes in, % on top of its base: doors open for receiving, the wet front."""
    extra = 0.0
    if t.weekday() < 5 and 7 <= t.hour < 15:
        extra += 10
    if WET_FRONT[0] <= t.strftime("%Y-%m-%dT%H:%M") <= WET_FRONT[1]:
        extra += 20
    return extra


def generate(seed=SEED):
    """The readings, oldest first, as dicts with COLUMNS. Same seed, same rows."""
    rnd = random.Random(seed)
    rows = []
    for t in _hours():
        extra = _dock_extra(t)
        night = -1.0 if t.hour < 6 or t.hour >= 20 else 0.0
        for zid, name, _, base, share, temp in ZONES:
            rh = base + share * extra + rnd.uniform(-2, 2)
            tc = temp + (night if zid == "DOCK" else 0) + rnd.uniform(-0.4, 0.4)
            stamp = t.strftime("%Y-%m-%d %H:%M:%S")
            rows.append({"uid": f"{zid}-{t:%Y%m%d%H}", "zoneId": zid, "zoneName": name, "locationId": LOCATION,
                         "readingTime": stamp, "relativeHumidity": int(round(rh)), "temperatureC": round(tc, 1)})
    return rows


def write_csv(out_dir, rows=None):
    """Writes out_dir/zoneReadings.csv; returns its path."""
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, FILE)
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=COLUMNS)
        w.writeheader()
        w.writerows(rows if rows is not None else generate())
    return path


READING_EXAMPLE = '{"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 71, "temperatureC": 14.8}'


def readings_from(body):
    """A real sensor feed (POST /packline/zones/readings): one reading or a list of them, as
    ZoneReading rows, or the reason they cannot be saved. Each is {"zone", "time" (warehouse
    local, to the hour), "humidity" (%), "temperatureC" (optional)}. A row's uid is its zone and
    hour, as the sample's are, so a real reading for an hour replaces the sample one."""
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
        rows.append({"uid": f"{zone}-{hour:%Y%m%d%H}", "zoneId": zone, "zoneName": names.get(zone, zone),
                     "locationId": LOCATION, "readingTime": f"{hour:%Y-%m-%d %H}:00:00",
                     "relativeHumidity": int(round(rh)), "temperatureC": None if tc is None else round(float(tc), 1)})
    return rows, None


def feed_state(rows, yours):
    """Where the zone readings come from: "sample" (all generated by this module), "yours"
    (every hour sent by a real sensor through POST /zones/readings) or "mixed"."""
    if not yours:
        return "sample"
    return "yours" if yours >= len(rows) else "mixed"


def summary(rows, threshold=weather.DEFAULT_THRESHOLD, min_hours=weather.MIN_HOURS, yours=0, last=None):
    """Per zone: the last reading, hours at the threshold or more, and the damp spells
    (min_hours or more in a row at the threshold, the forecast's rule, measured here),
    each with what to check. rows: readings as generate() or SC_Data.ZoneReading give them.
    feed: how many hours are the user's own readings (yours), of how many, and the state."""
    sent = last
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
        zones.append({"zoneId": zid, "name": rs[0]["zoneName"], "stores": stored.get(zid, ""), "storage": storage,
                      "readings": len(rs), "last": {"time": hourly[-1]["time"], "rh": int(lr["relativeHumidity"]),
                                                   "tempC": float(lr["temperatureC"])},
                      "hoursDamp": sum(1 for h in hourly if h["inRH"] >= threshold),
                      "peak": max(h["inRH"] for h in hourly), "spells": spells})
        first = min(first or hourly[0]["time"], hourly[0]["time"])
        last = max(last or hourly[-1]["time"], hourly[-1]["time"])
    order = [z[0] for z in ZONES]
    zones.sort(key=lambda z: order.index(z["zoneId"]) if z["zoneId"] in order else len(order))
    damp = [z for z in zones if z["storage"] and z["spells"]]
    if not zones:
        text = "No zone readings loaded."
    elif damp:
        text = "Damp inside last week: " + "; ".join(
            f"{z['name']} {plain.count(len(z['spells']), 'spell')}" for z in damp) + ". Check the stock stored there."
    else:
        text = f"No storage zone was at {threshold}% or more for {min_hours} hours last week."
    # The dock too, so its damp hours in the table are not left unexplained.
    for z in zones:
        if not z["storage"] and z["spells"]:
            text += (f" {z['name']}: {plain.count(len(z['spells']), 'damp spell')}, {z['hoursDamp']} damp hours,"
                     f" normal while the doors are open for receiving.")
    state = feed_state(rows, yours)
    if zones and state != "yours":     # the generated week is never told as a measurement
        text = {"sample": "Sample data, not measured. ", "mixed": "Partly sample data. "}[state] + text
    return {"threshold": threshold, "minHours": min_hours, "from": first, "to": last, "zones": zones, "text": text,
            "feed": {"state": state, "yours": yours, "rows": len(rows), "last": sent}}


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


SAMPLE = "sample"       # InsideHumidity.source of a generated (sample) zone reading
SENSOR = "sensor"       # ... of a reading a real sensor sent (POST /packline/zones/readings)


def inside_rows(estimate, sensors, location=LOCATION):
    """The InsideHumidity records: estimate, the forecast hours ({"time", "inRH"}, as
    Packline.Humidity.Rows gives them); sensors, zone readings ({"zoneId", "zoneName",
    "readingTime", "relativeHumidity", "sent"}). Only the storage zones' readings are kept.
    A reading is "sensor" only when a real sensor sent it ("sent": true, from POST
    /packline/zones/readings); the generated week is "sample", so no text calls it measured."""
    names = {z[0]: z[1] for z in ZONES}
    out = [{"uid": hour_uid(ESTIMATE, r["time"], location), "zoneId": ESTIMATE, "zoneName": ESTIMATE_NAME,
            "locationId": location, "readingTime": r["time"][:16].replace("T", " ") + ":00",
            "relativeHumidity": r["inRH"], "source": "estimate"}
           for r in estimate if r.get("inRH") is not None]
    keep = {z[0] for z in STORAGE}
    out += [{"uid": hour_uid(r["zoneId"], r["readingTime"], location), "zoneId": r["zoneId"],
             "zoneName": r.get("zoneName") or names.get(r["zoneId"], r["zoneId"]), "locationId": location,
             "readingTime": r["readingTime"][:16].replace("T", " ") + ":00",
             "relativeHumidity": int(r["relativeHumidity"]), "source": SENSOR if r.get("sent") else SAMPLE}
            for r in sensors if r["zoneId"] in keep and r.get("relativeHumidity") not in (None, "")]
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
            sensed = [r for r in recs if r["source"] in (SENSOR, SAMPLE)]
            if sensed:
                key, zone, name = sensed[0]["uid"], zid, names.get(zid, zid)
                # "sensor" only when every reading came from a real sensor; one sample hour
                # makes the spell a sample one, so its words never claim a measurement.
                kind = SENSOR if all(r["source"] == SENSOR for r in sensed) else "sample sensor"
                source = kind if len(sensed) == len(recs) else kind + " and forecast"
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


def is_sample(spell):
    """A zone spell with any generated (sample) reading in it: its words say so."""
    return "sample" in (spell.get("source") or "")


def spell_issue(spell, inside_c=weather.WAREHOUSE_TEMP_C, threshold=weather.DEFAULT_THRESHOLD):
    """The words of the issue SCO's damp-air KPI raised for one spell: {"description",
    "severity", "issueData"}. A forecast spell: shut the dock before it; a measured one: check
    the stock stored in that zone; a sample one says it is sample data (low severity)."""
    import json
    from .issues import damp_severity, sco_description
    when = plain.span(spell["start"], plain.hour_after(spell["end"]))
    stored = {z[0]: z[2] for z in ZONES}
    if spell["zoneId"] == ESTIMATE:
        text = weather.issue_text(spell, threshold, inside_c)
        owner = "Warehouse floor"
        step = f"Before {plain.at(spell['start'])}: {DAMP_STEP} {DAMP_MORE}"
    elif is_sample(spell):
        text = (f"Sample sensor data, not measured: damp air in the {spell['zoneName'].lower()} {when}, "
                f"up to {spell['peak']}%.")
        owner = "Warehouse floor"
        step = (f"Sample data, so nothing to check. With real readings: check the "
                f"{stored.get(spell['zoneId'], 'stock')} cases in the {spell['zoneName'].lower()}, then close this issue.")
    else:
        text = (f"Damp air measured in the {spell['zoneName'].lower()} {when}: up to {spell['peak']}% "
                f"(sensor). Check the {stored.get(spell['zoneId'], 'stock')} cases stored there.")
        owner = "Warehouse floor"
        step = (f"Open and check the {stored.get(spell['zoneId'], 'stock')} cases put away in the "
                f"{spell['zoneName'].lower()} that day for sticky or soft goods; close this issue when done.")
    data = {"owner": owner, "nextStep": step, "raisedBy": "SCO KPI WarehouseHumidityHigh", "wordedBy": "Packline",
            "zoneId": spell["zoneId"], "source": spell["source"], **weather.window_data(spell),
            "hours": spell["hours"], "peak": spell["peak"]}
    # A sample spell is low severity: nothing real was damp.
    return {"description": sco_description("", text), "severity": 3 if is_sample(spell) and spell["zoneId"] != ESTIMATE
            else damp_severity(spell["peak"]),
            "issueData": json.dumps(data)}


def recorded_view(rows, now, threshold=weather.DEFAULT_THRESHOLD, sensors=None):
    """The damp-air part of the humidity answer without the stack (the screen fixtures and
    their test): the forecast's spells ahead, each with the uid its SCO issue gets here
    ("KPI-DAMP-0001", ...), the spells the zone sensors measured, and the basis line.
    rows: the forecast readings (weather.readings)."""
    since = now[:11] + "00:00"
    keys = damp_keys(inside_rows([r for r in rows if r["time"] >= since],
                                 generate() if sensors is None else sensors), now, threshold)
    uid = {k["key"]: f"KPI-DAMP-{n + 1:04d}" for n, k in enumerate(keys)}
    spells = weather.damp_spells(rows, threshold, since=since)
    for s in spells:
        s["issue"] = next((uid[k["key"]] for k in keys if k["zoneId"] == ESTIMATE
                           and weather.overlaps(s["start"], s["end"], k["start"], k["end"])), None)
    return {"spells": spells, "measured": [dict(k, issue=uid[k["key"]]) for k in keys if k["zoneId"] != ESTIMATE],
            "basis": weather.basis_line(), "keys": keys, "uids": uid}

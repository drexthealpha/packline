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


def summary(rows, threshold=weather.DEFAULT_THRESHOLD, min_hours=weather.MIN_HOURS):
    """Per zone: the last reading, hours at the threshold or more, and the damp spells
    (min_hours or more in a row at the threshold, the forecast's rule, measured here),
    each with what to check. rows: readings as generate() or SC_Data.ZoneReading give them."""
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
    return {"threshold": threshold, "minHours": min_hours, "from": first, "to": last, "zones": zones, "text": text}

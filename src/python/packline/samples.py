"""Packline's own dataset: generated sample readings for the warehouse's zone sensors
(docs/DATASET.md). They are NOT a real site's sensors: they show what hourly readings in a
climate-controlled store would look like over the forecast week, so the sensor path (SCO's
custom object ZoneReading, the Weather page, the check of the estimate) has data on a fresh
install. They never raise an issue or calibrate anything: only real readings do (zones.py).

How each reading is made, for each hour of the recorded National Weather Service forecast
for the warehouse (tests/fixtures, issued Thu 10 Dec 2026, moved onto the contest week as
mock/weather_mock.py moves it) and each storage zone:
  1. The water in the air inside follows the outdoor air as the estimate's does (weather.indoors:
     one well-mixed room, the outdoor air replacing it 1.5 times an hour).
  2. That air's humidity at the zone's temperature (ZONE_TEMPS; the chocolate room at Sam's
     set point).
  3. The room's dehumidifier holds it at HELD_MAX % or less: the top of the 50-55% band the
     Global Cold Chain Alliance's candy storage manual gives storage times for, in rooms
     "where the relative humidity (RH) can be accurately controlled".
  4. Sensor error: a uniform draw within +/- SENSOR_ERROR %, the typical accuracy of a
     common humidity sensor (Sensirion SHT31: 2 %RH), from a fixed seed, so every run gives
     the same file.
    python3 scripts/make-sample-readings.py      writes sample-data/zone-readings.csv
"""
import csv
import io
import json
import os
import random
from datetime import date, datetime, timedelta

from . import weather

SEED = 20261211
HELD_MAX = 55            # GCCA candy manual: storage tables for candies "held at 50-55% RH"
SENSOR_ERROR = 2         # Sensirion SHT31: typical accuracy 2 %RH
# Each storage zone's temperature. The chocolate room is Sam's set point (Settings; 12 C by
# default, the cool end of Callebaut's 12-18 C). The candy and cookie aisles are taken to be
# at 18 C, the warm end of that range: an assumption, as the GCCA manual gives no critical
# temperature for candy.
AISLE_C = 18.0
ZONES = [("CANDY", "Candy aisle"), ("COOKIE", "Cookie aisle"), ("CHOC", "Chocolate room")]
CONTEST_DAY = date(2026, 12, 11)
RECORDED = "nws-hourly-ctp-109-38-2026-12-10.json"
COLUMNS = ["zone", "zoneName", "time", "humidity", "temperatureC"]
SOURCE = "sample"        # ZoneReading.source of these rows
UID_PREFIX = "SAMPLE-"   # their uid: "SAMPLE-CHOC-2026121107", apart from real readings


def root():
    here = os.path.dirname(os.path.abspath(__file__))
    for d in (os.environ.get("PACKLINE_ROOT", ""), os.path.join(here, "..", "..", ".."), "/opt/packline"):
        if d and os.path.exists(os.path.join(d, "tests", "fixtures", RECORDED)):
            return d
    return None


def zone_temps(set_point=weather.WAREHOUSE_TEMP_C):
    return {"CANDY": AISLE_C, "COOKIE": AISLE_C, "CHOC": float(set_point)}


def _shifted(payload):
    """The forecast moved by whole days so that it starts on Fri 11 Dec (mock/weather_mock.py)."""
    periods = payload["properties"]["periods"]
    days = (CONTEST_DAY - datetime.fromisoformat(periods[0]["startTime"]).date()).days
    out = json.loads(json.dumps(payload))
    for p in out["properties"]["periods"]:
        p["startTime"] = (datetime.fromisoformat(p["startTime"]) + timedelta(days=days)).isoformat()
    return out


def make(payload, set_point=weather.WAREHOUSE_TEMP_C):
    """The sample readings, as CSV rows (dicts of COLUMNS), zone by zone, hour by hour."""
    rng = random.Random(SEED)
    payload = _shifted(payload)
    out = []
    for zid, name in ZONES:
        t = zone_temps(set_point)[zid]
        for r in weather.readings(payload, t):
            if r.get("inRH") is None:
                continue
            held = min(r["inRH"], HELD_MAX)
            rh = max(0, min(100, round(held + rng.uniform(-SENSOR_ERROR, SENSOR_ERROR))))
            out.append({"zone": zid, "zoneName": name, "time": r["time"].replace("T", " "),
                        "humidity": rh, "temperatureC": round(t, 1)})
    return out


def recorded(path=None):
    path = path or os.path.join(root() or "", "tests", "fixtures", RECORDED)
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def to_csv(rows):
    buf = io.StringIO()
    w = csv.DictWriter(buf, fieldnames=COLUMNS, lineterminator="\n")
    w.writeheader()
    w.writerows(rows)
    return buf.getvalue()


def read_csv(path):
    with open(path, encoding="utf-8", newline="") as f:
        return [dict(r, humidity=int(r["humidity"]), temperatureC=float(r["temperatureC"])) for r in csv.DictReader(f)]


def for_set_point(set_point, path=None):
    """The rows setup loads: the file in the repo (made at the default set point), or, when Sam's
    set point is another, the same method run again at it."""
    path = path or os.path.join(root() or "", "sample-data", "zone-readings.csv")
    rows = read_csv(path) if os.path.exists(path) else []
    choc = {r["temperatureC"] for r in rows if r["zone"] == "CHOC"}
    if rows and choc == {round(float(set_point), 1)}:
        return rows
    return make(recorded(), set_point)


def zone_rows(rows, location):
    """The CSV rows as ZoneReading rows (uid, zoneId, ..., source "sample")."""
    return [{"uid": f"{UID_PREFIX}{r['zone']}-{r['time'][:13].replace('-', '').replace(' ', '')}",
             "zoneId": r["zone"], "zoneName": r["zoneName"], "locationId": location,
             "readingTime": r["time"][:16] + ":00", "relativeHumidity": int(r["humidity"]),
             "temperatureC": float(r["temperatureC"]), "source": SOURCE} for r in rows]

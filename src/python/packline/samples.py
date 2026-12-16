"""Packline's own dataset (docs/DATASET.md), in sample-data/:
  zones.csv           the warehouse's storage zones: name, temperature, what each holds
  lot-locations.csv   each of the contest's 120 inventory lots: its lot number and its place
                      (zone and bin), the two fields SCO's ProductInventory has and the contest
                      data leaves empty. Setup writes them into SC_Data.ProductInventory.
  zone-readings.csv   generated hourly sample readings for the zone sensors, made with the same
                      assumptions as the estimate (no dehumidifier unless Sam's setting says one).
The zones and lot places are input: the damp-air card and the damp-air issue's SOP name the
zones the damp air reaches at their own temperature and the lots stored there (exposure), and
the Lots page shows each lot's number and place. The readings are labelled samples, NOT a real
site's sensors: they never raise an issue or calibrate anything; only real readings do (zones.py).

How each reading is made, for each hour of the recorded National Weather Service forecast
for the warehouse (tests/fixtures, issued Thu 10 Dec 2026, moved onto the contest week as
mock/weather_mock.py moves it) and each storage zone:
  1. The water in the air inside follows the outdoor air as the estimate's does (weather.indoors:
     one well-mixed room, the outdoor air replacing it 1.5 times an hour).
  2. That air's humidity at the zone's temperature (ZONE_TEMPS; the chocolate room at Sam's
     set point).
  3. Only when Sam's dehumidifier setting is on: the room's dehumidifier holds it at HELD_MAX %
     or less, the top of the 50-55% band the Global Cold Chain Alliance's candy storage manual
     gives storage times for, in rooms "where the relative humidity (RH) can be accurately
     controlled". Off (the default), as the estimate assumes, the air is not dried.
  4. Sensor error: a uniform draw within +/- SENSOR_ERROR %, the typical accuracy of a
     common humidity sensor (Sensirion SHT31: 2 %RH), from a fixed seed, so every run gives
     the same file.
    python3 scripts/make-dataset.py      writes the three files (lot-locations.csv needs the
                                         contest CSVs: ./setup.sh --data-only)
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
# Each storage zone's temperature (zones.csv). The chocolate room is Sam's set point (Settings;
# 12 C by default, the cool end of Callebaut's 12-18 C). The other aisles are taken to be at
# 18 C, the warm end of that range: an assumption, as the GCCA manual gives no critical
# temperature for candy.
AISLE_C = 18.0
ZONES = [("CANDY", "Candy aisle"), ("COOKIE", "Cookie aisle"), ("CHOC", "Chocolate room")]     # with sensors
SET_POINT = "set point"      # zones.csv's temperature for the room kept at Sam's set point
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


def zone_table(path=None):
    """zones.csv: [{"zone", "name", "temperatureC" (a number, or SET_POINT), "stores", "sensitive"}]."""
    path = path or os.path.join(root() or "", "sample-data", "zones.csv")
    if not os.path.exists(path):
        return [{"zone": z, "name": n, "temperatureC": SET_POINT if z == "CHOC" else AISLE_C, "stores": "", "sensitive": True}
                for z, n in ZONES]
    with open(path, encoding="utf-8", newline="") as f:
        return [dict(r, temperatureC=r["temperatureC"] if r["temperatureC"] == SET_POINT else float(r["temperatureC"]),
                     sensitive=r.get("sensitive") == "yes") for r in csv.DictReader(f)]


def zone_temps(set_point=weather.WAREHOUSE_TEMP_C, table=None):
    return {z["zone"]: float(set_point) if z["temperatureC"] == SET_POINT else z["temperatureC"]
            for z in (table or zone_table())}


def _shifted(payload):
    """The forecast moved by whole days so that it starts on Fri 11 Dec (mock/weather_mock.py)."""
    periods = payload["properties"]["periods"]
    days = (CONTEST_DAY - datetime.fromisoformat(periods[0]["startTime"]).date()).days
    out = json.loads(json.dumps(payload))
    for p in out["properties"]["periods"]:
        p["startTime"] = (datetime.fromisoformat(p["startTime"]) + timedelta(days=days)).isoformat()
    return out


def make(payload, set_point=weather.WAREHOUSE_TEMP_C, dehumidifier=False, table=None):
    """The sample readings, as CSV rows (dicts of COLUMNS), zone by zone, hour by hour."""
    rng = random.Random(SEED)
    payload = _shifted(payload)
    temps = zone_temps(set_point, table)
    out = []
    for zid, name in ZONES:
        t = temps[zid]
        for r in weather.readings(payload, t):
            if r.get("inRH") is None:
                continue
            held = min(r["inRH"], HELD_MAX) if dehumidifier else r["inRH"]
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


def for_setting(set_point, dehumidifier=False, path=None):
    """The rows setup loads: the file in the repo (made at the default set point, with no
    dehumidifier), or, when Sam's settings differ, the same method run again at them."""
    path = path or os.path.join(root() or "", "sample-data", "zone-readings.csv")
    rows = read_csv(path) if os.path.exists(path) else []
    choc = {r["temperatureC"] for r in rows if r["zone"] == "CHOC"}
    if rows and not dehumidifier and choc == {round(float(set_point), 1)}:
        return rows
    return make(recorded(), set_point, dehumidifier)


def zone_rows(rows, location):
    """The CSV rows as ZoneReading rows (uid, zoneId, ..., source "sample")."""
    return [{"uid": f"{UID_PREFIX}{r['zone']}-{r['time'][:13].replace('-', '').replace(' ', '')}",
             "zoneId": r["zone"], "zoneName": r["zoneName"], "locationId": location,
             "readingTime": r["time"][:16] + ":00", "relativeHumidity": int(r["humidity"]),
             "temperatureC": float(r["temperatureC"]), "source": SOURCE} for r in rows]


# ------------------------------------------------------------- lots: number and place
# Which zone a product is stored in: by the contest's product category (products.csv), a
# chocolate-coated product with the chocolate. Everything else goes to the dry goods aisle.
ZONE_OF_CATEGORY = {"Chocolate": "CHOC", "Candy": "CANDY", "Cookies": "COOKIE"}
LOT_COLUMNS = ["lotUid", "productId", "lotNumber", "locationNumber"]


def zone_for(product):
    name, cat = product.get("Name") or "", product.get("Category") or ""
    return "CHOC" if "Chocolate" in name and cat != "Beverage" else ZONE_OF_CATEGORY.get(cat, "DRY")


def make_lots(inventory, products):
    """lot-locations.csv's rows from the contest's productInventory.csv and products.csv (as
    downloaded): each lot's number, "L<expiry as YYMMDD>-<product number, 2 digits><n>" (no
    record code on the pages), and its place, "<zone>-<bin>", bins numbered per zone in
    product, then expiry order."""
    prod = {p["ID"]: p for p in products}
    rows = sorted(inventory, key=lambda r: (r["ProductId"], r["ExpirationDate"], r["id"]))
    seen, bins, out = {}, {}, []
    for r in rows:
        zone = zone_for(prod.get(r["ProductId"], {}))
        key = (r["ProductId"], r["ExpirationDate"][:10])
        seen[key] = seen.get(key, 0) + 1
        bins[zone] = bins.get(zone, 0) + 1
        exp = r["ExpirationDate"][2:10].replace("-", "")
        pnum = int("".join(ch for ch in r["ProductId"] if ch.isdigit()) or 0)
        out.append({"lotUid": r["id"], "productId": r["ProductId"], "lotNumber": f"L{exp}-{pnum:02d}{seen[key]}",
                    "locationNumber": f"{zone}-{bins[zone]:02d}"})
    return out


def lot_table(path=None):
    """lot-locations.csv as {lot uid: {"lotNumber", "locationNumber"}}."""
    path = path or os.path.join(root() or "", "sample-data", "lot-locations.csv")
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8", newline="") as f:
        return {r["lotUid"]: r for r in csv.DictReader(f)}


def place_of(row, table=None):
    """A lot's (lotNumber, locationNumber): SCO's own fields where setup wrote them, else the file's."""
    g = {str(k).lower(): v for k, v in row.items()}
    num, loc = g.get("lotnumber") or "", g.get("locationnumber") or ""
    if not loc:
        t = (table if table is not None else lot_table()).get(g.get("uid") or g.get("id") or "", {})
        num, loc = num or t.get("lotNumber", ""), t.get("locationNumber", "")
    return num, loc


def exposure(peak, set_point, inventory, products=(), threshold=weather.DEFAULT_THRESHOLD, asof=None, table=None, zones_=None):
    """Where a damp spell reaches, by zone: the spell's peak humidity at the set point (the
    estimate) carried to each zone's own temperature (the same water in the air: the vapour
    pressure stays, the zone's warmer air holds more), and the lots stored there on hand (not
    expired by asof). [{"zone", "name", "tempC", "rh", "damp", "lots", "units", "products"}],
    the damp zones first."""
    names = {_g(p, "uid", "ID"): _g(p, "Name") for p in products}
    e = peak / 100 * weather._vapour(float(set_point))
    zt = zones_ or zone_table()
    temps = zone_temps(set_point, zt)
    by = {z["zone"]: {"zone": z["zone"], "name": z["name"], "tempC": temps[z["zone"]],
                      "rh": min(100, round(100 * e / weather._vapour(temps[z["zone"]]))), "lots": 0, "units": 0, "products": {}}
          for z in zt}
    lt = table if table is not None else lot_table()
    for r in inventory:
        exp = str(_g(r, "expirationDate", "ExpirationDate") or "")[:10]
        if asof and exp and exp < asof:
            continue
        loc = place_of(r, lt)[1]
        z = by.get(loc.split("-")[0]) if loc else None
        if not z:
            continue
        q = float(_g(r, "Quantity", "quantity") or 0)
        z["lots"] += 1
        z["units"] += q
        pid = _g(r, "ProductId", "productId")
        z["products"][names.get(pid, pid)] = z["products"].get(names.get(pid, pid), 0) + q
    out = []
    for z in by.values():
        z["damp"] = z["rh"] >= threshold
        z["products"] = [n for n, _ in sorted(z["products"].items(), key=lambda kv: -kv[1])]
        out.append(z)
    return sorted(out, key=lambda z: (not z["damp"], -z["rh"]))


def _g(row, *keys):
    low = {str(k).lower(): v for k, v in row.items()}
    for k in keys:
        if low.get(k.lower()) not in (None, ""):
            return low[k.lower()]
    return None


def exposure_line(exp):
    """The damp card's and the SOP's one line: which zones the damp air reaches, and what is stored there."""
    from . import plain
    damp = [z for z in exp if z["damp"] and z["lots"]]
    dry = [z for z in exp if not z["damp"] and z["lots"]]
    if not damp:
        return None
    first = "; ".join(f"{plain.count(z['lots'], 'lot')}, {plain.num(z['units'])} units in the "
                      f"{z['name'].lower()} ({plain.num(z['tempC'], 1)} °C, about {z['rh']}%)" for z in damp)
    most = [p for z in damp for p in z["products"][:1]]
    rest = f" Warmer aisles stay at {max(z['rh'] for z in dry)}% or less." if dry else ""
    return f"At risk: {first}, mostly {most[0]}.{rest}" if most else f"At risk: {first}.{rest}"

"""Hourly damp-air forecast for the warehouse from the US National Weather Service API.

Two calls, no key, a User-Agent header required:
  GET /points/{lat},{lon}             -> properties.forecastHourly (a gridpoint URL)
  GET /gridpoints/CTP/109,38/forecast/hourly -> properties.periods[], one per hour
Each period has startTime with its UTC offset (local time for the office),
relativeHumidity.value in percent and dewpoint.value in degrees C.

The rule: outdoor humidity alone says little in December. Air at 0 C and 90% holds
little water; warmed to the warehouse's 15 C it is at about 35%. What makes candy canes
sticky is the water the air carries, its dew point. So each hour is judged by the
humidity the outdoor air would have inside the warehouse, at the warehouse's own
temperature: 60% or more for 3 hours in a row is a damp spell (dew point about 7 C or
more at 15 C). Only warm, wet fronts reach it. `base` points both calls at another server that
answers the same paths: the offline mock in docker-compose.yml.
Only fetch() touches the network; readings() is tested on a recorded response.
"""
import json
import math
import urllib.parse
import urllib.request

from . import plain

# CrunchCo Distribution Center, LOC-WARE-001 (dataset/locations.csv).
WAREHOUSE = {"id": "LOC-WARE-001", "lat": 40.264070, "lon": -76.795410}
# The warehouse's own air temperature, and the humidity inside at that temperature that
# starts an alert (hard candy and cookies take up water above about 60%). Sam's settings.
WAREHOUSE_TEMP_C = 15
DEFAULT_THRESHOLD = 60
MIN_HOURS = 3
# Outdoor humidity this high is shown and counted (KPI OutdoorHumidityHigh), but raises no
# issue on its own: in winter that air is dry once inside (see the rule above).
OUTDOOR_HIGH = 85
API = "https://api.weather.gov"
USER_AGENT = "packline-weather-client"


def _get_json(url, timeout):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT,
                                               "Accept": "application/geo+json"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def fetch(lat=WAREHOUSE["lat"], lon=WAREHOUSE["lon"], base=None, timeout=20):
    """The hourly forecast for a point. With `base`, both calls go to that server."""
    root = (base or API).rstrip("/")
    point = _get_json(f"{root}/points/{lat:.4f},{lon:.4f}", timeout)
    hourly = point["properties"]["forecastHourly"]
    if base:
        hourly = root + urllib.parse.urlsplit(hourly).path
    return _get_json(hourly, timeout)


def _vapour(t):
    """Saturation vapour pressure over water, hPa (Magnus formula, WMO constants)."""
    return 6.112 * math.exp(17.62 * t / (243.12 + t))


def inside_rh(dew_c, inside_c=WAREHOUSE_TEMP_C):
    """Humidity of outdoor air with dew point dew_c once it is at inside_c, in percent.
    At or above 100 the air would leave water on anything at inside_c."""
    if dew_c is None:
        return None
    return min(100, round(100 * _vapour(dew_c) / _vapour(inside_c)))


def readings(payload, inside_c=WAREHOUSE_TEMP_C):
    """Hourly forecast JSON -> [{"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0,
    "dewC": -1.7, "inRH": 32, "rainPct": 0}]. rh is outdoors; inRH is that air inside."""
    rows = []
    for p in payload["properties"]["periods"]:
        rh = (p.get("relativeHumidity") or {}).get("value")
        if rh is None:
            continue
        temp = p.get("temperature")
        if temp is not None and p.get("temperatureUnit") == "F":
            temp = round((temp - 32) * 5 / 9, 1)
        dew = (p.get("dewpoint") or {}).get("value")
        dew = round(dew, 1) if dew is not None else None
        rows.append({"time": p["startTime"][:13] + ":00", "rh": int(rh), "tempC": temp,
                     "dewC": dew, "inRH": inside_rh(dew, inside_c),
                     "rainPct": (p.get("probabilityOfPrecipitation") or {}).get("value")})
    return rows


def damp_spells(rows, threshold=DEFAULT_THRESHOLD, min_hours=MIN_HOURS, since=None):
    """Runs of consecutive hours with inside humidity (inRH) >= threshold lasting at least
    min_hours. One spell becomes one issue, so Sam gets one alert per damp period."""
    spells, cur = [], []
    for r in rows:
        if since and r["time"] < since:
            continue
        if r.get("inRH") is not None and r["inRH"] >= threshold:
            cur.append(r)
            continue
        if len(cur) >= min_hours:
            spells.append(cur)
        cur = []
    if len(cur) >= min_hours:
        spells.append(cur)
    return [{"start": s[0]["time"], "end": s[-1]["time"], "hours": len(s),
             "peak": max(r["inRH"] for r in s),
             "dewC": max((r["dewC"] for r in s if r.get("dewC") is not None), default=None),
             "outdoorPeak": max((r["rh"] for r in s if r.get("rh") is not None), default=None)}
            for s in spells]


def rule(threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C, min_hours=MIN_HOURS):
    """The alert rule in the words the screens show."""
    dew = 243.12 * math.log(threshold / 100 * _vapour(inside_c) / 6.112) / (
        17.62 - math.log(threshold / 100 * _vapour(inside_c) / 6.112))
    return {"threshold": threshold, "insideC": inside_c, "minHours": min_hours,
            "dewC": round(dew, 1),
            "text": (f"Cold air dries out as it warms. So each hour counts by its humidity once inside at "
                     f"{plain.num(inside_c)} °C. {threshold}% or more for {min_hours} hours is a damp spell "
                     f"(outdoor dew point {plain.num(dew, 1)} °C or more).")}


def outdoor_high(rows, since=None, level=OUTDOOR_HIGH, threshold=DEFAULT_THRESHOLD):
    """Hours with outdoor humidity at `level` or more, and how many of them are damp inside
    too. The screens say why the others raise no issue."""
    hours = [r for r in rows if (not since or r["time"] >= since) and r.get("rh") is not None and r["rh"] >= level]
    damp = [r for r in hours if r.get("inRH") is not None and r["inRH"] >= threshold]
    days = sorted({r["time"][:10] for r in hours})
    return {"level": level, "hours": len(hours), "days": len(days), "dampInside": len(damp),
            "text": (f"Outdoors {level}% or more: {plain.count(len(hours), 'hour')} on {plain.count(len(days), 'day')} "
                     f"of the forecast; {plain.count(len(damp), 'hour')} of them damp inside. The rest raise no issue: "
                     f"that cold air is dry once it warms up inside.")}


def summary(rows, threshold=DEFAULT_THRESHOLD, since=None, inside_c=WAREHOUSE_TEMP_C):
    return {"source": "nws", "threshold": threshold, "rule": rule(threshold, inside_c),
            "readings": len(rows), "spells": damp_spells(rows, threshold, since=since),
            "outdoor": outdoor_high(rows, since, threshold=threshold)}


def issue_text(spell, threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C):
    """The SCO issue for one damp spell, in words Sam reads (SCO keeps 128 characters)."""
    return (f"Damp air {plain.span(spell['start'], plain.hour_after(spell['end']))}: "
            f"{spell['peak']}% humidity inside at {plain.num(inside_c)} °C. Keep dock doors shut, cover candy.")

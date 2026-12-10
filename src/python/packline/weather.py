"""Hourly humidity for the warehouse from the US National Weather Service API.

Two calls, no key, a User-Agent header required:
  GET /points/{lat},{lon}             -> properties.forecastHourly (a gridpoint URL)
  GET /gridpoints/CTP/109,38/forecast/hourly -> properties.periods[], one per hour
Each period has startTime with its UTC offset (local time for the office), and
relativeHumidity.value in percent. `base` points both calls at another server that
answers the same paths: the offline mock in docker-compose.yml.
Only fetch() touches the network; readings() is tested on a recorded response.
"""
import json
import urllib.parse
import urllib.request

from . import plain

# CrunchCo Distribution Center, LOC-WARE-001 (dataset/locations.csv).
WAREHOUSE = {"id": "LOC-WARE-001", "lat": 40.264070, "lon": -76.795410}
# Outdoor relative humidity that starts an alert. Sam's setting, not a standard.
DEFAULT_THRESHOLD = 85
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


def readings(payload):
    """Hourly forecast JSON -> [{"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0, "rainPct": 0}]."""
    rows = []
    for p in payload["properties"]["periods"]:
        rh = (p.get("relativeHumidity") or {}).get("value")
        if rh is None:
            continue
        temp = p.get("temperature")
        if temp is not None and p.get("temperatureUnit") == "F":
            temp = round((temp - 32) * 5 / 9, 1)
        rows.append({"time": p["startTime"][:13] + ":00", "rh": int(rh), "tempC": temp,
                     "rainPct": (p.get("probabilityOfPrecipitation") or {}).get("value")})
    return rows


def damp_spells(rows, threshold=DEFAULT_THRESHOLD, min_hours=3, since=None):
    """Runs of consecutive hours with rh >= threshold lasting at least min_hours.
    One spell becomes one issue, so Sam gets one alert per damp period, not one per hour."""
    spells, cur = [], []
    for r in rows:
        if since and r["time"] < since:
            continue
        if r["rh"] is not None and r["rh"] >= threshold:
            cur.append(r)
            continue
        if len(cur) >= min_hours:
            spells.append(cur)
        cur = []
    if len(cur) >= min_hours:
        spells.append(cur)
    return [{"start": s[0]["time"], "end": s[-1]["time"], "hours": len(s),
             "peak": max(r["rh"] for r in s)} for s in spells]


def summary(rows, threshold=DEFAULT_THRESHOLD, since=None):
    return {"source": "nws", "threshold": threshold, "readings": len(rows),
            "spells": damp_spells(rows, threshold, since=since)}


def issue_text(spell, threshold=DEFAULT_THRESHOLD):
    """The SCO issue for one damp spell, in words Sam reads (SCO keeps 128 characters)."""
    return (f"Damp air: humidity {threshold}% or more, "
            f"{plain.span(spell['start'], plain.hour_after(spell['end']))} "
            f"({plain.count(spell['hours'], 'hour')}, peak {spell['peak']}%). Cover soft goods.")

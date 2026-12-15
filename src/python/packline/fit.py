"""Optional calibration: each zone's inside temperature, fitted from real sensor readings
against the outdoor air.

The damp-air rule warms outdoor air to the coolest room's temperature (weather.inside_rh). By
default that is the chocolate room set point, a stated setting (12 C; PACKLINE_SET_POINT_C in
packline.env, or the Settings panel). This module runs only on readings a real sensor sent
through POST /zones/readings with a temperature: the generated sample week is never fitted.
Once a zone has MIN_HOURS of them, its temperature is fitted by least squares:

    inside temperature = offset + slope x outdoor temperature

The last quarter of those hours is held back: the fit is made on the rest and its error is the
mean absolute error on the held-back hours. A zone with fewer hours keeps the set point. Hours
ahead use, hour by hour, the coolest zone's value: damp air reaches the line there first
(warehouse_c).

The outdoor value for a reading's hour is the forecast hour SCO holds for it (WeatherReading),
or the recorded National Weather Service forecast of Thu 10 Dec 06:00 (tests/fixtures).
"""
import json
import os

from . import plain

MIN_HOURS = 12          # fitted hours a zone needs; fewer and it keeps the setting
HOLD_BACK = 0.25        # the share of hours, the latest, kept back to measure the error
RECORDED = "nws-hourly-ctp-109-38-2026-12-10.json"


def least_squares(xs, ys):
    """(offset, slope) of the straight line through the points with the least squared error,
    or None when the xs do not vary (no line can be fitted)."""
    n = len(xs)
    if n < 2:
        return None
    mx, my = sum(xs) / n, sum(ys) / n
    sxx = sum((x - mx) ** 2 for x in xs)
    if sxx == 0:
        return None
    slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sxx
    return my - slope * mx, slope


def zone_fit(pairs, min_hours=MIN_HOURS, hold_back=HOLD_BACK):
    """pairs: [(hour, outdoor C, inside C)] of one zone. Returns {"offset", "slope", "hours"
    (fitted), "held", "maeC" (on the held-back hours), "outdoor": [lowest, highest] fitted},
    or {"hours": n, "held": m} without offset when there are too few hours to fit."""
    pairs = sorted(p for p in pairs if p[1] is not None and p[2] is not None)
    held = int(len(pairs) * hold_back)
    fit_on, test = pairs[:len(pairs) - held], pairs[len(pairs) - held:]
    line = least_squares([p[1] for p in fit_on], [p[2] for p in fit_on]) if len(fit_on) >= min_hours else None
    if line is None or not test:
        return {"hours": len(fit_on), "held": len(test)}
    a, b = line
    mae = sum(abs(a + b * p[1] - p[2]) for p in test) / len(test)
    return {"offset": round(a, 3), "slope": round(b, 4), "hours": len(fit_on), "held": len(test),
            "maeC": round(mae, 2), "outdoor": [min(p[1] for p in fit_on), max(p[1] for p in fit_on)]}


def recorded_outdoor(path=None):
    """{hour: outdoor C} from the recorded forecast, at its own dates ("2026-12-10T06:00")."""
    from . import weather
    if path is None:
        here = os.path.dirname(os.path.abspath(__file__))
        for d in (os.environ.get("PACKLINE_ROOT", ""), os.path.join(here, "..", "..", ".."), "/opt/packline"):
            p = os.path.join(d, "tests", "fixtures", RECORDED)
            if d and os.path.exists(p):
                path = p
                break
    if not path:
        return {}
    with open(path, encoding="utf-8") as f:
        return {r["time"]: r["tempC"] for r in weather.readings(json.load(f)) if r.get("tempC") is not None}


def calibration_readings(sensors, sent):
    """The readings calibration may use: those a real sensor sent (their uid is in sent, the
    hours POST /zones/readings saved). The generated sample week is left out."""
    sent = set(sent or ())
    return [r for r in sensors if r.get("uid") in sent]


def zone_fits(sensors, outdoor=None, zones=None):
    """Per zone, its fit (zone_fit) and name: {zoneId: {..., "name"}}. sensors: readings with
    zoneId, zoneName, readingTime and temperatureC; outdoor: {hour: C} (recorded_outdoor);
    zones: the zone ids to fit (default: the storage zones)."""
    from .zones import STORAGE
    outdoor = recorded_outdoor() if outdoor is None else outdoor
    keep = set(zones or [z[0] for z in STORAGE])
    pairs, names = {}, {z[0]: z[1] for z in STORAGE}
    for r in sensors:
        if r["zoneId"] not in keep or r.get("temperatureC") in (None, ""):
            continue
        t = str(r["readingTime"])[:16].replace(" ", "T")
        names.setdefault(r["zoneId"], r.get("zoneName") or r["zoneId"])
        pairs.setdefault(r["zoneId"], []).append((t, outdoor.get(t), float(r["temperatureC"])))
    return {z: dict(zone_fit(pairs.get(z, [])), name=names.get(z, z)) for z in sorted(keep)}


def temp_at(fit, outdoor_c, default):
    """A zone's inside temperature at an outdoor temperature: its fit, else the setting."""
    if "offset" not in fit or outdoor_c is None:
        return default
    return fit["offset"] + fit["slope"] * outdoor_c


def warehouse_c(fits, outdoor_c, default):
    """The inside temperature an hour ahead is judged at: the coolest storage zone's (a fitted
    zone by its fit, any other by the setting), to 0.1 C."""
    temps = [temp_at(f, outdoor_c, default) for f in (fits or {}).values()] or [default]
    return round(min(temps), 1)


def apply(rows, fits, default):
    """The forecast hours with inRH worked out at each hour's inside temperature (warehouse_c),
    which each row keeps as inC. Rows without fitted zones keep the setting."""
    from .weather import inside_rh
    out = []
    for r in rows:
        c = warehouse_c(fits, r.get("tempC"), default)
        out.append(dict(r, inC=c, inRH=inside_rh(r.get("dewC"), c)))
    return out


def typical_c(fits, default):
    """One inside temperature to name in sentences: the coolest storage zone's fitted value at
    the middle of its fitted outdoor range (or the setting where no zone has a fit)."""
    temps = [temp_at(f, sum(f["outdoor"]) / 2, default) if "offset" in f else default for f in (fits or {}).values()]
    return round(min(temps or [default]), 1)


def any_fitted(fits):
    return any("offset" in f for f in (fits or {}).values())


def lines(fits, default):
    """The calibration under the damp-air card's Details: none yet (the set point is used), or
    per zone its inside temperature, error on the held-back hours and hours fitted."""
    fitted = [f for f in (fits or {}).values() if "offset" in f]
    if not fitted:
        return [f"Calibration: none yet. Once your zone sensors send temperatures, a zone with "
                f"{MIN_HOURS} hours of them uses its own measured temperature."]

    def at(f):
        return temp_at(f, sum(f["outdoor"]) / 2, default)
    out = ["Inside temperature calibrated on your sensor readings, per zone, against outdoor temperature. "
           "Hours ahead use the coolest zone."]
    for f in sorted(fitted, key=at):
        out.append(f"{f['name']} {plain.num(round(at(f), 1), 1)} °C: off by {plain.num(f['maeC'], 2)} °C "
                   f"on {f['held']} held-back hours; fitted on {f['hours']}.")
    return out

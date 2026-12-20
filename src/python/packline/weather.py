"""Hourly damp-air forecast for the warehouse from the US National Weather Service API.

Two calls, no key, a User-Agent header required:
  GET /points/{lat},{lon}             -> properties.forecastHourly (a gridpoint URL)
  GET /gridpoints/CTP/109,38/forecast/hourly -> properties.periods[], one per hour
Each period has startTime with its UTC offset (local time for the office),
relativeHumidity.value in percent and dewpoint.value in degrees C.

The rule: outdoor humidity alone says little in December. Air at 0 C and 90% holds
little water; warmed to the chocolate room's 12 C set point it is at about 44%. What makes
candy canes sticky is the water the air carries, its dew point. Outdoor air gets in through
doors and gaps and mixes with the air inside (indoors(): one well-mixed room, refreshed
AIR_CHANGES times an hour). Each hour is judged by the humidity that inside air has at the
coolest room's temperature: the chocolate room set point, a setting (default 12 C,
PACKLINE_SET_POINT_C in packline.env). 65% or more for 3 hours in a row is a damp spell
(THRESHOLD_SOURCE; inside dew point about 5.6 C or more at 12 C).
Once real zone readings with temperatures arrive (POST /zones/readings), fit.py calibrates
each zone's temperature from them; until then the set point is used. Only warm, wet fronts
reach it. `base` points both calls at another server that
answers the same paths: the offline mock in docker-compose.yml.
Only fetch() touches the network; readings() is tested on a recorded response.
"""
import json
import math
import urllib.parse
import urllib.request

from . import plain
from .common import DAMP_MORE, DAMP_STEP, ESTIMATED, WORST_CASE

# The warehouse and where it is come from SCO's own location data (SC_Data.Location, loaded
# from the dataset's locations.csv): Packline.Humidity.Warehouses reads it through
# warehouses() below, and the forecast is fetched for each warehouse's coordinates. No
# coordinates live in the code. HOME is only the id offline code (tests, the screen
# fixtures) files its rows under: the dataset's one warehouse.
HOME = "LOC-WARE-001"
# The chocolate room set point (the coolest room, where damp air condenses first), and the
# humidity inside at that temperature that starts an alert. Sam's settings; setup takes the set
# point from packline.env. The alert line is the candy storage limit of the Global Cold Chain
# Alliance's commodity storage manual (Candy): relative humidity "should at no time be higher
# than 65%" (https://www.gcca.org/system/files/Candy_4_0.pdf). Callebaut's storage guide allows
# up to 70% for chocolate; the stricter candy line is used, as the room holds both.
WAREHOUSE_TEMP_C = 12
DEFAULT_THRESHOLD = 65
THRESHOLD_SOURCE = "the candy limit in the Global Cold Chain Alliance's storage manual, \"at no time higher than 65%\""
# How fast outdoor air replaces the air inside, in air changes an hour: the mean measured in
# non-residential buildings, 1.5 an hour (US EPA, Exposure Factors Handbook 2011, chapter 19,
# from Turk et al. 1987). The inside air follows the outdoor air as one well-mixed room does
# (ASHRAE Handbook, Fundamentals 2017, chapter 16, the tracer-gas mass balance, Eq. 16 to 17):
# each hour it moves 1 - exp(-1.5), about 78%, of the way to the outdoor air. A short humid
# spell outdoors is therefore less humid inside, a long one just as humid. No dehumidifier and
# no moisture taken up by cartons is assumed, so the estimate errs on the damp side.
AIR_CHANGES = 1.5
AIR_SOURCE = "a published average for commercial buildings"
# One today on every page, Fri 11 Dec, the day the stock data stops. Recorded weather (the
# offline mock) is replayed against the contest's week from Fri 11 Dec 07:00
# (mock/weather_mock.py). A live forecast follows the real clock, so it is moved by whole days
# onto the same week (to_contest): the real today shows as Fri 11 Dec, at the real hour.
CONTEST_NOW = "2026-12-11T07:00"
MIN_HOURS = 3
# Outdoor humidity this high is counted (KPI OutdoorHumidityHigh). With the setting on (off by
# default), each run of MIN_HOURS or more such hours also raises one low-severity watch issue,
# kept one per spell like the damp issues. Off by default because in winter that outdoor air
# is dry once inside (29 to 45% in the recorded week): nothing Sam can act on. The damp-inside
# rule above stays the alert.
OUTDOOR_HIGH = 85
OUTDOOR_SEVERITY = 3
API = "https://api.weather.gov"
USER_AGENT = "packline-weather-client"


def _get_json(url, timeout):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT,
                                               "Accept": "application/geo+json"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.load(resp)


def warehouses(locations):
    """The warehouses in SCO's location data: each location of type Warehouse that is not
    inactive, by id, as [{"id", "name", "lat", "lon"}]. locations: rows as dicts, from
    SC_Data.Location or locations.csv (keys in any case: uid or ID, name, type, status,
    latitude, longitude, coordinates). lat and lon come from latitude and longitude, else from
    the "lat, lon" text in coordinates; both None when the data has neither (that warehouse
    gets no forecast, only its zone sensors)."""
    def num(v):
        try:
            return None if v in (None, "") else float(v)
        except (TypeError, ValueError):
            return None
    out = []
    for raw in locations:
        r = {str(k).lower(): v for k, v in raw.items()}
        if str(r.get("type") or "").strip().lower() != "warehouse" or str(r.get("status") or "").strip() == "Inactive":
            continue
        lat, lon = num(r.get("latitude")), num(r.get("longitude"))
        if lat is None or lon is None:
            parts = str(r.get("coordinates") or "").split(",")
            lat, lon = (num(parts[0]), num(parts[1])) if len(parts) == 2 else (None, None)
            if lat is None or lon is None or not (-90 <= lat <= 90 and -180 <= lon <= 180):
                lat = lon = None
        uid = r.get("uid") or r.get("id")
        out.append({"id": uid, "name": r.get("name") or uid, "lat": lat, "lon": lon})
    return sorted(out, key=lambda w: w["id"])


def fetch(lat, lon, base=None, timeout=20):
    """The hourly forecast for a point (a warehouse's coordinates from warehouses()). With
    `base`, both calls go to that server."""
    root = (base or API).rstrip("/")
    point = _get_json(f"{root}/points/{lat:.4f},{lon:.4f}", timeout)
    hourly = point["properties"]["forecastHourly"]
    if base:
        hourly = root + urllib.parse.urlsplit(hourly).path
    return _get_json(hourly, timeout)


def contest_shift(real_day):
    """Whole days that move a live forecast onto the contest's week: real_day (the warehouse's
    date by the clock, a date) becomes Fri 11 Dec."""
    from datetime import date
    return (date.fromisoformat(CONTEST_NOW[:10]) - real_day).days


def contest_now(real_now):
    """The live "now" on the contest's calendar: Fri 11 Dec at the real hour (real_now: the
    warehouse's time by the clock, a datetime)."""
    return CONTEST_NOW[:10] + real_now.strftime("T%H:00")


def real_day(shift):
    """The real date a live forecast was fetched for, from the whole days it was moved
    (contest_shift; ^Packline("WeatherShift")): shown beside the contest's today, ISO, or None."""
    from datetime import date, timedelta
    if shift in (None, ""):
        return None
    return (date.fromisoformat(CONTEST_NOW[:10]) - timedelta(days=int(shift))).isoformat()


def to_contest(rows, days):
    """readings() moved by `days` whole days (contest_shift): same hours of the day."""
    from datetime import datetime, timedelta
    out = []
    for r in rows:
        t = datetime.fromisoformat(r["time"]) + timedelta(days=days)
        out.append(dict(r, time=t.strftime("%Y-%m-%dT%H:00")))
    return out


def move_window(data, days):
    """A damp-spell issue's window (issueData start and end) moved by `days`, when the live
    forecast's shift changes at midnight, so the issue keeps its spell."""
    from datetime import datetime, timedelta
    out = dict(data)
    for k in ("start", "end", "until"):
        if out.get(k):
            out[k] = (datetime.fromisoformat(out[k]) + timedelta(days=days)).strftime("%Y-%m-%dT%H:00")
    return out


def _vapour(t):
    """Saturation vapour pressure over water, hPa (Magnus formula, WMO constants)."""
    return 6.112 * math.exp(17.62 * t / (243.12 + t))


def inside_rh(dew_c, inside_c=WAREHOUSE_TEMP_C):
    """Humidity of outdoor air with dew point dew_c once it is at inside_c, in percent.
    At or above 100 the air would leave water on anything at inside_c."""
    if dew_c is None:
        return None
    return min(100, round(100 * _vapour(dew_c) / _vapour(inside_c)))


def _dew(e):
    """Dew point (C) of air with vapour pressure e hPa: the Magnus formula (_vapour) solved for t."""
    x = math.log(e / 6.112)
    return 243.12 * x / (17.62 - x)


def indoors(rows, inside_c=WAREHOUSE_TEMP_C, air_changes=AIR_CHANGES):
    """The forecast hours (oldest first) with the inside air worked out: inDewC, the dew point
    of the air inside once outdoor air has mixed in, and inRH, its humidity at inside_c. One
    well-mixed room refreshed air_changes times an hour: over dt hours the water in the inside air
    moves 1 - exp(-air_changes * dt) of the way to the outdoor air's (ASHRAE Fundamentals ch. 16,
    the tracer-gas mass balance). The first hour starts at the outdoor air; an hour without a dew
    point keeps the last inside air."""
    from datetime import datetime
    out, e_in, last = [], None, None
    for r in rows:
        dew = r.get("dewC")
        if dew is not None:
            e_out = _vapour(dew)
            if e_in is None:
                e_in = e_out
            else:
                try:
                    dt = (datetime.fromisoformat(r["time"]) - datetime.fromisoformat(last)).total_seconds() / 3600
                except (KeyError, TypeError, ValueError):
                    dt = 1.0
                e_in = e_out + (e_in - e_out) * math.exp(-air_changes * max(0.0, dt))
            last = r.get("time")
        d = None if e_in is None else round(_dew(e_in), 2)
        out.append(dict(r, inDewC=d, inRH=inside_rh(d, inside_c)))
    return out


def check_model(rows, room, air_changes=AIR_CHANGES):
    """The inside-air model (indoors) against measured indoor humidity: rows are hours with the
    outdoor dew point ("outdoorDewC") and a room's measured temperature and humidity
    ("<room>C", "<room>RH"), such as tests/fixtures/uci-appliances-energy-hourly.csv (UCI
    Appliances Energy Prediction, Candanedo 2017, CC BY 4.0: a house in Belgium, outdoor weather
    from Chievres airport). Each hour the model's humidity is read at the room's own temperature.
    {"hours", "bias" (model minus measured, points, averaged), "typical" (mean absolute
    difference, points)}."""
    est = indoors([{"time": r["time"], "dewC": float(r["outdoorDewC"])} for r in rows], air_changes=air_changes)
    diffs = []
    for r, e in zip(rows, est):
        t, m = float(r[room + "C"]), float(r[room + "RH"])
        diffs.append(100 * _vapour(e["inDewC"]) / _vapour(t) - m)
    n = len(diffs)
    return {"hours": n, "bias": round(sum(diffs) / n, 1), "typical": round(sum(abs(d) for d in diffs) / n, 1)}


def readings(payload, inside_c=WAREHOUSE_TEMP_C):
    """Hourly forecast JSON -> [{"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0,
    "dewC": -1.7, "inDewC": -1.7, "inRH": 39, "rainPct": 0}]. rh and dewC are outdoors; inDewC
    and inRH are the air inside once outdoor air has mixed in (indoors)."""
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
        rows.append({"time": p["startTime"][:13] + ":00", "rh": int(rh), "tempC": temp, "dewC": dew,
                     "rainPct": (p.get("probabilityOfPrecipitation") or {}).get("value")})
    return indoors(rows, inside_c)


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
    out = [{"start": s[0]["time"], "end": s[-1]["time"], "hours": len(s),
            "peak": max(r["inRH"] for r in s),
            "dewC": max((r["dewC"] for r in s if r.get("dewC") is not None), default=None),
            "outdoorPeak": max((r["rh"] for r in s if r.get("rh") is not None), default=None)}
           for s in spells]
    # The highest inside dew point of the spell, where the hours carry one (warm_rh).
    for o, s in zip(out, spells):
        d = [r["inDewC"] for r in s if r.get("inDewC") is not None]
        if d:
            o["inDewC"] = max(d)
    # The inside temperature the spell was judged at, where the hours carry one (fit.apply).
    for o, s in zip(out, spells):
        temps = [r["inC"] for r in s if r.get("inC") is not None]
        if temps:
            o["inC"] = min(temps)
    return out


def outdoor_spells(rows, level=OUTDOOR_HIGH, min_hours=MIN_HOURS, since=None):
    """Runs of consecutive hours with outdoor humidity (rh) >= level, at least min_hours
    long: one watch issue each. peak is the outdoor peak; insidePeak what that air is inside."""
    spells, cur = [], []
    for r in rows:
        if since and r["time"] < since:
            continue
        if r.get("rh") is not None and r["rh"] >= level:
            cur.append(r)
            continue
        if len(cur) >= min_hours:
            spells.append(cur)
        cur = []
    if len(cur) >= min_hours:
        spells.append(cur)
    return [{"start": s[0]["time"], "end": s[-1]["time"], "hours": len(s),
             "peak": max(r["rh"] for r in s),
             "insidePeak": max((r["inRH"] for r in s if r.get("inRH") is not None), default=None)}
            for s in spells]


def outdoor_spells_ahead(rows, now=None, level=OUTDOOR_HIGH, min_hours=MIN_HOURS):
    if not now:
        return outdoor_spells(rows, level, min_hours)
    return [s for s in outdoor_spells(rows, level, min_hours, since=now[:11] + "00:00") if s["end"] >= now]


def outdoor_issue_text(spell, inside_c=WAREHOUSE_TEMP_C):
    """The low-severity watch issue for one spell of high outdoor humidity (128 characters)."""
    inside = f", {spell['insidePeak']}% inside" if spell.get("insidePeak") is not None else ""
    return (f"Watch: outdoor humidity {spell['peak']}% {plain.span(spell['start'], plain.hour_after(spell['end']))}"
            f"{inside} at {plain.num(inside_c, 1)} °C. Damp-air issues are the alert.")


def outdoor_issue_uid(spell, location=HOME):
    """HUMO-<location>-<start hour>: apart from the damp issues (HUM-), found by window too."""
    return f"HUMO-{location}-" + spell["start"].replace(":", "")


def spells_ahead(rows, threshold=DEFAULT_THRESHOLD, now=None, min_hours=MIN_HOURS):
    """The damp spells that have not ended by `now` (an hour, "2026-12-14T09:00"): the ones
    Sam can still act on, each with one open SCO issue."""
    if not now:
        return damp_spells(rows, threshold, min_hours)
    return [s for s in damp_spells(rows, threshold, min_hours, since=now[:11] + "00:00") if s["end"] >= now]


def rule(threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C, min_hours=MIN_HOURS):
    """The alert rule in the words the screens show. An hour counts when its inside humidity,
    rounded to a whole percent (inside_rh), reaches the threshold, from a dew point read to
    0.1 °C: so the dew point named is the lowest such reading that counts (7.2 °C at 60%
    and 15 °C: 59.6% inside, shown and counted as 60%; 5.6 °C at 65% and the 12 °C set
    point). The dew point is the inside air's (indoors). source: where the line comes from."""
    v = (threshold - 0.5) / 100 * _vapour(inside_c) / 6.112
    dew = math.ceil(round(10 * 243.12 * math.log(v) / (17.62 - math.log(v)), 6)) / 10
    source = f"{threshold}% is {THRESHOLD_SOURCE}." if threshold == DEFAULT_THRESHOLD else f"{threshold}% is your setting."
    return {"threshold": threshold, "insideC": inside_c, "minHours": min_hours,
            "dewC": round(dew, 1), "advice": DAMP_STEP, "source": source,
            # Short: the page shows the source of the threshold on its own line ("Why 65%").
            "text": (f"Outdoor air gets in through doors and gaps. Each hour counts by its humidity once it is at "
                     f"{plain.num(inside_c, 1)} °C inside. {threshold}% or more for {min_hours} hours is a damp spell.")}


def outdoor_high(rows, since=None, level=OUTDOOR_HIGH, threshold=DEFAULT_THRESHOLD, issue=False):
    """Hours with outdoor humidity at `level` or more, how many of them are damp inside too,
    and the spells that raise a watch issue (with the setting on)."""
    hours = [r for r in rows if (not since or r["time"] >= since) and r.get("rh") is not None and r["rh"] >= level]
    damp = [r for r in hours if r.get("inRH") is not None and r["inRH"] >= threshold]
    days = sorted({r["time"][:10] for r in hours})
    spells = outdoor_spells(rows, level, since=since)
    dry = [r["inRH"] for r in hours if r.get("inRH") is not None and r["inRH"] < threshold]
    head = (f"Outdoors {level}% or more: {plain.count(len(hours), 'hour')} on {plain.count(len(days), 'day')}, "
            f"{len(damp)} of those hours damp inside.")
    if issue:
        tail = " Each spell is a low-severity watch issue."
    else:
        tail = " No issue: cold air is dry once inside (a setting can turn watch issues on)."
    return {"level": level, "hours": len(hours), "days": len(days), "dampInside": len(damp),
            "dryInside": [min(dry), max(dry)] if dry else None,
            "issue": bool(issue), "spells": spells, "text": head + tail}


def rule_line(humidity):
    """The damp-air card's one line: the rule that raises an issue, and why the hours of high
    outdoor humidity outside a spell raise none (their air is under the threshold once
    inside). Like an alert rule with a "for" duration: an hour over the line is pending, the
    issue fires once min_hours in a row are over it."""
    h = humidity or {}
    r, o = h.get("rule") or {}, h.get("outdoor") or {}
    if not r:
        return None
    out = f"Rule: {r['threshold']}% humidity or more inside for {r['minHours']} hours in a row."
    dry = o.get("dryInside")
    if o.get("hours") and dry:
        n = o["hours"] - o["dampInside"]
        out += f" {n} of {o['hours']} humid hours outdoors stay at {dry[0]} to {dry[1]}% inside."
    return out


def rule_face(humidity):
    """The damp-air card's face: one short sentence a warehouse manager reads at a glance.
    The rule and its counts (rule_line) are under Details."""
    o = (humidity or {}).get("outdoor") or {}
    if o.get("hours") and o.get("dryInside"):
        return "Only this spell is damp inside; the other humid hours are cold air that dries out."
    return "Only this spell is damp inside."


def setting_line(inside_c=WAREHOUSE_TEMP_C, fitted=False):
    """The temperature the rule assumes, and that it is a setting (Details). Once real zone
    readings calibrate a zone (fit.py), the set point is only what the other zones keep."""
    if fitted:
        return f"A zone without its own readings uses the chocolate room's {plain.num(inside_c, 1)} °C."
    return f"Inside temperature: {plain.num(inside_c, 1)} °C, {set_point_source(inside_c)}. Change it in Settings."


# Where the 12 °C default comes from: chocolate storage guidance gives 12 to 18 °C (Callebaut's
# storage guide, "Confectionery shelf life: good storage practices"); the cool end is where damp
# air condenses first, so the rule is strictest there.
STORAGE_RANGE_C = (12, 18)


def set_point_source(inside_c=WAREHOUSE_TEMP_C):
    """Why the set point is what it is, in a few words (Details, Settings, README)."""
    lo, hi = STORAGE_RANGE_C
    if float(inside_c) == lo:
        return f"the cool end of the {lo}–{hi} °C chocolate storage range"
    return f"chocolate storage guides give {lo}–{hi} °C"


FEED_WORDS = {"none": "none, as no reading has come in",
              "yours": "your readings"}


def basis_line(inside_c=WAREHOUSE_TEMP_C, fitted=False, feed="none"):
    """Which hours the damp-air rule reads from where, in one plain line (card and README).
    feed: whether a zone sensor has sent readings (zones.feed_state)."""
    ahead = f"forecast air at about {plain.num(inside_c, 1)} °C, calibrated on your sensors" if fitted else "the forecast"
    return f"Hours ahead: {ahead}. Past hours: {FEED_WORDS.get(feed, FEED_WORDS['none'])}."


def method_line(dew_c, inside_c=WAREHOUSE_TEMP_C, peak=None, fitted=False):
    """How an estimated inside humidity is worked out, in one plain line (the damp card and the
    Weather page), and that a sensor's readings replace it: the forecast's dew point is the
    water in the outdoor air; the same air at the inside temperature has that relative humidity
    (inside_rh: Magnus formula, WMO constants)."""
    if dew_c is None or peak is None:
        return None
    at = f"about {plain.num(inside_c, 1)} °C, as your sensors measured" if fitted else f"the chocolate room's {plain.num(inside_c, 1)} °C"
    return (f"How {peak}% is worked out: outdoor air (dew point up to {plain.num(dew_c, 1)} °C) gets in through doors and gaps; "
            f"at {at} it is about {peak}% humidity. A damp meter or sensor reading replaces this estimate.")


def estimate_line():
    """What the estimate assumes and that readings replace it, in one plain line (the damp
    card's Details)."""
    return "Worst case: no dehumidifier, outdoor air coming in. A damp reading replaces it."


def estimate_why():
    """The damp card's why line beside its "Worst case" face: what the worst case assumes and
    what replaces it, without saying "Worst case" a second time."""
    rest = estimate_line()[len("Worst case: "):]
    return rest[:1].upper() + rest[1:]


def estimate_words(inside_c=WAREHOUSE_TEMP_C, fitted=False):
    """How a modelled inside humidity is labelled wherever it is shown: from the forecast, at
    the set point (or at the temperature real readings calibrated)."""
    at = f"at about {plain.num(inside_c, 1)} °C (calibrated)" if fitted else f"at the chocolate room's {plain.num(inside_c, 1)} °C"
    return f"{ESTIMATED} {at}"


def summary(rows, threshold=DEFAULT_THRESHOLD, since=None, inside_c=WAREHOUSE_TEMP_C, outdoor_issue=False):
    ahead = [r for r in rows if (not since or r["time"] >= since) and r.get("inRH") is not None]
    return {"source": "nws", "threshold": threshold, "rule": rule(threshold, inside_c),
            "readings": len(rows), "spells": damp_spells(rows, threshold, since=since),
            # The hours the check looked at: so a forecast with no damp spell can say so.
            "ahead": {"hours": len(ahead), "until": ahead[-1]["time"] if ahead else None,
                      "peakInside": max((r["inRH"] for r in ahead), default=None)},
            "outdoor": outdoor_high(rows, since, threshold=threshold, issue=outdoor_issue)}


def no_damp_note(humidity):
    """What the Plan says in place of the damp-air card when no damp spell is forecast (or no
    forecast is in yet), in plain words, so the card never just disappears. None with a spell."""
    h = humidity or {}
    if h.get("spells"):
        return None
    if h.get("error") or not (h.get("ahead") or {}).get("hours"):
        return "No weather forecast yet, so no damp-air check today. It is fetched every hour."
    a, r = h["ahead"], h.get("rule") or {}
    days = max(1, math.ceil(a["hours"] / 24))
    return (f"No damp air forecast for the next {plain.count(days, 'day')}: inside, the air stays at "
            f"about {a['peakInside']}% or less, under the {r.get('threshold', DEFAULT_THRESHOLD)}% line.")


def issue_text(spell, threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C):
    """The SCO issue for one damp spell, in words Sam reads (SCO keeps 128 characters). The
    humidity inside is a model of the forecast, and says so; the step is the issue's nextStep."""
    inside_c = spell.get("inC", inside_c)
    w = warm_rh(spell, inside_c)
    warm = f", {w}% at {WARM_C} °C" if w is not None and spell.get("inC", inside_c) < WARM_C else ""
    return (f"Damp air {plain.span(spell['start'], plain.hour_after(spell['end']))}: {WORST_CASE.lower()} "
            f"{spell['peak']}% humidity inside at {plain.num(inside_c, 1)} °C{warm}.")


# ---------------------------------------------------------------- one SCO issue per spell
# A forecast moves: an hour later the same front can start an hour later or earlier. The
# issue of a spell is therefore found by its time window, not by its start hour: a spell
# that overlaps an issue's window is that issue's spell, and the issue is updated.
AUTO_NOTE = "Closed by Packline: "


def _hour(uid):
    """"HUM-LOC-WARE-001-2026-12-16T2200" -> "2026-12-16T22:00" (issues raised before the
    window was kept in issueData)."""
    tail = uid.rsplit("-", 3)
    stamp = "-".join(tail[-3:]) if len(tail) == 4 else ""
    return stamp[:13] + ":" + stamp[13:15] if len(stamp) == 15 and stamp[10] == "T" else None


def data_end(data):
    """The last damp hour of an issue's window from its issueData. Issues keep "until", the
    hour the spell is over (the time every page and description shows); issues raised before
    keep "end", the last damp hour."""
    data = data or {}
    if data.get("until"):
        from datetime import datetime, timedelta
        return (datetime.fromisoformat(data["until"]) - timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M")
    return data.get("end")


def window_data(spell):
    """A spell's window as an issue keeps it: {"start", "until"}, until being the hour after
    the last damp hour, as the pages and the description say it ("to 02:00")."""
    return {"start": spell["start"], "until": plain.hour_after(spell["end"])}


def issue_window(uid, data=None):
    """The (start, end) hours a damp-spell issue stands for: from its issueData, or from
    the start hour in its uid. end is the last damp hour."""
    data = data or {}
    start = data.get("start") or _hour(uid)
    return start, data_end(data) or start


def overlaps(a_start, a_end, b_start, b_end):
    """Two spells overlap when they share an hour ("end" is the start of the last hour)."""
    return a_start <= b_end and b_start <= a_end


def plan_issues(spells, issues, now, what="damp spell", text=None):
    """What to do with SCO's damp-spell issues so that each spell ahead has one open issue.

    spells: the spells ahead (damp_spells, not ended by `now`).
    issues: the location's damp-spell issues in SCO, as {"uid", "start", "end", "status",
            "note"} (status "open" or "closed"; note the resolution note).
    Returns {"create": [spell], "update": [{"uid", "spell", "reopen"}], "close": [{"uid",
    "note"}], "issueOf": {spell start: uid}}:
      - a spell that overlaps an open issue updates it (its window, peak and text), also
        when only its text (text(spell), SCO's first 128 characters) differs, as after a
        new warehouse temperature;
      - a second open issue on the same spell is closed as a duplicate;
      - a spell whose issue Sam closed raises nothing again; one whose issue Packline closed
        because the spell had left the forecast opens that issue again;
      - an open issue whose spell is gone is closed: passed, or no longer in the forecast."""
    spells = sorted(spells, key=lambda s: s["start"])
    issues = sorted([i for i in issues if i.get("start")], key=lambda i: (i["start"], i["uid"]))
    used, plan = set(), {"create": [], "update": [], "close": [], "issueOf": {}}
    for s in spells:
        hits = [i for i in issues if i["uid"] not in used and overlaps(s["start"], s["end"], i["start"], i["end"])]
        open_hits = [i for i in hits if i.get("status") != "closed"]
        if open_hits:
            keep = open_hits[0]
            used.add(keep["uid"])
            if ((keep["start"], keep["end"], keep.get("peak")) != (s["start"], s["end"], s["peak"])
                    or (text and keep.get("text") is not None and keep["text"] != text(s)[:128])):
                plan["update"].append({"uid": keep["uid"], "spell": s, "reopen": False})
            for dup in open_hits[1:]:
                used.add(dup["uid"])
                plan["close"].append({"uid": dup["uid"], "note": AUTO_NOTE + f"same {what} as " + keep["uid"] + "."})
            plan["issueOf"][s["start"]] = keep["uid"]
            continue
        if hits:
            done = hits[0]
            used.update(i["uid"] for i in hits)
            if (done.get("note") or "").startswith(AUTO_NOTE):
                plan["update"].append({"uid": done["uid"], "spell": s, "reopen": True})
            plan["issueOf"][s["start"]] = done["uid"]
            continue
        plan["create"].append(s)
    for i in issues:
        if i["uid"] in used or i.get("status") == "closed":
            continue
        gone = f"the {what} has passed." if i["end"] < now else f"the {what} is no longer in the forecast."
        plan["close"].append({"uid": i["uid"], "note": AUTO_NOTE + gone})
    return plan


def issue_uid(spell, location=HOME):
    """The uid a new damp-spell issue gets (HUM-<location>-<start hour>)."""
    return f"HUM-{location}-" + spell["start"].replace(":", "")


def issue_of(spell, issues):
    """The SCO issue that stands for one spell: an open one overlapping it, else a closed
    one, else None (not raised yet)."""
    hits = [i for i in issues if i.get("start") and overlaps(spell["start"], spell["end"], i["start"], i["end"])]
    hits.sort(key=lambda i: (i.get("status") == "closed", i["start"], i["uid"]))
    return hits[0]["uid"] if hits else None


# The chocolate room warmed to the top of Callebaut's 12 to 18 °C storage range: the same water
# in the air is less humid when warmer (inside_rh). The damp card's action, the SCO issue's
# step and option 2 of its SOP, and the Weather page all give this figure, from warm_rh.
WARM_C = 18


def warm_rh(spell, inside_c=WAREHOUSE_TEMP_C):
    """The spell's worst case with the room at WARM_C: the humidity its inside air (the highest
    inside dew point of the spell, else the outdoor one) has at WARM_C. A spell kept with its
    peak only (an SCO issue's key) gives the same water from the peak at the room's temperature.
    None without either."""
    d = spell.get("inDewC") if spell.get("inDewC") is not None else spell.get("dewC")
    if d is not None:
        return inside_rh(d, WARM_C)
    if spell.get("peak") is None:
        return None
    e = spell["peak"] / 100 * _vapour(spell.get("inC", inside_c))
    return min(100, round(100 * e / _vapour(WARM_C)))


def warm_step(spell, threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C):
    """The damp card's action when warming the room brings the worst case under the damp line:
    "Warm the chocolate room to 18 °C: worst case 64%, under the damp line." None when the room
    is at WARM_C already, there is no dew point, or 18 °C would still be damp (then the step is
    common.DAMP_STEP)."""
    w = warm_rh(spell, inside_c)
    if w is None or spell.get("inC", inside_c) >= WARM_C or w >= threshold:
        return None
    return f"Warm the chocolate room to {WARM_C} °C: worst case {w}%, under the damp line."


def sop_recommendation(spell, threshold=DEFAULT_THRESHOLD, inside_c=WAREHOUSE_TEMP_C):
    """The forecast issue's recommendation: seal the dock before the spell starts. Readings
    never reword the forecast's issue: a damp reading opens its own zone's issue."""
    start = spell.get("start")
    before = plain.at(start) if start else "the spell"
    if warm_step(spell, threshold, inside_c):
        return f"Option 2 before {before}: warm the chocolate room to {WARM_C} °C, then seal the dock."
    return f"Option 1 before {before}: seal the dock."


def damp_sop(spell, rows, inside_c=WAREHOUSE_TEMP_C, threshold=DEFAULT_THRESHOLD, zone=None, stored=None, exposed=None):
    """The damp-air issue's SOP (SCO issue analysis, Packline.DampAirSOP): why the air is
    damp, what it puts at risk, what to do, and three options. spell: the issue's window
    (start, end, peak); rows: the forecast hours inside it. zone (its name) and stored (what
    it holds): a spell a zone's sensor measured, whose SOP starts with checking that stock.
    exposed: which zones the damp air reaches and what is stored there (samples.exposure_line),
    the impact of a forecast spell when the lots' places are known."""
    start, end, peak = spell.get("start"), spell.get("end"), spell.get("peak")
    if zone:
        when = plain.span(start, plain.hour_after(end)) if start and end else "last week"
        goods = stored or "stock"
        read = f"Readings in the {zone.lower()} showed"
        return {
            "rootCause": (f"{read} up to {peak}% humidity {when}, at or over the "
                          f"{threshold}% damp line for {plain.count(spell.get('hours') or 0, 'hour')} in a row."),
            "impact": f"The {goods} stored there may have taken on damp: sticky or soft goods, damp cartons.",
            "recommendation": f"Option 1: check the {goods} cases put away there that day.",
            "options": [
                {"n": "1", "name": f"Check the {goods}", "recommended": 1, "feasibility": 9, "hours": 1,
                 "description": f"Open and check the {goods} cases in the {zone.lower()} for sticky or soft goods; pull damaged cases."},
                {"n": "2", "name": "Seal the dock", "recommended": 0, "feasibility": 8, "hours": 1,
                 "description": "Keep dock doors shut while receiving; the damp came in at the dock next to the zone."},
                {"n": "3", "name": "Escalate to facilities", "recommended": 0, "feasibility": 7, "hours": 4,
                 "description": "Ask the facilities lead for a dehumidifier for the zone if it happens again."},
            ],
        }
    dews = [r["dewC"] for r in rows if r.get("dewC") is not None]
    dew = max(dews) if dews else None
    hours = len([r for r in rows if (r.get("inRH") or 0) >= threshold]) or len(rows)
    when = plain.span(start, plain.hour_after(end)) if start and end else "in the forecast"
    # The same figure as the card's action (warm_rh on the spell), else from the hours' dew point.
    warm = warm_rh(spell, inside_c) if warm_rh(spell, inside_c) is not None else (inside_rh(dew, WARM_C) if dew is not None else None)
    warm_first = warm_step(spell, threshold, inside_c) is not None
    dew_txt = f"Outdoor dew point up to {plain.num(dew, 1)} °C" if dew is not None else "Moist outdoor air"
    return {
        "rootCause": (f"{dew_txt} {when}: once inside at {plain.num(inside_c, 1)} °C that is up to {peak}% "
                      f"humidity, at or over the {threshold}% damp line for {plain.count(hours, 'hour')}."),
        "impact": (exposed + " Open dock doors bring the air straight in.") if exposed else (
                   "Candy, chocolate and cookies near the dock can sweat or soften, and cartons take on "
                   "damp; open dock doors bring the air straight in."),
        "recommendation": sop_recommendation(spell, threshold, inside_c),
        "options": [
            {"n": "1", "name": "Seal the dock", "recommended": 0 if warm_first else 1, "feasibility": 9, "hours": 1,
             "description": f"{DAMP_STEP} {DAMP_MORE}"},
            {"n": "2", "name": f"Warm the air to {WARM_C} °C", "recommended": 1 if warm_first else 0, "feasibility": 6, "hours": 0,
             "description": (f"Raise the heating to {WARM_C} °C for the spell: humidity inside falls to about "
                             f"{warm}%" + (", still damp: only with option 1, not instead." if warm >= threshold else ".")
                             if warm is not None else f"Raise the heating to {WARM_C} °C for the spell.")},
            {"n": "3", "name": "Escalate to facilities", "recommended": 0, "feasibility": 7, "hours": 4,
             "description": "Ask the facilities lead for a dehumidifier at the dock if the spell peaks at 80% or more."},
        ],
    }


def check_reply(changes):
    """POST /humidity/check's answer, from Packline.Humidity.Check's counts: what this check
    changed, what is open in SCO now, and one sentence that says what the numbers mean. A
    check right after setup raises nothing new, since setup already raised each spell's issue;
    the sentence says so, so zeros read as "up to date", not as "nothing found"."""
    out = changes.get("outdoor") or {}
    reply = {"issuesRaised": int(changes.get("raised") or 0), "issuesUpdated": int(changes.get("updated") or 0),
             "issuesClosed": int(changes.get("closed") or 0), "watchRaised": int(out.get("raised") or 0),
             "dampIssuesOpen": int(changes.get("open") or 0)}
    did = [f"{plain.count(reply['issuesRaised'], 'new damp-air issue')} raised" if reply["issuesRaised"] else "",
           f"{plain.count(reply['issuesUpdated'], 'issue')} updated" if reply["issuesUpdated"] else "",
           f"{plain.count(reply['issuesClosed'], 'issue')} closed" if reply["issuesClosed"] else "",
           f"{plain.count(reply['watchRaised'], 'outdoor watch issue')} raised" if reply["watchRaised"] else ""]
    did = [d for d in did if d]
    now = f"{plain.count(reply['dampIssuesOpen'], 'damp-air issue')} open in SCO"
    reply["summary"] = (f"Forecast fetched: {'; '.join(did)}. {now[0].upper() + now[1:]}." if did else
                        f"Forecast fetched: nothing new. The {now} already "
                        f"{'covers' if reply['dampIssuesOpen'] == 1 else 'cover'} every damp spell (one issue each, "
                        "raised by setup or an earlier check)." if reply["dampIssuesOpen"] else
                        "Forecast fetched: no damp spell, so no damp-air issue is open.")
    return reply

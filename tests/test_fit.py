"""The chocolate room set point the damp-air rule uses, the optional calibration of each zone's
temperature from real sensor readings (packline.fit), and the one convention for a damp
spell's end: the hour it is over, on cards, descriptions and issueData."""
import json
import os

import pytest

from packline import fit, plain, weather, zones

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RECORDED = os.path.join(ROOT, "tests", "fixtures", "nws-hourly-ctp-109-38-2026-12-10.json")


def test_least_squares_finds_the_line_and_refuses_no_spread():
    assert fit.least_squares([0, 1, 2, 3], [5, 7, 9, 11]) == (5.0, 2.0)
    assert fit.least_squares([4, 4, 4], [1, 2, 3]) is None
    assert fit.least_squares([1], [1]) is None


def test_the_last_quarter_is_held_back_and_scored():
    """20 hours: 15 fitted, the latest 5 held back; the error is measured on those 5 only."""
    pairs = [(f"2030-01-01T{h:02d}:00", float(h), 10 + 0.5 * h) for h in range(20)]
    pairs[-1] = (pairs[-1][0], 19.0, 10 + 0.5 * 19 + 2.5)      # one held-back hour off by 2.5
    f = fit.zone_fit(pairs)
    assert (f["hours"], f["held"], f["offset"], f["slope"]) == (15, 5, 10.0, 0.5)
    assert f["maeC"] == 0.5 and f["outdoor"] == [0.0, 14.0]


def test_a_zone_with_too_few_hours_keeps_the_setting():
    pairs = [(f"2030-01-01T{h:02d}:00", float(h), 12.0 + h) for h in range(10)]   # 8 fitted, under 12
    f = fit.zone_fit(pairs)
    assert "offset" not in f and f["hours"] == 8
    assert fit.temp_at(f, 5.0, 12) == 12
    assert fit.warehouse_c({"X": f}, 5.0, 12) == 12
    assert fit.lines({"X": dict(f, name="X")}, 12) == [
        "Calibration: none yet. Once your zone sensors send temperatures, a zone with "
        "12 hours of them uses its own measured temperature."]


def test_no_readings_no_fit():
    """A fresh install has no sensor readings: every zone keeps the set point, and the card says so."""
    fits = fit.zone_fits([], fit.recorded_outdoor(RECORDED))
    assert not fit.any_fitted(fits) and fit.typical_c(fits, 12) == 12
    assert fit.lines(fits, 12)[0].startswith("Calibration: none yet.")


def test_readings_a_sensor_sent_calibrate_their_zone():
    """Once a zone has 12 or more hours of readings with temperatures, its fit is used and
    shown as calibrated: chocolate room readings at about 12 °C on the recorded forecast's
    hours, the last quarter held back."""
    outdoor = fit.recorded_outdoor(RECORDED)
    hours = sorted(outdoor)[:24]
    sent = [{"zoneId": "CHOC", "zoneName": "Chocolate room", "readingTime": t.replace("T", " "),
             "temperatureC": round(11.5 + 0.1 * outdoor[t], 1)} for t in hours]
    fits = fit.zone_fits(sent, outdoor)
    f = fits["CHOC"]
    assert (f["hours"], f["held"]) == (18, 6) and f["maeC"] < 0.1
    assert "offset" not in fits["CANDY"]
    lines = fit.lines(fits, 12)
    assert lines[0].startswith("Inside temperature calibrated on your sensor readings")
    assert lines[1].startswith("Chocolate room ") and "held-back hours; fitted on 18." in lines[1]
    assert weather.setting_line(12, True) == "A zone without its own readings uses the chocolate room's 12 °C."


def test_the_set_point_says_where_12_comes_from():
    """12 °C is the cool end of the 12-18 °C chocolate storage range; another value says the range."""
    assert weather.setting_line(12) == ("Inside temperature: the chocolate room's 12 °C, the cool end of the "
                                        "12–18 °C chocolate storage range. Change it under Settings.")
    assert "chocolate storage guides give 12–18 °C" in weather.setting_line(15)


def test_hours_ahead_use_the_set_point_and_a_calibration_moves_them():
    """At the 12 °C set point the recorded Tuesday spell is 25 hours, peak 94%; at 15 °C the
    same air is damp for 17 hours, peak 78%: the set point is what the figure rests on."""
    payload = json.load(open(RECORDED))
    rows = weather.to_contest(weather.readings(payload), 1)
    at_set_point = weather.spells_ahead(fit.apply(rows, {}, 12), now=weather.CONTEST_NOW)
    assert [(s["start"], s["end"], s["hours"], s["peak"], s["inC"]) for s in at_set_point] == [
        ("2026-12-15T03:00", "2026-12-16T03:00", 25, 94, 12)]
    warmer = weather.spells_ahead(fit.apply(rows, {}, 15), now=weather.CONTEST_NOW)
    assert [(s["hours"], s["peak"]) for s in warmer] == [(17, 78)]


def test_a_spell_ends_at_the_same_hour_on_the_card_the_description_and_the_issue():
    """One convention: a spell's end is the hour it is over (exclusive), the time the card and
    SCO's description show; the issueData keeps it as "until", and reading it back gives the
    last damp hour the rules work with."""
    spell = {"key": "ALL-2026121506", "zoneId": "ALL", "zoneName": "Whole warehouse (forecast)",
             "start": "2026-12-15T06:00", "end": "2026-12-16T01:00", "hours": 20, "peak": 78,
             "source": "forecast", "state": "open"}
    w = zones.spell_issue(spell)
    data = json.loads(w["issueData"])
    assert "end" not in data and data["until"] == "2026-12-16T02:00"
    shown = plain.span(spell["start"], plain.hour_after(spell["end"]))
    assert shown == "Tue 15 Dec 06:00 to Wed 16 Dec 02:00" and shown in w["description"]
    assert weather.data_end(data) == spell["end"]
    assert weather.issue_window("HUM-x", data) == (spell["start"], spell["end"])
    # An issue raised before keeps "end", the last damp hour.
    assert weather.data_end({"start": "2026-12-15T06:00", "end": "2026-12-16T01:00"}) == "2026-12-16T01:00"


@pytest.mark.parametrize("key", ["start", "until"])
def test_a_moved_window_moves_until_too(key):
    moved = weather.move_window({"start": "2026-12-13T06:00", "until": "2026-12-14T02:00"}, -1)
    assert moved[key] == {"start": "2026-12-12T06:00", "until": "2026-12-13T02:00"}[key]


def test_every_place_names_the_set_point():
    """The damp-air KPI SCO shows, the README and the rule agree: hours ahead are judged at the
    chocolate room set point, a setting (12 °C by default, PACKLINE_SET_POINT_C), and no text
    calls it fitted on the sample week."""
    sp = plain.num(weather.WAREHOUSE_TEMP_C, 1)
    kpi = json.load(open(os.path.join(ROOT, "kpi", "WarehouseHumidityHigh.json")))["description"]
    assert f"chocolate room set point, {sp} C" in kpi and "fitted" not in kpi
    # Kept short: with a 200-character description SCO CE 2026.1-1.7.3's KPI task raised no
    # damp-air issue at all; with this one it raises one per spell.
    assert len(kpi) <= 120
    readme = open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()
    assert f"the chocolate room's {sp} °C" in readme and "placeholder" not in readme and "set point" not in readme
    env = open(os.path.join(ROOT, "packline.env")).read()
    assert f"PACKLINE_SET_POINT_C={sp}" in env


def test_issue_kpi_descriptions_fit_scos_issue_field():
    """SCO copies an issue KPI's description into each issue it raises (128 characters); a
    longer one made SCO CE raise no issue at all for that KPI, without an error. Every issue
    KPI's description stays within it (the damp-air one well within, above)."""
    for name in os.listdir(os.path.join(ROOT, "kpi")):
        k = json.load(open(os.path.join(ROOT, "kpi", name)))
        if k.get("issueKpi"):
            assert len(k["description"]) <= 128, (k["name"], len(k["description"]))

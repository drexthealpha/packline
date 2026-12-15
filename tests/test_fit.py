"""Each zone's inside temperature, fitted from its own sensor history (packline.fit), and the
one convention for a damp spell's end: the hour it is over, on cards, descriptions and issueData."""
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
    assert fit.temp_at(f, 5.0, 15) == 15
    assert fit.warehouse_c({"X": f}, 5.0, 15) == 15
    assert fit.lines({"X": dict(f, name="X")}, 15) == ["Inside temperature: the 15 °C setting (no zone has 12 sensor hours to fit)."]


def test_the_sample_sensors_fit_on_19_hours_and_the_chocolate_room_is_coolest():
    """The sensors (sample data, to Fri 11 Dec 06:00) overlap the recorded forecast's own hours
    from Thu 10 Dec 06:00: 25 hours per storage zone, 19 fitted and 6 held back. Each zone's
    temperature hardly follows the outdoor air (slopes near 0), so the fit reads the zone's
    own level: candy aisle 14.9, cookie aisle 15, chocolate room 12 °C, within 0.3 °C on the
    held-back hours. Hours ahead use the coolest, the chocolate room."""
    fits = fit.zone_fits(zones.generate(), fit.recorded_outdoor(RECORDED))
    assert set(fits) == {"CANDY", "COOKIE", "CHOC"}          # the dock holds no stock
    for f in fits.values():
        assert (f["hours"], f["held"]) == (19, 6) and abs(f["slope"]) < 0.05 and f["maeC"] < 0.3
    assert fit.typical_c(fits, 15) == 12.0
    lines = fit.lines(fits, 15)
    assert lines[0].startswith("Inside temperature fitted on sample sensor data")
    assert lines[1] == "Chocolate room 12 °C: off by 0.18 °C on 6 held-back hours; fitted on 19."


def test_hours_ahead_use_the_fit_and_the_spell_follows_it():
    """At the 15 °C setting the recorded Tuesday spell is 20 hours, peak 78%; at the chocolate
    room's fitted 12 °C the same air is damp for 30 hours, peak 94%."""
    payload = json.load(open(RECORDED))
    rows = weather.to_contest(weather.readings(payload), 1)
    before = weather.spells_ahead(rows, now=weather.CONTEST_NOW)
    assert [(s["hours"], s["peak"]) for s in before] == [(20, 78)]
    fits = fit.zone_fits(zones.generate(), fit.recorded_outdoor(RECORDED))
    after = weather.spells_ahead(fit.apply(rows, fits, 15), now=weather.CONTEST_NOW)
    assert [(s["start"], s["end"], s["hours"], s["peak"], s["inC"]) for s in after] == [
        ("2026-12-15T00:00", "2026-12-16T05:00", 30, 94, 12.0)]
    # No zone fitted: the setting, the same answer as before.
    same = weather.spells_ahead(fit.apply(rows, {}, 15), now=weather.CONTEST_NOW)
    assert [dict(s, inC=None) for s in same] == [dict(s, inC=None) for s in before] and same[0]["inC"] == 15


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


def test_every_place_names_the_temperature_the_fit_computes():
    """The damp-air KPI SCO shows, the README and the fit agree: hours ahead are judged at the
    coolest zone's fitted temperature (the chocolate room), and the setting is what a zone
    with too few sensor hours keeps. No text names a temperature the fit does not compute."""
    fits = fit.zone_fits(zones.generate(), fit.recorded_outdoor(RECORDED))
    cool = plain.num(fit.typical_c(fits, weather.WAREHOUSE_TEMP_C), 1)
    setting = plain.num(weather.WAREHOUSE_TEMP_C, 1)
    kpi = json.load(open(os.path.join(ROOT, "kpi", "WarehouseHumidityHigh.json")))["description"]
    assert f"warmed to the chocolate room, {cool} C" in kpi and f"{setting} C" not in kpi
    # Kept short: with a 200-character description SCO CE 2026.1-1.7.3's KPI task raised no
    # damp-air issue at all; with this one it raises one per spell.
    assert len(kpi) <= 120
    readme = open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()
    assert f"chocolate room {cool} °C" in readme


def test_issue_kpi_descriptions_fit_scos_issue_field():
    """SCO copies an issue KPI's description into each issue it raises (128 characters); a
    longer one made SCO CE raise no issue at all for that KPI, without an error. Every issue
    KPI's description stays within it (the damp-air one well within, above)."""
    for name in os.listdir(os.path.join(ROOT, "kpi")):
        k = json.load(open(os.path.join(ROOT, "kpi", name)))
        if k.get("issueKpi"):
            assert len(k["description"]) <= 128, (k["name"], len(k["description"]))

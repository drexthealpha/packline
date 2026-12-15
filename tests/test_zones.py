"""Packline's own dataset (docs/DATASET.md): the zone sensor readings and what the Weather
page says about them."""
import csv
import hashlib

from packline import zones
from packline.__main__ import main

# docs/DATASET.md quotes this checksum: the generator writes the same file every run.
SHA256 = "8ab48d10200b702ac06cb4376955a3b507480d299a045c06577a388965131a72"


def test_same_seed_same_file(tmp_path):
    assert main(["zones", "--out", str(tmp_path)]) == 0
    path = tmp_path / zones.FILE
    assert hashlib.sha256(path.read_bytes()).hexdigest() == SHA256
    rows = list(csv.DictReader(open(path, encoding="utf-8")))
    assert len(rows) == 4 * 168 and list(rows[0]) == zones.COLUMNS
    assert rows[0]["readingTime"] == "2026-12-04 07:00:00" and rows[-1]["readingTime"] == "2026-12-11 06:00:00"
    assert len({r["uid"] for r in rows}) == len(rows)
    assert zones.generate(12) != zones.generate()


def test_readings_stay_in_range():
    for r in zones.generate():
        assert 30 <= r["relativeHumidity"] <= 95 and 7 <= r["temperatureC"] <= 17


def test_the_wet_front_shows_in_the_candy_aisle_only():
    s = zones.summary(zones.generate())
    by = {z["zoneId"]: z for z in s["zones"]}
    assert [z["zoneId"] for z in s["zones"]] == ["DOCK", "CANDY", "COOKIE", "CHOC"]
    candy = by["CANDY"]["spells"]
    assert [(x["start"], x["end"]) for x in candy] == [("2026-12-09T10:00", "2026-12-09T14:00")]
    assert candy[0]["text"].startswith("Wed 9 Dec, 10:00-15:00, peak ") and candy[0]["text"].endswith("(sample, not measured).")
    assert by["COOKIE"]["spells"] == [] and by["CHOC"]["spells"] == []
    assert len(by["DOCK"]["spells"]) == 5 and not by["DOCK"]["storage"]   # weekday receiving hours
    dock = next(z for z in s["zones"] if z["zoneId"] == "DOCK")
    assert s["text"] == ("Sample data, not measured, so no SCO issue. Damp inside last week: Candy aisle 1 spell. Receiving dock: "
                         f"{len(dock['spells'])} damp spells, {dock['hoursDamp']} damp hours, normal while the doors "
                         "are open for receiving.")


def test_threshold_setting_counts():
    s = zones.summary(zones.generate(), threshold=55)
    assert {z["zoneId"] for z in s["zones"] if z["spells"]} >= {"DOCK", "CANDY", "COOKIE"}
    assert zones.summary([])["text"] == "No zone readings loaded."


def _est(start_hour, damp, n=8, day="2030-01-07"):
    """Forecast hours from start_hour: inRH 82 for the hours in damp, else 30."""
    return [{"time": f"{day}T{h:02d}:00", "inRH": 82 if h in damp else 30} for h in range(start_hour, start_hour + n)]


def test_generated_sample_readings_open_no_issue():
    """The generated week never reaches SCO's damp-air KPI: its 9 Dec candy-aisle spell shows on
    the Weather page as sample data, and opens no SCO issue (an event that did not happen)."""
    assert zones.inside_rows([], zones.generate()) == []
    assert zones.damp_keys(zones.inside_rows([], zones.generate()), "2026-12-11T07:00") == []
    # With the forecast: only the forecast's spell, never a zone's.
    est = _est(10, {12, 13, 14, 15})
    keys = zones.damp_keys(zones.inside_rows(est, zones.generate()), "2030-01-07T06:00")
    assert [(k["zoneId"], k["source"]) for k in keys] == [("ALL", "forecast")]


def test_the_same_hours_sent_by_a_real_sensor_are_one_open_issue_on_its_first_reading():
    """The week's hours sent through POST /zones/readings ("sent"): one spell, the candy
    aisle's, open (measured, so the floor checks the candy), keyed by its first reading."""
    sent = [dict(r, sent=True) for r in zones.generate()]
    rows = zones.inside_rows([], sent)
    assert {r["zoneId"] for r in rows} == {"CANDY", "COOKIE", "CHOC"}      # the dock raises nothing
    assert {r["source"] for r in rows} == {"sensor"}
    spells = zones.damp_keys(rows, "2026-12-11T07:00")
    assert spells == [{"key": "CANDY-2026120910", "zoneId": "CANDY", "zoneName": "Candy aisle",
                       "start": "2026-12-09T10:00", "end": "2026-12-09T14:00", "hours": 5, "peak": 65,
                       "source": "sensor", "state": "open"}]
    w = zones.spell_issue(spells[0])
    assert w["description"].startswith("Damp air measured in the candy aisle Wed 9 Dec, 10:00-15:00: up to 65% (sensor).")
    assert len(w["description"]) <= 128 and len(w["issueData"]) <= 512
    # One hour of the spell still the sample's: that hour counts for nothing, so the spell
    # is cut in two runs of 2 hours each, under the 3-hour rule: no issue.
    mixed = [dict(r, sent=not (r["zoneId"] == "CANDY" and r["readingTime"].startswith("2026-12-09 12"))) for r in zones.generate()]
    assert zones.damp_keys(zones.inside_rows([], mixed), "2026-12-11T07:00") == []


def test_texts_say_where_the_damp_air_figures_come_from():
    """The Plan's damp details and the Weather page's basis line: the sample readings raise no
    issue; real readings are "measured"; the forecast's figure is an estimate."""
    from packline import board, weather
    assert weather.basis_line().endswith("Past hours: only readings a real sensor sends; the sample ones raise no issue.")
    assert weather.basis_line(feed="yours").endswith("Past hours: your sensors' readings.")
    sent = [dict(r, sent=True) for r in zones.generate()]
    k = zones.damp_keys(zones.inside_rows([], sent), "2026-12-11T07:00")
    assert board.measured_lines({"measured": k})[0].startswith("Measured: Candy aisle damp")
    assert weather.damp_sop(k[0], [], zone="Candy aisle", stored="candy")["rootCause"].startswith("The candy aisle sensor read")
    t = weather.issue_text({"start": "2026-12-15T00:00", "end": "2026-12-16T05:00", "peak": 94}, 60, 12)
    assert t == "Damp air Tue 15 Dec 00:00 to Wed 16 Dec 06:00: about 94% humidity inside at 12 °C, estimated from forecast."


def test_a_reading_beats_the_estimate_for_its_zone_and_hour():
    est = _est(10, {12, 13, 14, 15})
    # No readings: one spell for the whole warehouse (the same in every zone), from the forecast.
    only = zones.damp_keys(zones.inside_rows(est, []), "2030-01-07T06:00")
    assert [(s["key"], s["zoneId"], s["source"]) for s in only] == [("ALL-2030010712", "ALL", "forecast")]
    # Dry readings in every storage zone for those hours: the readings count, so no spell.
    dry = [{"zoneId": z, "readingTime": f"2030-01-07 {h}:00:00", "relativeHumidity": 45, "sent": True}
           for z in ("CANDY", "COOKIE", "CHOC") for h in range(12, 16)]
    assert zones.damp_keys(zones.inside_rows(est, dry), "2030-01-07T06:00") == []
    # Dry readings in the candy aisle alone: the other zones still have the estimate's spell.
    candy = [r for r in dry if r["zoneId"] == "CANDY"]
    assert [s["zoneId"] for s in zones.damp_keys(zones.inside_rows(est, candy), "2030-01-07T06:00")] == ["ALL"]
    # A dock reading counts for nothing: the dock holds no stock.
    dock = [{"zoneId": "DOCK", "readingTime": f"2030-01-07 0{h}:00:00", "relativeHumidity": 90, "sent": True} for h in range(1, 5)]
    assert zones.inside_rows([], dock) == []


def test_a_forecast_spell_keeps_its_issue_as_it_moves_and_passes():
    first = zones.damp_keys(zones.inside_rows(_est(10, {12, 13, 14, 15}), []), "2030-01-07T06:00")
    key = first[0]["key"]
    # An hour later the front comes an hour later: the open issue's record stays the key.
    later = zones.damp_keys(zones.inside_rows(_est(11, {13, 14, 15, 16}), []), "2030-01-07T07:00",
                            open_keys={key: (first[0]["start"], first[0]["end"])})
    assert [(s["key"], s["start"]) for s in later] == [(key, "2030-01-07T13:00")]
    # Without that issue the new first hour would be the key.
    assert zones.damp_keys(zones.inside_rows(_est(11, {13, 14, 15, 16}), []), "2030-01-07T07:00")[0]["key"] == "ALL-2030010713"
    # Once over, a forecast spell is passed (SCO closes its issue); a measured one stays open.
    assert zones.damp_keys(zones.inside_rows(_est(10, {12, 13, 14, 15}), []), "2030-01-07T17:00")[0]["state"] == "passed"


def test_another_location_has_its_own_records():
    assert zones.hour_uid("ALL", "2030-01-07T12:00", "LOC-TEST") == "LOC-TEST-ALL-2030010712"
    assert zones.hour_uid("CANDY", "2026-12-09 10:00:00") == "CANDY-2026120910"


def test_a_real_sensor_reading_becomes_a_zone_reading_row():
    """POST /packline/zones/readings (Packline.Zones.Save) checks each reading here: zone,
    time to the hour, humidity 0-100, temperature optional. Its uid is zone and hour, as the
    sample's are, so a real reading for an hour replaces the sample one."""
    rows, err = zones.readings_from({"zone": "candy", "time": "2026-12-09T11:20", "humidity": 61.6, "temperatureC": 14.84})
    assert err is None and rows == [{"uid": "CANDY-2026120911", "zoneId": "CANDY", "zoneName": "Candy aisle",
                                     "locationId": zones.LOCATION, "readingTime": "2026-12-09 11:00:00",
                                     "relativeHumidity": 62, "temperatureC": 14.8}]
    assert rows[0]["uid"] in {r["uid"] for r in zones.generate()}     # the sample's hour: replaced
    rows, err = zones.readings_from([{"zone": "DOCK", "time": "2026-12-11 07:00", "humidity": 70}] * 2)
    assert err is None and len(rows) == 2 and rows[0]["temperatureC"] is None
    for bad, why in (({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 101}, "humidity"),
                     ({"zone": "CANDY", "time": "11 Dec 07:00", "humidity": 60}, "time"),
                     ({"zone": "", "time": "2026-12-11 07:00", "humidity": 60}, "zone"),
                     ({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 60, "temperatureC": "warm"}, "temperatureC"),
                     ([], "send one reading")):
        rows, err = zones.readings_from(bad)
        assert rows is None and err.startswith((why, "reading")) or why in err, err
        assert zones.READING_EXAMPLE in err


def test_the_feed_says_sample_until_real_readings_come():
    """GET /zones says where the readings come from: the generated sample, the user's own
    (POST /zones/readings), or both, so the Weather page can label them."""
    rows = zones.generate()
    assert zones.summary(rows)["feed"] == {"state": "sample", "yours": 0, "rows": len(rows), "last": None}
    assert zones.summary(rows, yours=1, last="2026-12-15 10:00")["feed"]["state"] == "mixed"
    assert zones.feed_state(rows, len(rows)) == "yours"


def test_a_reading_sent_without_a_temperature_is_summed_up():
    """The README's Task 3 readings carry no temperature: SC_Data.ZoneReading then holds NULL,
    which Embedded Python reads as "". The Weather page's summary still answers, with no
    temperature for that zone's last reading."""
    rows = zones.generate()
    sent = [{"uid": f"CANDY-202612110{h}", "zoneId": "CANDY", "zoneName": "Candy aisle", "locationId": zones.LOCATION,
             "readingTime": f"2026-12-11 0{h}:00", "relativeHumidity": 72, "temperatureC": ""} for h in (8, 9)]
    z = next(z for z in zones.summary(rows + sent, yours=2)["zones"] if z["zoneId"] == "CANDY")
    assert z["last"]["tempC"] is None and z["last"]["rh"] == 72

"""The warehouse's zone sensors (docs/DATASET.md): a fresh install has none, and the alerts rest
on the forecast; readings a sensor sends (POST /zones/readings) are summed up per zone, count for
their hour instead of the estimate, and raise the zone's own issue."""
from packline import zones


def _sent(zone, day, hours, rh, temp=None):
    """Readings a sensor sent for one zone: one per hour."""
    return [{"uid": f"{zone}-{day.replace('-', '')}{h:02d}", "zoneId": zone, "zoneName": dict((z[0], z[1]) for z in zones.ZONES)[zone],
             "locationId": zones.LOCATION, "readingTime": f"{day} {h:02d}:00:00", "relativeHumidity": rh, "temperatureC": temp}
            for h in hours]


def test_no_sensor_connected_says_so():
    s = zones.summary([])
    assert s["text"] == "No readings yet. Damp-air alerts use the forecast estimate." == zones.NO_SENSORS
    assert s["zones"] == [] and s["feed"] == {"state": "none", "yours": 0, "rows": 0, "last": None, "meter": 0, "sensor": 0}


def test_sent_readings_are_summed_up_per_zone():
    rows = _sent("CANDY", "2026-12-09", range(10, 15), 65, 15.0) + _sent("CHOC", "2026-12-09", range(10, 15), 42, 12.0)
    s = zones.summary(rows, last="2026-12-15 10:00")
    by = {z["zoneId"]: z for z in s["zones"]}
    assert [z["zoneId"] for z in s["zones"]] == ["CANDY", "CHOC"]
    assert [(x["start"], x["end"]) for x in by["CANDY"]["spells"]] == [("2026-12-09T10:00", "2026-12-09T14:00")]
    assert by["CANDY"]["spells"][0]["text"] == "Wed 9 Dec, 10:00-15:00, peak 65%: check the candy cases put away that day."
    assert by["CHOC"]["spells"] == []
    assert s["text"] == "Damp inside: Candy aisle 1 spell. Check the stock stored there."
    assert s["feed"] == {"state": "yours", "yours": 10, "rows": 10, "last": "2026-12-15 10:00", "meter": 0, "sensor": 10}


def test_the_estimate_is_checked_against_readings_for_the_same_hours():
    """No reading, no check (a fresh install); with readings, the estimate for those hours and the
    readings side by side. The dock holds no stock and an hour with no estimate is left out."""
    est = [{"time": f"2026-12-11T{h:02d}:00", "inRH": 50 + h} for h in range(8, 12)]
    assert zones.summary([], estimate=est)["check"] is None
    rows = (_sent("CANDY", "2026-12-11", (8, 9, 10), 72) + _sent("DOCK", "2026-12-11", (8,), 99)
            + _sent("CANDY", "2026-12-12", (8,), 40))
    c = zones.summary(rows, estimate=est)["check"]
    assert (c["hours"], c["read"], c["estimate"], c["largestGap"]) == (3, 72, 59, 14)
    assert c["text"] == "Estimate check, 3 hours: your readings 72%, the estimate 59%, 13 points low."
    same = zones.estimate_check(_sent("CHOC", "2026-12-11", (9,), 59), est)
    assert same["text"].endswith("the estimate 59%, the same.")
    one = zones.estimate_check(_sent("CHOC", "2026-12-11", (9,), 60), est)
    assert one["text"].endswith("the estimate 59%, 1 point low.")


def test_threshold_setting_counts():
    rows = _sent("COOKIE", "2026-12-09", range(10, 14), 57)
    assert zones.summary(rows)["zones"][0]["spells"] == []
    assert len(zones.summary(rows, threshold=55)["zones"][0]["spells"]) == 1


def _est(start_hour, damp, n=8, day="2030-01-07"):
    """Forecast hours from start_hour: inRH 82 for the hours in damp, else 30."""
    return [{"time": f"{day}T{h:02d}:00", "inRH": 82 if h in damp else 30} for h in range(start_hour, start_hour + n)]


def test_sent_hours_are_one_open_issue_on_the_first_reading():
    """Five damp hours a sensor sent from the candy aisle: one spell, open (measured, so the
    floor checks the candy), keyed by its first reading. The dock raises nothing."""
    rows = zones.inside_rows([], _sent("CANDY", "2026-12-09", range(10, 15), 65) + _sent("DOCK", "2026-12-09", range(10, 15), 90))
    assert {r["zoneId"] for r in rows} == {"CANDY"} and {r["source"] for r in rows} == {"sensor"}
    spells = zones.damp_keys(rows, "2026-12-11T07:00")
    assert spells == [{"key": "CANDY-2026120910", "zoneId": "CANDY", "zoneName": "Candy aisle",
                       "start": "2026-12-09T10:00", "end": "2026-12-09T14:00", "hours": 5, "peak": 65,
                       "source": "sensor", "state": "open"}]
    w = zones.spell_issue(spells[0])
    assert w["description"].startswith("Damp air measured in the candy aisle Wed 9 Dec, 10:00-15:00: up to 65% (measured).")
    assert len(w["description"]) <= 128 and len(w["issueData"]) <= 512
    # A gap in the middle cuts the spell in two runs of 2 hours each, under the 3-hour rule.
    gap = [r for r in _sent("CANDY", "2026-12-09", range(10, 15), 65) if not r["readingTime"].startswith("2026-12-09 12")]
    assert zones.damp_keys(zones.inside_rows([], gap), "2026-12-11T07:00") == []


def test_texts_say_where_the_damp_air_figures_come_from():
    """The Plan's damp details and the Weather page's basis line: no sensor yet, or your
    sensors' readings ("measured"); the forecast's figure is an estimate."""
    from packline import board, weather
    assert weather.basis_line().endswith("Past hours: none, as no reading has come in.")
    assert weather.basis_line(feed="yours").endswith("Past hours: your readings.")
    k = zones.damp_keys(zones.inside_rows([], _sent("CANDY", "2026-12-09", range(10, 15), 65)), "2026-12-11T07:00")
    assert board.measured_lines({"measured": k})[0].startswith("Measured: Candy aisle damp")
    assert weather.damp_sop(k[0], [], zone="Candy aisle", stored="candy")["rootCause"].startswith("Readings in the candy aisle showed")
    t = weather.issue_text({"start": "2026-12-15T00:00", "end": "2026-12-16T05:00", "peak": 94}, 60, 12)
    assert t == "Damp air Tue 15 Dec 00:00 to Wed 16 Dec 06:00: about 94% humidity inside at 12 °C, estimated from forecast."


def test_a_reading_beats_the_estimate_for_its_zone_and_hour():
    est = _est(10, {12, 13, 14, 15})
    # No readings: one spell for the whole warehouse (the same in every zone), from the forecast.
    only = zones.damp_keys(zones.inside_rows(est, []), "2030-01-07T06:00")
    assert [(s["key"], s["zoneId"], s["source"]) for s in only] == [("ALL-2030010712", "ALL", "forecast")]
    # Dry readings in every storage zone for those hours: the readings count, so no spell.
    dry = [{"zoneId": z, "readingTime": f"2030-01-07 {h}:00:00", "relativeHumidity": 45}
           for z in ("CANDY", "COOKIE", "CHOC") for h in range(12, 16)]
    assert zones.damp_keys(zones.inside_rows(est, dry), "2030-01-07T06:00") == []
    # Dry readings in the candy aisle alone: the other zones still have the estimate's spell.
    candy = [r for r in dry if r["zoneId"] == "CANDY"]
    assert [s["zoneId"] for s in zones.damp_keys(zones.inside_rows(est, candy), "2030-01-07T06:00")] == ["ALL"]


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


def test_one_damp_morning_is_one_issue_and_the_forecast_keeps_its_own():
    """Panel 55B: after the README's own-dataset steps, Issues showed three open High damp-air
    issues for one damp morning, one of them the Tuesday forecast spell renamed "Candy aisle
    72% measured". Readings open or update the issue of their own spell only: the README's
    readings (REST, then the same hours as a file) are one candy aisle spell, one issue, High;
    the forecast's spell keeps its words and its watch severity. The Plan's damp card stands
    for the zone's issue first, then the forecast's."""
    import json
    from packline import issues
    est = _est(0, set(range(3, 8)), n=10, day="2026-12-15")       # Tue 15 Dec 03:00 to 08:00
    sent = _sent("CANDY", "2026-12-11", (5, 6, 7), 72)
    once = zones.damp_keys(zones.inside_rows(est, sent), "2026-12-11T07:00")
    again = zones.damp_keys(zones.inside_rows(est, sent + sent), "2026-12-11T07:00")   # the file, same hours
    assert once == again
    assert [(s["zoneId"], s["key"]) for s in once] == [("CANDY", "CANDY-2026121105"), ("ALL", "ALL-2026121503")]
    fr = zones.from_readings([dict(r, source="sensor") for r in sent])
    words = [zones.spell_issue(s, readings=fr) for s in once]
    assert [w["severity"] for w in words] == [1, 2]
    assert words[0]["description"].startswith("Damp air measured in the candy aisle Fri 11 Dec, 05:00-08:00")
    assert json.loads(words[0]["issueData"])["nextStep"].startswith("Now: ")
    # The forecast's issue reads the same with or without the readings.
    assert words[1] == zones.spell_issue(once[1]) and words[1]["description"].startswith("Damp air Tue 15 Dec, 03:00-08:00")
    hum = {"spells": [dict(once[1], issue="HUM-forecast")], "fromReadings": fr, "threshold": 65,
           "measured": [dict(once[0], issue="HUM-candy")]}
    assert issues.line_issues("damp", None, "2026-12-11", hum) == ["HUM-candy", "HUM-forecast"]
    assert issues.line_issues("damp", None, "2026-12-11", dict(hum, fromReadings=None)) == ["HUM-forecast"]


def test_another_location_has_its_own_records():
    assert zones.hour_uid("ALL", "2030-01-07T12:00", "LOC-TEST") == "LOC-TEST-ALL-2030010712"
    assert zones.hour_uid("CANDY", "2026-12-09 10:00:00") == "CANDY-2026120910"


def test_a_real_sensor_reading_becomes_a_zone_reading_row():
    """POST /packline/zones/readings (Packline.Zones.Save) checks each reading here: zone,
    time to the hour, humidity 0-100, temperature optional. Its uid is zone and hour, so a
    second reading for an hour replaces the first."""
    rows, err = zones.readings_from({"zone": "candy", "time": "2026-12-09T11:20", "humidity": 61.6, "temperatureC": 14.84})
    assert err is None and rows == [{"uid": "CANDY-2026120911", "zoneId": "CANDY", "zoneName": "Candy aisle",
                                     "locationId": zones.LOCATION, "readingTime": "2026-12-09 11:00:00",
                                     "relativeHumidity": 62, "temperatureC": 14.8, "source": "sensor"}]
    rows, err = zones.readings_from([{"zone": "DOCK", "time": "2026-12-11 07:00", "humidity": 70}] * 2)
    assert err is None and len(rows) == 2 and rows[0]["temperatureC"] is None
    for bad, why in (({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 101}, "humidity"),
                     ({"zone": "CANDY", "time": "11 Dec 07:00", "humidity": 60}, "time"),
                     ({"zone": "", "time": "2026-12-11 07:00", "humidity": 60}, "zone"),
                     ({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 60, "temperatureC": "warm"}, "temperatureC"),
                     ({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 60, "source": "guess"}, "source"),
                     ([], "send one reading")):
        rows, err = zones.readings_from(bad)
        assert rows is None and err.startswith((why, "reading")) or why in err, err
        assert zones.READING_EXAMPLE in err


def test_a_reading_sent_without_a_temperature_is_summed_up():
    """The README's readings carry no temperature: SC_Data.ZoneReading then holds NULL, which
    Embedded Python reads as "". The Weather page's summary still answers."""
    rows = _sent("CANDY", "2026-12-11", (8, 9), 72, "")
    z = zones.summary(rows)["zones"][0]
    assert z["last"]["tempC"] is None and z["last"]["rh"] == 72


def test_a_handheld_meter_reading_goes_the_sensors_way_and_says_so():
    """A reading Sam types in on the Weather page from a handheld humidity meter is a ZoneReading
    like a sensor's, marked source "meter": it counts for its zone and hour instead of the
    estimate, exactly as a sensor's does (inside_rows, damp_keys), and the summary says where
    the zone's last number comes from, in plain words."""
    rows, err = zones.readings_from({"zone": "CANDY", "time": "2026-12-11 07:00", "humidity": 72, "source": "Meter"})
    assert err is None and rows[0]["source"] == "meter" and rows[0]["uid"] == "CANDY-2026121107"
    typed = [dict(r, readingTime=r["readingTime"][:16]) for r in
             (zones.readings_from({"zone": "CANDY", "time": f"2026-12-11 {h:02d}:00", "humidity": 72, "source": "meter"})[0][0]
              for h in (7, 8, 9))]
    est = [{"time": f"2026-12-11T{h:02d}:00", "inRH": 40} for h in range(6, 11)]
    recs = zones.inside_rows(est, typed)
    assert sorted({r["source"] for r in recs}) == ["estimate", zones.SENSOR]
    spell = [k for k in zones.damp_keys(recs, "2026-12-11T10:00") if k["zoneId"] == "CANDY"]
    assert spell and spell[0]["hours"] == 3 and spell[0]["source"] == zones.SENSOR
    s = zones.summary(typed)
    assert s["zones"][0]["last"]["source"] == "meter" and s["zones"][0]["last"]["from"] == "your meter reading"
    assert (s["feed"]["meter"], s["feed"]["sensor"]) == (3, 0)
    # A row from before the source column reads as a sensor's.
    old = _sent("CANDY", "2026-12-11", (8,), 60, "")
    assert zones.summary(old)["zones"][0]["last"]["from"] == "sensor"


def test_the_reading_form_offers_the_zones_the_server_names():
    """The Weather page's form (reading-form.tsx) lists the zones zones.ZONES names, storage
    first and the dock last, and sends its readings marked "meter"."""
    import os
    import re
    src = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                            "src", "ui", "src", "components", "reading-form.tsx"), encoding="utf-8").read()
    listed = re.findall(r'\{ id: "(\w+)", name: "([^"]+)" \}', src)
    assert listed == [(z[0], z[1]) for z in zones.ZONES if z[0] != "DOCK"] + [("DOCK", "Receiving dock")]
    assert 'source: "meter"' in src and '"zones/readings"' in src


def test_a_csv_file_of_readings_is_checked_like_the_sensor_route():
    """The file source of SCO's Data Integration pipeline Readings (a CSV put in the readings
    folder) reads its rows here, by the header's names in any order, and checks each as POST
    /zones/readings does. One bad row loads nothing, and the reason names the row."""
    rows, err = zones.readings_from_csv("﻿Time, Zone ,humidity\n2026-12-11 08:00,CANDY,72\n\n2026-12-11 09:20,candy,71.6\n")
    assert err is None and [r["uid"] for r in rows] == ["CANDY-2026121108", "CANDY-2026121109"]
    assert rows[1]["relativeHumidity"] == 72 and rows[0]["source"] == "sensor" and rows[0]["temperatureC"] is None
    rows, err = zones.readings_from_csv(zones.CSV_EXAMPLE + "\nCHOC,2026-12-11 08:00,80,12.5,meter")
    assert err is None and rows[0]["temperatureC"] == 15.0
    for bad, why in (("zone,time\nCANDY,2026-12-11 08:00", "no humidity column"),
                     ("zone,time,humidity\nCANDY,11 Dec,60", "row 2: time must be"),
                     ("zone,time,humidity", "a header row and at least one reading"),
                     ("zone,time,humidity\nCANDY,2026-12-11 08:00,72\nCANDY,2026-12-11 09:00,wet", "row 3: humidity"),
                     ("zone,time,humidity\nCANDY,2026-12-11 08:00,72\nCANDY,2026-12-11 09:00,140", "row 3: humidity must be")):
        rows, err = zones.readings_from_csv(bad)
        assert rows is None and why in err, err

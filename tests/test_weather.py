import os
import threading

from packline import weather


def test_readings_parse(weather_payload):
    rows = weather.readings(weather_payload)
    assert len(rows) == 156
    assert rows[0] == {"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0, "dewC": -1.7, "inDewC": -1.7, "inRH": 39,
                       "rainPct": 0}
    assert all(0 <= r["rh"] <= 100 and 0 <= r["inRH"] <= 100 for r in rows)


def test_inside_humidity_from_the_dew_point():
    assert weather.WAREHOUSE_TEMP_C == 12        # the chocolate room set point, by default
    assert weather.inside_rh(12) == 100          # dew point at the set point
    assert weather.inside_rh(-1.7) == 39         # 0 C air at 89% outside is dry inside
    # The line is the candy limit of the GCCA storage manual, and the rule says so.
    assert weather.DEFAULT_THRESHOLD == 65 and "Global Cold Chain Alliance" in weather.rule()["source"]
    # The rule's dew point is the lowest 0.1 °C reading that counts: 5.6 °C gives 65%, 5.5 64%.
    assert weather.rule()["dewC"] == 5.6 and (weather.inside_rh(5.6), weather.inside_rh(5.5)) == (65, 64)
    # At another setting, the same rule (15 °C: 8.4 °C), which then says it is a setting.
    assert weather.rule(inside_c=15)["dewC"] == 8.4 and (weather.inside_rh(8.4, 15), weather.inside_rh(8.3, 15)) == (65, 64)
    assert weather.rule(70)["source"] == "70% is your setting."


def test_outdoor_air_mixes_in_hour_by_hour():
    """The inside air follows the outdoor air as one well-mixed room refreshed 1.5 times an
    hour does: a damp hour outdoors after dry ones is less damp inside, a long damp run reaches
    the outdoor value, and a gap of two hours mixes for two."""
    dry, wet = -5.0, 12.0
    rows = [{"time": f"2026-12-14T0{h}:00", "dewC": d} for h, d in enumerate([dry, dry, wet, wet, wet, wet, dry])]
    got = [r["inRH"] for r in weather.indoors(rows)]
    assert got[:2] == [30, 30] and got[2] < 100 and got[2] > 70 and got[5] == 100 and got[6] < got[5]
    keep = __import__("math").exp(-weather.AIR_CHANGES)
    assert round(keep, 3) == 0.223          # each hour 78% of the way to the outdoor air
    gap = weather.indoors([{"time": "2026-12-14T00:00", "dewC": dry}, {"time": "2026-12-14T02:00", "dewC": wet}])
    assert gap[1]["inRH"] > got[2]
    assert weather.indoors([{"time": "2026-12-14T00:00", "dewC": None}])[0]["inRH"] is None
    assert weather.inside_rh(None) is None


def test_the_rule_ignores_cold_damp_nights(weather_payload):
    """The recorded week has outdoor humidity at 85% or more on six days, but only the warm,
    wet front of Mon 14 Dec carries enough water to be damp inside: one spell, one issue."""
    rows = weather.readings(weather_payload)
    outdoor_days = {r["time"][:10] for r in rows if r["rh"] >= 85}
    assert len(outdoor_days) >= 6
    spells = weather.damp_spells(rows)
    assert len(spells) == 1 and spells[0]["start"].startswith("2026-12-14")
    assert spells[0]["dewC"] >= weather.rule()["dewC"]
    text = weather.issue_text(spells[0])
    assert len(text) <= 128 and "inside at 12 °C" in text


def test_spells_group_hours(weather_payload):
    spells = weather.damp_spells(weather.readings(weather_payload), threshold=60)
    assert spells
    for s in spells:
        assert s["hours"] >= 3 and s["peak"] >= 60 and s["start"] <= s["end"]


def test_no_spell_above_the_peak(weather_payload):
    rows = weather.readings(weather_payload)
    peak = max(r["inRH"] for r in rows)
    assert weather.damp_spells(rows, threshold=peak + 1) == []


def test_short_runs_are_ignored():
    rows = [{"time": f"2026-12-14T0{h}:00", "rh": 95, "dewC": 9.0, "inRH": v}
            for h, v in enumerate([70, 70, 50, 70, 72, 70])]
    assert weather.damp_spells(rows, 60, min_hours=3) == [
        {"start": "2026-12-14T03:00", "end": "2026-12-14T05:00", "hours": 3, "peak": 72,
         "dewC": 9.0, "outdoorPeak": 95}]


def test_since_drops_past_hours(weather_payload):
    later = weather.damp_spells(weather.readings(weather_payload), 60, since="2026-12-12T00:00")
    assert all(s["start"] >= "2026-12-12T00:00" for s in later)


def _locations(dataset):
    import csv, os
    return list(csv.DictReader(open(os.path.join(dataset, "locations.csv"), encoding="utf-8")))


def test_the_warehouse_and_its_coordinates_come_from_the_location_data(dataset):
    """No coordinates in the code: the forecast point is the dataset's own Location record
    (Packline.Humidity.Warehouses reads SC_Data.Location the same way)."""
    import inspect
    assert weather.warehouses(_locations(dataset)) == [
        {"id": "LOC-WARE-001", "name": "CrunchCo Distribution Center", "lat": 40.26407, "lon": -76.79541}]
    assert "40.26" not in inspect.getsource(weather) and "76.79" not in inspect.getsource(weather)
    # Separate latitude/longitude fields win; a moved or second warehouse follows its record.
    two = [{"uid": "W2", "Name": "North", "type": "Warehouse", "latitude": "41.5", "longitude": "-75.1",
            "coordinates": "1, 2"},
           {"uid": "W3", "type": "Warehouse", "status": "Inactive", "coordinates": "40, -76"},
           {"uid": "W4", "type": "Warehouse", "coordinates": "not here"},
           {"uid": "C1", "type": "Customer", "coordinates": "40, -76"}]
    assert weather.warehouses(two) == [{"id": "W2", "name": "North", "lat": 41.5, "lon": -75.1},
                                       {"id": "W4", "name": "W4", "lat": None, "lon": None}]


def test_fetch_through_the_offline_mock(weather_payload, dataset):
    import importlib.util, os
    spec = importlib.util.spec_from_file_location(
        "weather_mock", os.path.join(os.path.dirname(__file__), "..", "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    server = mock.serve(port=0, shift=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        home = weather.warehouses(_locations(dataset))[0]
        got = weather.fetch(home["lat"], home["lon"], base=f"http://127.0.0.1:{server.server_address[1]}")
        assert weather.readings(got) == weather.readings(weather_payload)
    finally:
        server.shutdown()


def test_mock_replays_the_contest_week(weather_payload):
    """The recorded forecast (Thu 10 Dec from 06:00) is replayed from Fri 11 Dec 06:00 whatever
    the clock says, whole days moved, so every hour stays on the contest's week (to Thu 17 Dec)
    and Packline's recorded "now" (Fri 11 Dec 07:00) is inside it."""
    import importlib.util, os
    spec = importlib.util.spec_from_file_location(
        "weather_mock", os.path.join(os.path.dirname(__file__), "..", "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    moved = mock.shifted(weather_payload)
    periods = moved["properties"]["periods"]
    assert periods[0]["startTime"] == "2026-12-11T06:00:00-05:00"
    assert periods[-1]["startTime"] == "2026-12-17T17:00:00-05:00"
    rows = weather.readings(moved)
    assert [r["rh"] for r in rows] == [r["rh"] for r in weather.readings(weather_payload)]
    assert rows[0]["time"] <= weather.CONTEST_NOW < rows[-1]["time"]


def test_outdoor_high_hours_are_counted_and_explained(weather_payload):
    """Outdoor 85%+ hours are counted and explained on the Weather page. By default they raise
    no issue (that air is dry once inside); with the setting on each spell is a watch issue."""
    rows = weather.readings(weather_payload)
    o = weather.outdoor_high(rows)
    assert o["hours"] > 0 and o["days"] >= 6 and 0 < o["dampInside"] < o["hours"]
    assert not o["issue"] and "No issue" in o["text"]
    on = weather.outdoor_high(rows, issue=True)
    assert on["issue"] and "low-severity watch issue" in on["text"]


def test_why_52_hours_at_85_raise_one_issue(weather_payload):
    """The judge's question, answered from the recorded week (the same 156 hours SQL reads
    from SC_Data.WeatherReading): 52 hours at 85% or more
    outdoors; 19 of them lie in the one damp spell (25 hours, at its own dates from Mon 14 Dec
    03:00), which is an issue; the other 33 are cold air at 36 to 64% once inside at the 12 °C
    set point, under the 65% line, so the rule raises nothing for them. The damp card says so."""
    rows = weather.readings(weather_payload)
    s = weather.summary(rows)
    o = s["outdoor"]
    assert (len(rows), o["hours"], o["dampInside"], o["dryInside"]) == (156, 52, 19, [36, 64])
    sp = s["spells"]
    assert len(sp) == 1 and sp[0]["hours"] == 25 and sp[0]["peak"] == 94
    line = weather.rule_line(s)
    assert line == ("Rule: 65% humidity or more inside for 3 hours in a row. 33 of 52 humid hours outdoors stay at "
                    "36 to 64% inside.")


def test_outdoor_watch_is_off_by_default_damp_alert_is_not(weather_payload):
    """The summary the pages read: no watch issues unless the setting is on, while the damp-air
    spells (the real alert) are found either way."""
    rows = weather.readings(weather_payload)
    s = weather.summary(rows)
    assert s["outdoor"]["issue"] is False
    assert s["spells"] and s["spells"] == weather.summary(rows, outdoor_issue=True)["spells"]


def test_outdoor_spells_are_runs_of_three_hours_or_more(weather_payload):
    rows = weather.readings(weather_payload)
    spells = weather.outdoor_spells(rows, since="2026-12-10T00:00")
    assert len(spells) == 6 and all(s["hours"] >= 3 and s["peak"] >= 85 for s in spells)
    assert sum(s["hours"] for s in spells) <= weather.outdoor_high(rows, "2026-12-10T00:00")["hours"]
    short = [{"time": f"2026-12-10T0{h}:00", "rh": rh, "inRH": 30} for h, rh in enumerate([90, 91, 70, 86, 87, 88])]
    assert [(s["start"], s["hours"]) for s in weather.outdoor_spells(short)] == [("2026-12-10T03:00", 3)]
    for s in spells:
        text = weather.outdoor_issue_text(s)
        assert len(text) <= 128 and text.startswith("Watch: outdoor humidity")
        assert weather.outdoor_issue_uid(s).startswith("HUMO-LOC-WARE-001-")


def test_one_watch_issue_per_outdoor_spell_as_the_forecast_moves(weather_payload):
    """The same overlap plan as the damp issues: an hour later, no new issue, the same ones
    updated; with the setting off (no spells), every open watch issue is closed."""
    rows = weather.readings(weather_payload)
    issues = {}

    def run(rs, now, on=True):
        spells = weather.outdoor_spells_ahead(rs, now) if on else []
        plan = weather.plan_issues(spells, list(issues.values()), now, "spell of high outdoor humidity")
        for sp in plan["create"]:
            uid = weather.outdoor_issue_uid(sp)
            issues[uid] = {"uid": uid, "start": sp["start"], "end": sp["end"], "peak": sp["peak"], "status": "open", "note": ""}
        for u in plan["update"]:
            issues[u["uid"]].update(start=u["spell"]["start"], end=u["spell"]["end"], peak=u["spell"]["peak"])
        for c in plan["close"]:
            issues[c["uid"]].update(status="closed", note=c["note"])
        return plan

    first = run(rows, "2026-12-10T06:00")
    assert len(first["create"]) == 6
    again = run(_moved(rows, 1), "2026-12-10T07:00")
    assert again["create"] == [] and len(again["update"]) == 6
    assert len([i for i in issues.values() if i["status"] == "open"]) == 6
    off = run(rows, "2026-12-10T07:00", on=False)
    assert len(off["close"]) == 6 and all(i["status"] == "closed" for i in issues.values())
    assert "outdoor humidity" in off["close"][0]["note"]


# ---------------------------------------------------------------- one SCO issue per spell
class FakeSco:
    """The damp-spell issues as SCO holds them, changed only the way Packline.Humidity
    changes them (create, update, close), from weather.plan_issues."""

    def __init__(self):
        self.issues = {}

    def run(self, rows, now):
        spells = weather.spells_ahead(rows, 60, now)
        plan = weather.plan_issues(spells, list(self.issues.values()), now)
        for s in plan["create"]:
            uid = weather.issue_uid(s)
            self.issues[uid] = {"uid": uid, "start": s["start"], "end": s["end"], "peak": s["peak"],
                                "status": "open", "note": ""}
        for u in plan["update"]:
            s = u["spell"]
            self.issues[u["uid"]].update(start=s["start"], end=s["end"], peak=s["peak"])
            if u["reopen"]:
                self.issues[u["uid"]].update(status="open", note="")
        for c in plan["close"]:
            self.issues[c["uid"]].update(status="closed", note=c["note"])
        return spells, plan

    def open(self):
        return sorted(i["uid"] for i in self.issues.values() if i["status"] == "open")


def _moved(rows, hours):
    from datetime import datetime, timedelta
    return [dict(r, time=(datetime.fromisoformat(r["time"]) + timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M"))
            for r in rows]


def test_a_forecast_an_hour_later_keeps_one_issue(weather_payload):
    """The recorded forecast, then the same forecast an hour later (as the offline mock and
    a live forecast move): one spell, one open issue, updated to the new hours."""
    rows = weather.readings(weather_payload)
    sco = FakeSco()
    spells, plan = sco.run(rows, "2026-12-10T06:00")
    assert len(spells) == 1 and len(plan["create"]) == 1
    first = sco.open()
    spells, plan = sco.run(_moved(rows, 1), "2026-12-10T07:00")
    assert plan["create"] == [] and [u["uid"] for u in plan["update"]] == first
    assert sco.open() == first
    assert sco.issues[first[0]]["start"] == spells[0]["start"]
    # and an hour earlier again, and the same check twice: still the one issue
    sco.run(rows, "2026-12-10T07:00")
    sco.run(rows, "2026-12-10T07:00")
    assert sco.open() == first


def test_a_spell_that_leaves_the_forecast_closes_its_issue(weather_payload):
    rows = weather.readings(weather_payload)
    sco = FakeSco()
    sco.run(rows, "2026-12-10T06:00")
    uid = sco.open()[0]
    dry = [dict(r, inRH=30) for r in rows]
    _, plan = sco.run(dry, "2026-12-10T07:00")
    assert sco.open() == [] and plan["close"][0]["note"].startswith(weather.AUTO_NOTE)
    assert "no longer in the forecast" in sco.issues[uid]["note"]
    # the front comes back: the same issue opens again rather than a second one
    sco.run(rows, "2026-12-10T08:00")
    assert sco.open() == [uid]


def test_a_passed_spell_closes_and_sams_done_holds(weather_payload):
    rows = weather.readings(weather_payload)
    sco = FakeSco()
    spells, _ = sco.run(rows, "2026-12-10T06:00")
    uid = sco.open()[0]
    sco.issues[uid].update(status="closed", note="Done in Packline by Sam")
    _, plan = sco.run(rows, "2026-12-10T07:00")
    assert plan == {"create": [], "update": [], "close": [], "issueOf": {spells[0]["start"]: uid}}
    sco.issues[uid].update(status="open", note="")
    after = weather.plain.hour_after(spells[0]["end"])
    sco.run(rows, after)
    assert sco.issues[uid]["status"] == "closed" and "passed" in sco.issues[uid]["note"]


def test_duplicates_from_before_are_closed():
    """Two open issues on one spell (raised by the start hour, before this rule) become one."""
    spell = {"start": "2026-12-16T23:00", "end": "2026-12-17T04:00", "peak": 71}
    issues = [{"uid": "HUM-LOC-WARE-001-2026-12-16T2200", "status": "open", "note": ""},
              {"uid": "HUM-LOC-WARE-001-2026-12-16T2300", "status": "open", "note": ""}]
    for i in issues:
        i["start"], i["end"] = weather.issue_window(i["uid"])
    assert issues[0]["start"] == "2026-12-16T22:00" and issues[0]["end"] == "2026-12-16T22:00"
    plan = weather.plan_issues([spell], issues, "2026-12-16T10:00")
    # the 22:00 issue's window (one hour, from its uid) does not reach 23:00: it is closed,
    # and the 23:00 one is kept and updated
    assert [u["uid"] for u in plan["update"]] == [issues[1]["uid"]]
    assert [c["uid"] for c in plan["close"]] == [issues[0]["uid"]] and plan["create"] == []
    assert weather.issue_of(spell, issues) == issues[1]["uid"]


def test_mock_later_answers_as_an_hour_from_now(weather_payload, dataset):
    import importlib.util, os
    spec = importlib.util.spec_from_file_location(
        "weather_mock", os.path.join(os.path.dirname(__file__), "..", "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    server = mock.serve(port=0)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        root = f"http://127.0.0.1:{server.server_address[1]}"
        home = weather.warehouses(_locations(dataset))[0]
        now = weather.readings(weather.fetch(home["lat"], home["lon"], base=root))
        later = weather.readings(weather.fetch(home["lat"], home["lon"], base=root + "/later/1"))
        assert later == _moved(now, 1)
    finally:
        server.shutdown()


def test_damp_air_sop_explains_and_offers_three_options():
    """The SOP SCO runs for a damp-air issue (Packline.DampAirSOP): why, with the dew point
    and the peak inside; three options, sealing the dock first; warming to 18 C lowers the
    humidity inside."""
    rows = [{"time": "2030-01-07T12:00", "dewC": 12.0, "inRH": 82},
            {"time": "2030-01-07T13:00", "dewC": 11.0, "inRH": 78}]
    sop = weather.damp_sop({"start": "2030-01-07T12:00", "end": "2030-01-07T13:00", "peak": 82}, rows)
    assert "12 °C" in sop["rootCause"] and "82%" in sop["rootCause"] and "2 hours" in sop["rootCause"]
    assert [o["n"] for o in sop["options"]] == ["1", "2", "3"]
    # One option recommended: warming the room when that brings the worst case under the line
    # (weather.warm_step: 82% at 12 °C is the same water as 56% at 18 °C), else sealing the dock.
    spell = {"start": "2030-01-07T12:00", "end": "2030-01-07T13:00", "peak": 82}
    warm = weather.warm_rh(spell)
    assert warm == 56 and weather.warm_step(spell)
    assert [o["recommended"] for o in sop["options"]] == [0, 1, 0]
    assert f"{warm}%" in sop["options"][1]["description"]


def test_a_new_warehouse_temperature_updates_the_issue_text(weather_payload):
    """Same window and peak, new text (15.5 °C, one decimal as on every page): the open
    issue is updated, so SCO says what the pages say once the settings are saved."""
    rows = weather.readings(weather_payload)
    now = "2026-12-10T06:00"
    s = weather.spells_ahead(rows, 60, now)[0]
    issue = {"uid": "HUM-1", "start": s["start"], "end": s["end"], "peak": s["peak"], "status": "open",
             "note": "", "text": weather.issue_text(s, 60, 15)}
    same = weather.plan_issues([s], [issue], now, text=lambda x: weather.issue_text(x, 60, 15))
    assert same["update"] == []
    plan = weather.plan_issues([s], [issue], now, text=lambda x: weather.issue_text(x, 60, 15.5))
    assert [u["uid"] for u in plan["update"]] == ["HUM-1"]
    assert "at 15.5 °C" in weather.issue_text(s, 60, 15.5) and "at 15 °C" in weather.issue_text(s, 60, 15)


def test_live_forecast_is_moved_onto_the_contest_week(weather_payload):
    """One today on every page: a live forecast fetched on a real Mon 14 Dec is moved by whole
    days so that 14 Dec shows as Fri 11 Dec, same hours, same values; "now" is Fri 11 Dec at
    the real hour; an issue's window moves with it when the shift changes at midnight."""
    from datetime import date, datetime
    rows = weather.readings(weather_payload)
    assert weather.contest_shift(date(2026, 12, 14)) == -3
    assert weather.contest_shift(date(2026, 12, 11)) == 0
    moved = weather.to_contest(rows, -3)
    assert [r["rh"] for r in moved] == [r["rh"] for r in rows]
    assert moved[0]["time"][11:] == rows[0]["time"][11:]
    assert weather.contest_now(datetime(2026, 12, 14, 8, 30)) == "2026-12-11T08:00"
    assert weather.move_window({"start": "2026-12-13T06:00", "end": "2026-12-14T01:00", "peak": 78}, -1) == {
        "start": "2026-12-12T06:00", "end": "2026-12-13T01:00", "peak": 78}


def test_check_reply_says_what_zeros_mean():
    """POST /humidity/check right after setup raises nothing new: setup already raised each
    spell's issue. The answer counts the damp-air issues open in SCO and says so in a sentence
    (the README's Task 3 expected result)."""
    after_setup = weather.check_reply({"raised": 0, "updated": 0, "closed": 0, "open": 1, "outdoor": {"raised": 0}})
    assert after_setup == {"issuesRaised": 0, "issuesUpdated": 0, "issuesClosed": 0, "watchRaised": 0, "dampIssuesOpen": 1,
                           "summary": "Forecast fetched: nothing new. The 1 damp-air issue open in SCO already covers every "
                                      "damp spell (one issue each, raised by setup or an earlier check)."}
    moved = weather.check_reply({"raised": 1, "updated": 0, "closed": 1, "open": 1})
    assert moved["summary"] == "Forecast fetched: 1 new damp-air issue raised; 1 issue closed. 1 damp-air issue open in SCO."
    # An issue reworded (a reading changed its words) is "updated": its spell may not have moved.
    assert weather.check_reply({"updated": 1, "open": 1})["summary"] == "Forecast fetched: 1 issue updated. 1 damp-air issue open in SCO."
    assert weather.check_reply({})["summary"] == "Forecast fetched: no damp spell, so no damp-air issue is open."


def test_no_damp_spell_is_said_not_left_out(weather_payload):
    """With no damp spell ahead (a live forecast of dry weather), the Plan says so where the
    damp-air card would be, with the hours it looked at and their peak inside; with no
    forecast at all it says that. With a spell there is no note."""
    rows = weather.readings(weather_payload)
    assert weather.no_damp_note(weather.summary(rows)) is None
    dry = weather.summary([dict(r, inRH=min(r["inRH"], 55)) for r in rows])
    note = weather.no_damp_note(dry)
    assert note == "No damp air forecast for the next 7 days: inside, the air stays at about 55% or less, under the 65% line."
    assert weather.no_damp_note(weather.summary([])).startswith("No weather forecast yet")
    assert weather.no_damp_note({"error": "no table"}).startswith("No weather forecast yet")


# Saturation vapour pressure of pure water, kPa, from the CRC Handbook of Chemistry and
# Physics, 84th edition (2004), "Vapor pressure of water", as tabled by LibreTexts Chemistry:
# https://chem.libretexts.org/Ancillary_Materials/Reference/Reference_Tables/Solvents/S3%3A_Vapor_Pressure_of_Water
# (read 15 Dec 2026). A measured table, not the Magnus formula the code uses.
CRC_KPA = {10: 1.2281, 15: 1.7056, 20: 2.3388, 30: 4.2455}


def test_inside_humidity_formula_agrees_with_the_published_steam_table():
    """The "about 94%" on the damp card is the humidity of air whose dew point is 11.1 °C once
    it is at the 12 °C set point: water vapour pressure at the dew point over that at the air's
    temperature (inside_rh, Magnus formula). Checked against the CRC Handbook table above:
    each vapour pressure is within 0.3% of the table, and the humidity the table gives for each
    pair of its temperatures (10 °C dew point at 15 °C: 72.0%; 15 °C at 30 °C: 40.2%) is
    within 0.1 point of the formula's, and the same once rounded. 11.1 °C and 12 °C lie between
    the table's 10 and 15 °C, where the formula agrees to 0.05 point, so 94% is the right
    figure for that air. What no table can check is the estimate's assumption, that the air
    inside carries the outdoor air's moisture: a meter reading replaces it (Weather page)."""
    for t, kpa in CRC_KPA.items():
        assert abs(weather._vapour(t) / 10 / kpa - 1) < 0.003, t
    for dew, t in [(10, 15), (10, 20), (15, 20), (15, 30), (10, 30)]:
        table = 100 * CRC_KPA[dew] / CRC_KPA[t]
        assert abs(100 * weather._vapour(dew) / weather._vapour(t) - table) < 0.1, (dew, t)
        assert weather.inside_rh(dew, t) == round(table), (dew, t)
    assert weather.inside_rh(11.1, 12) == 94

def test_warming_the_room_is_the_action_that_moves_the_worst_case(weather_payload):
    """Coordinator, 17 Dec: shut doors leave the worst case at 94% (the model has no moisture
    sink), but the same water in warmer air is less humid. The recorded spell's inside dew point
    (11.1 °C) is about 94% at the chocolate room's 12 °C, 78% at 15 °C and 64% at 18 °C, the top
    of Callebaut's 12 to 18 °C range: under the 65% line. The damp card's action, the SCO issue's
    text and step, and the SOP's recommendation give that figure, from weather.warm_rh; the
    Watch/High rule does not change (the issue's severity is still the estimate's)."""
    import importlib.util
    import json
    import os
    from packline import zones
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    spec = importlib.util.spec_from_file_location("weather_mock", os.path.join(root, "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    rows = weather.readings(mock.shifted(weather_payload))
    sp = weather.damp_spells(rows, since="2026-12-11T00:00")[0]
    assert (sp["peak"], sp["inDewC"]) == (94, 11.1)
    assert [weather.inside_rh(sp["inDewC"], c) for c in (12, 15, 18)] == [94, 78, 64]
    assert weather.WARM_C == 18 and weather.warm_rh(sp) == 64
    step = "Warm the chocolate room to 18 °C: worst case 64%, under the damp line."
    assert weather.warm_step(sp) == step
    assert weather.issue_text(sp).endswith(": worst case 94% humidity inside at 12 °C, 64% at 18 °C.")
    issue = zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"))
    assert step in json.loads(issue["issueData"])["nextStep"] and issue["severity"] == 2
    assert weather.sop_recommendation(sp).startswith("Option 2 before Tue 15 Dec, 03:00: warm the chocolate room to 18 °C")
    sop = weather.damp_sop(sp, [r for r in rows if sp["start"] <= r["time"] <= sp["end"]])
    assert [o["recommended"] for o in sop["options"]] == [0, 1, 0] and "64%" in sop["options"][1]["description"]
    # An SCO issue's spell is kept with its peak only (zones.damp_keys): the same figure.
    key = {k: sp[k] for k in ("start", "end", "hours", "peak")}
    assert weather.warm_rh(key) == 64 and weather.warm_step(key) == step and "64% at 18 °C" in weather.issue_text(key)
    # Still damp at 18 °C: no warming step, the dock advice stays.
    assert weather.warm_step(dict(sp, inDewC=14.0)) is None


def test_the_inside_air_model_against_a_real_building():
    """The inside-air model (weather.indoors) on 3,290 measured hours of a real house (UCI
    Appliances Energy Prediction, Candanedo 2017, CC BY 4.0; outdoor dew point from Chievres
    airport), read at each room's own temperature. In the unused ironing room it runs 0.6 points
    low on average (4.9 typical); rooms with people run higher than the model (living room 6.0,
    bathroom 14.9 points), as the README says: a damp reading replaces the estimate."""
    import csv
    rows = list(csv.DictReader(open(os.path.join(os.path.dirname(__file__), "fixtures", "uci-appliances-energy-hourly.csv"))))
    assert weather.check_model(rows, "ironing") == {"hours": 3290, "bias": -0.6, "typical": 4.9}
    assert weather.check_model(rows, "living")["bias"] == -6.0
    assert weather.check_model(rows, "bath")["bias"] == -14.9
    readme = open(os.path.join(os.path.dirname(__file__), "..", "docs", "DETAILS.md")).read()
    assert "against 3,290 measured hours of a real building" in readme and "0.6 points low in the empty room, typically within 5" in readme and "Rooms with people read up to 15 higher" in readme

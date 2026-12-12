import threading

from packline import weather


def test_readings_parse(weather_payload):
    rows = weather.readings(weather_payload)
    assert len(rows) == 156
    assert rows[0] == {"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0, "dewC": -1.7, "inRH": 32,
                       "rainPct": 0}
    assert all(0 <= r["rh"] <= 100 and 0 <= r["inRH"] <= 100 for r in rows)


def test_inside_humidity_from_the_dew_point():
    assert weather.inside_rh(15) == 100          # dew point at the warehouse temperature
    assert weather.inside_rh(-1.7) == 32         # 0 C air at 89% outside is dry inside
    assert 59 <= weather.inside_rh(weather.rule()["dewC"]) <= 60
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
    assert len(text) <= 128 and "inside at 15 °C" in text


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


def test_fetch_through_the_offline_mock(weather_payload):
    import importlib.util, os
    spec = importlib.util.spec_from_file_location(
        "weather_mock", os.path.join(os.path.dirname(__file__), "..", "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    server = mock.serve(port=0, shift=False)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        got = weather.fetch(base=f"http://127.0.0.1:{server.server_address[1]}")
        assert weather.readings(got) == weather.readings(weather_payload)
    finally:
        server.shutdown()


def test_mock_moves_the_forecast_to_now(weather_payload):
    import importlib.util, os
    from datetime import datetime, timezone
    spec = importlib.util.spec_from_file_location(
        "weather_mock", os.path.join(os.path.dirname(__file__), "..", "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    now = datetime(2026, 12, 21, 13, 37, tzinfo=timezone.utc)   # 08:37 in Harrisburg
    moved = mock.shifted(weather_payload, now)
    assert moved["properties"]["periods"][0]["startTime"] == "2026-12-21T08:00:00-05:00"
    assert [r["rh"] for r in weather.readings(moved)] == [r["rh"] for r in weather.readings(weather_payload)]


def test_outdoor_high_hours_are_shown_not_filed(weather_payload):
    """Outdoor 85%+ hours are counted and explained on the Weather page; only the ones damp
    inside become an issue."""
    rows = weather.readings(weather_payload)
    o = weather.outdoor_high(rows)
    assert o["hours"] > 0 and o["days"] >= 6 and 0 < o["dampInside"] < o["hours"]
    assert "raise no issue" in o["text"]

import threading

from packline import weather


def test_readings_parse(weather_payload):
    rows = weather.readings(weather_payload)
    assert len(rows) == 156
    assert rows[0] == {"time": "2026-12-10T06:00", "rh": 89, "tempC": 0.0, "rainPct": 0}
    assert all(0 <= r["rh"] <= 100 for r in rows)


def test_spells_group_hours(weather_payload):
    spells = weather.damp_spells(weather.readings(weather_payload), threshold=85)
    assert spells
    for s in spells:
        assert s["hours"] >= 3 and s["peak"] >= 85 and s["start"] <= s["end"]


def test_no_spell_above_the_peak(weather_payload):
    rows = weather.readings(weather_payload)
    peak = max(r["rh"] for r in rows)
    assert weather.damp_spells(rows, threshold=peak + 1) == []


def test_short_runs_are_ignored():
    rows = [{"time": f"2026-12-14T0{h}:00", "rh": rh} for h, rh in enumerate([90, 90, 50, 90, 90, 90])]
    assert weather.damp_spells(rows, 85, min_hours=3) == [
        {"start": "2026-12-14T03:00", "end": "2026-12-14T05:00", "hours": 3, "peak": 90}]


def test_since_drops_past_hours(weather_payload):
    later = weather.damp_spells(weather.readings(weather_payload), 85, since="2026-12-12T00:00")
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

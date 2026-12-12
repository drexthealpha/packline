from packline import alerts, weather

ROWS = [{"time": f"2026-12-14T{h:02d}:00", "inRH": v}
        for h, v in enumerate([40, 70, 70, 70, 50, 50, 50, None])]


def state(i):
    return alerts.state_at(ROWS, ROWS[i]["time"], 60)["state"]


def test_state_walk():
    assert [state(i) for i in range(8)] == [
        "Normal", "Pending", "Pending", "Alerting", "Recovering", "Recovering", "Normal", "NoData"]


def test_missing_hour_never_alerts():
    assert alerts.state_at(ROWS, "2026-12-15T00:00", 60)["state"] == "NoData"


def test_timeline_on_real_forecast(weather_payload):
    rows = weather.readings(weather_payload)
    runs = alerts.timeline(rows, 60)
    assert runs[0]["from"] == rows[0]["time"] and runs[-1]["to"] == rows[-1]["time"]
    alerting = [r for r in runs if r["state"] == "Alerting"]
    spells = weather.damp_spells(rows, 60)
    assert len(alerting) == len(spells)   # one alert per damp spell, as the issues are raised

"""Packline's own dataset (docs/DATASET.md): the generated sample zone readings in
sample-data/zone-readings.csv. The file is what the documented method makes, and the
samples are shown apart and count for nothing: no hour, no issue, no calibration."""
import os

from packline import fit, samples, weather, zones

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILE = os.path.join(ROOT, "sample-data", "zone-readings.csv")


def _forecast():
    return samples.recorded(os.path.join(ROOT, "tests", "fixtures", samples.RECORDED))


def test_the_file_in_the_repo_is_what_the_method_makes():
    with open(FILE, encoding="utf-8") as f:
        assert f.read() == samples.to_csv(samples.make(_forecast()))


def test_three_zones_for_every_forecast_hour():
    rows = samples.read_csv(FILE)
    assert len(rows) == 468 == 3 * 156
    assert {r["zone"] for r in rows} == {"CANDY", "COOKIE", "CHOC"}
    assert (rows[0]["time"], rows[-1]["time"]) == ("2026-12-11 06:00", "2026-12-17 17:00")
    assert {r["temperatureC"] for r in rows if r["zone"] == "CHOC"} == {12.0}
    # The dehumidifier's 55%, give or take the sensor's 2 points.
    assert max(r["humidity"] for r in rows) <= samples.HELD_MAX + samples.SENSOR_ERROR


def test_another_set_point_makes_the_samples_again_at_it():
    rows = samples.for_set_point(15, FILE)
    assert {r["temperatureC"] for r in rows if r["zone"] == "CHOC"} == {15.0}
    assert samples.for_set_point(12, FILE) == samples.read_csv(FILE)


def test_samples_are_shown_apart_and_count_for_nothing():
    rows = samples.zone_rows(samples.read_csv(FILE), zones.LOCATION)
    assert rows[0]["uid"] == "SAMPLE-CANDY-2026121106" and rows[0]["source"] == "sample"
    est = weather.readings(samples._shifted(_forecast()))
    s = zones.summary(rows, estimate=est)
    assert s["zones"] == [] and s["check"] is None and s["feed"]["state"] == "none"
    assert s["text"] == zones.NO_SENSORS
    assert s["sample"]["rows"] == 468
    assert s["sample"]["label"] == "Generated sample readings, not a real site's sensors. They raise no issue."
    c = s["sample"]["check"]
    assert c["hours"] == 156 and c["estimatePeak"] == 94 and c["readPeak"] <= 57
    # Not in what SCO's damp-air KPI reads, so no "measured" spell and no zone issue.
    recs = zones.inside_rows(est, rows)
    assert all(r["zoneId"] == zones.ESTIMATE for r in recs)
    assert all(k["zoneId"] == zones.ESTIMATE for k in zones.damp_keys(recs, weather.CONTEST_NOW))
    # Nor a calibration (Packline.Humidity.Fits leaves them out in SQL; here: real rows only).
    assert not fit.any_fitted(fit.zone_fits([r for r in rows if not zones.is_sample(r)]))

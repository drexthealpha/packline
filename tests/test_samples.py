"""Packline's own dataset (docs/DATASET.md), in sample-data/: the zones, each lot's number and
place, and the generated sample zone readings. The files are what the documented method makes;
the zones and places feed the damp card; the samples follow the estimate's assumptions and
count for nothing (no hour, no issue, no calibration)."""
import csv
import os

from packline import board, fit, samples, weather, zones

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "sample-data")
FILE = os.path.join(OUT, "zone-readings.csv")


def _forecast():
    return samples.recorded(os.path.join(ROOT, "tests", "fixtures", samples.RECORDED))


def test_the_readings_file_is_what_the_method_makes():
    with open(FILE, encoding="utf-8") as f:
        assert f.read() == samples.to_csv(samples.make(_forecast()))


def test_the_lots_file_is_what_the_method_makes(dataset):
    read = lambda n: list(csv.DictReader(open(os.path.join(dataset, n), encoding="utf-8-sig", newline="")))
    lots = samples.make_lots(read("productInventory.csv"), read("products.csv"))
    have = list(csv.DictReader(open(os.path.join(OUT, "lot-locations.csv"), encoding="utf-8", newline="")))
    assert have == lots and len(lots) == 120 == len({r["lotUid"] for r in lots})
    assert len({r["lotNumber"] for r in lots}) == 120 and len({r["locationNumber"] for r in lots}) == 120
    by = {r["productId"]: r["locationNumber"].split("-")[0] for r in lots}
    assert (by["PART001"], by["PART004"], by["PART007"], by["PART015"], by["PART011"]) == ("CANDY", "COOKIE", "CHOC", "CHOC", "DRY")


def test_three_zones_for_every_forecast_hour_with_no_dehumidifier():
    rows = samples.read_csv(FILE)
    assert len(rows) == 468 == 3 * 156
    assert {r["zone"] for r in rows} == {"CANDY", "COOKIE", "CHOC"}
    assert (rows[0]["time"], rows[-1]["time"]) == ("2026-12-11 06:00", "2026-12-17 17:00")
    assert {r["temperatureC"] for r in rows if r["zone"] == "CHOC"} == {12.0}
    # The estimate's own assumption (no dehumidifier): the chocolate room's sample peaks near the estimate's 94%.
    assert 92 <= max(r["humidity"] for r in rows if r["zone"] == "CHOC") <= 96


def test_the_samples_follow_the_settings():
    rows = samples.for_setting(15, False, FILE)
    assert {r["temperatureC"] for r in rows if r["zone"] == "CHOC"} == {15.0}
    assert samples.for_setting(12, False, FILE) == samples.read_csv(FILE)
    held = samples.for_setting(12, True, FILE)
    assert max(r["humidity"] for r in held) <= samples.HELD_MAX + samples.SENSOR_ERROR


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
    assert c["hours"] == 156 and c["estimatePeak"] == 94 and c["text"].endswith("only a meter reading tests the estimate.")
    # Not in what SCO's damp-air KPI reads, so no "measured" spell and no zone issue.
    recs = zones.inside_rows(est, rows)
    assert all(r["zoneId"] == zones.ESTIMATE for r in recs)
    assert all(k["zoneId"] == zones.ESTIMATE for k in zones.damp_keys(recs, weather.CONTEST_NOW))
    # Nor a calibration (Packline.Humidity.Fits leaves them out in SQL; here: real rows only).
    assert not fit.any_fitted(fit.zone_fits([r for r in rows if not zones.is_sample(r)]))


def test_the_damp_card_names_the_zone_and_lots_the_damp_air_reaches(data):
    """The spell's 94% at the chocolate room's 12 C is the same water in the air as about 64% in
    the 18 C aisles: only the chocolate room is damp, and the card says which lots are there."""
    exp = samples.exposure(94, 12, data["productInventory"], data["products"], 65, "2026-12-11")
    by = {z["zone"]: z for z in exp}
    assert by["CHOC"]["damp"] and by["CHOC"]["rh"] == 94 and not by["CANDY"]["damp"] and by["CANDY"]["rh"] == 64
    assert exp[0]["zone"] == "CHOC" and by["CHOC"]["lots"] == 21
    line = samples.exposure_line(exp)
    assert line.startswith("At risk: 21 lots, 30,337 units in the chocolate room (12 °C, about 94%)")
    assert line.endswith("Warmer aisles stay at 64% or less.")
    # The SOP's impact says the same.
    sop = weather.damp_sop({"start": "2026-12-15T03:00", "end": "2026-12-16T03:00", "peak": 94}, [], 12, 65, exposed=line)
    assert sop["impact"].startswith(line)

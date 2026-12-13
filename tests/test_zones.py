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
    assert candy[0]["text"].startswith("Wed 9 Dec, 10:00-15:00, peak ")
    assert by["COOKIE"]["spells"] == [] and by["CHOC"]["spells"] == []
    assert len(by["DOCK"]["spells"]) == 5 and not by["DOCK"]["storage"]   # weekday receiving hours
    dock = next(z for z in s["zones"] if z["zoneId"] == "DOCK")
    assert s["text"] == ("Damp inside last week: Candy aisle 1 spell. Check the stock stored there. Receiving dock: "
                         f"{len(dock['spells'])} damp spells, {dock['hoursDamp']} damp hours, normal while the doors "
                         "are open for receiving.")


def test_threshold_setting_counts():
    s = zones.summary(zones.generate(), threshold=55)
    assert {z["zoneId"] for z in s["zones"] if z["spells"]} >= {"DOCK", "CANDY", "COOKIE"}
    assert zones.summary([])["text"] == "No zone readings loaded."

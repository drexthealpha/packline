#!/usr/bin/env python3
"""Writes Packline's own dataset in sample-data/ (method: src/python/packline/samples.py,
docs/DATASET.md); zones.csv is written by hand. The same files every run; tests/test_samples.py
checks the files in the repo match.
  python3 scripts/make-dataset.py     (lot-locations.csv needs the contest CSVs: ./setup.sh --data-only)"""
import csv
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src", "python"))
from packline import samples  # noqa: E402

OUT = os.path.join(ROOT, "sample-data")
table = samples.zone_table(os.path.join(OUT, "zones.csv"))
rows = samples.make(samples.recorded(os.path.join(ROOT, "tests", "fixtures", samples.RECORDED)), 12.0, False, table)
with open(os.path.join(OUT, "zone-readings.csv"), "w", encoding="utf-8", newline="") as f:
    f.write(samples.to_csv(rows))
print(f"{len(rows)} rows written to sample-data/zone-readings.csv")
data = os.path.join(ROOT, "data", "dataset")
if os.path.exists(os.path.join(data, "productInventory.csv")):
    read = lambda n: list(csv.DictReader(open(os.path.join(data, n), encoding="utf-8-sig", newline="")))
    lots = samples.make_lots(read("productInventory.csv"), read("products.csv"))
    with open(os.path.join(OUT, "lot-locations.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=samples.LOT_COLUMNS, lineterminator="\n")
        w.writeheader()
        w.writerows(lots)
    print(f"{len(lots)} rows written to sample-data/lot-locations.csv")
else:
    print("lot-locations.csv left as it is: run ./setup.sh --data-only for the contest CSVs")

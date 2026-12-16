#!/usr/bin/env python3
"""Writes sample-data/zone-readings.csv, Packline's generated sample zone readings, from the
recorded National Weather Service forecast in tests/fixtures (method: src/python/packline/samples.py,
docs/DATASET.md). The same file every run; tests/test_samples.py checks the file in the repo
matches.   python3 scripts/make-sample-readings.py [SET_POINT_C]   (default 12)"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src", "python"))
from packline import samples  # noqa: E402

set_point = float(sys.argv[1]) if len(sys.argv) > 1 else 12.0
rows = samples.make(samples.recorded(os.path.join(ROOT, "tests", "fixtures", samples.RECORDED)), set_point)
os.makedirs(os.path.join(ROOT, "sample-data"), exist_ok=True)
with open(os.path.join(ROOT, "sample-data", "zone-readings.csv"), "w", encoding="utf-8", newline="") as f:
    f.write(samples.to_csv(rows))
print(f"{len(rows)} rows written to sample-data/zone-readings.csv")

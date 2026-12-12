import os
import sys

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "src", "python"))

from packline import csvdata, plain, remap  # noqa: E402

# The data is a snapshot of Dec 2026: read dates as Sam did that week, in any year.
plain.THIS_YEAR = 2026


def _dataset_dir():
    for d in (os.environ.get("PACKLINE_DATASET"), os.path.join(ROOT, "data", "dataset")):
        if d and os.path.exists(os.path.join(d, "salesOrders.csv")):
            return d
    return None


@pytest.fixture(scope="session")
def dataset():
    d = _dataset_dir()
    if not d:
        pytest.skip("contest dataset missing: run ./setup.sh --data-only first")
    return d


@pytest.fixture(scope="session")
def remapped(dataset, tmp_path_factory):
    out = tmp_path_factory.mktemp("sc")
    remap.remap_dir(dataset, str(out))
    return str(out)


@pytest.fixture(scope="session")
def data(remapped):
    return csvdata.load(remapped)


@pytest.fixture(scope="session")
def weather_payload():
    """A real NWS hourly forecast for the warehouse grid point, recorded 10 Dec 2026."""
    import json
    with open(os.path.join(ROOT, "tests", "fixtures", "nws-hourly-ctp-109-38-2026-12-10.json")) as f:
        return json.load(f)

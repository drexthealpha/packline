"""Write the API answers the screens need, as JSON files, so the UX checks and the
screenshots run without the SCO container.

Each answer is made by the same `packline` code that Packline.API calls inside IRIS
(Packline.Board, Packline.Humidity, Packline.Lots), on the contest CSV files and the NWS
forecast recorded on 10 Dec 2026. The warehouse hour is fixed at 07:00 that morning.

    python3 src/ui/ux/make-fixtures.py        (needs ./setup.sh --data-only once)
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT, "src", "python"))

from packline import alerts, board, csvdata, lots, remap, weather  # noqa: E402

ASOF = "2026-12-11"
NOW = "2026-12-10T07:00"
OUT = os.path.join(HERE, "fixtures")


def main():
    sc = os.path.join(ROOT, "data", "sc")
    if not os.path.exists(os.path.join(sc, "salesOrders.csv")):
        remap.remap_dir(os.path.join(ROOT, "data", "dataset"), sc)
    data = csvdata.load(sc)
    with open(os.path.join(ROOT, "tests", "fixtures", "nws-hourly-ctp-109-38-2026-12-10.json")) as f:
        rows = weather.readings(json.load(f))
    t = weather.DEFAULT_THRESHOLD
    since = NOW[:11] + "00:00"

    hum = weather.summary(rows, t, since=since)
    hum["state"] = alerts.state_at(rows, NOW, t)
    b = board.monday_board(data, ASOF, hum)
    out = {"board": b}
    out["humidity"] = {"location": weather.WAREHOUSE["id"], "threshold": t, "now": NOW,
                       "state": alerts.state_at(rows, NOW, t), "readings": rows,
                       "spells": weather.damp_spells(rows, t, since=since)}
    for s in b["suppliers"]:
        out[f"suppliers/{s['supplierId']}"] = board.supplier_detail(data, s["supplierId"], ASOF)

    inv = data["productInventory"]
    for p in b["nextLots"]:
        item = p["productId"]
        res = lots.next_lot(inv, item, ASOF)
        out[f"lots/next?item={item}"] = dict(res, item=item)
        for qty in (150, 500):
            plan = lots.pick_plan(inv, item, qty, ASOF)
            out[f"lots/next?item={item}&qty={qty}&minDays=21"] = dict(
                res, item=item, picked=plan["picked"], shortfall=plan["shortfall"],
                plan=[{k: x[k] for k in ("lotId", "expirationDate", "take", "packFirst")} for x in plan["picks"]])

    issues = []
    for s in reversed(weather.damp_spells(rows, t, since=since)):
        issues.append({"uid": "HUM-LOC-WARE-001-" + s["start"].replace(":", ""), "kind": "damp",
                       "description": weather.issue_text(s, t), "severity": 1 if s["peak"] >= 95 else 2,
                       "objectType": "Location", "objectId": "LOC-WARE-001", "trigger": "WarehouseHumidityHigh"})
    for lot in reversed(lots.reached_alert(inv, ASOF)):
        issues.append({"uid": "EXP-" + lot["lotId"], "kind": "packFirst", "description": lots.issue_text(lot),
                       "severity": 3, "objectType": "ProductInventory", "objectId": lot["lotId"],
                       "trigger": "LotsToPackFirst"})
    out["issues"] = {"count": len(issues), "issues": issues}
    out["humidity/check"] = {"issuesRaised": 0}

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "api.json"), "w", encoding="utf-8") as f:
        json.dump({"_about": __doc__.strip().splitlines()[0], "routes": out}, f,
                  separators=(",", ":"), sort_keys=True)
    print(f"wrote {len(out)} answers to {os.path.relpath(os.path.join(OUT, 'api.json'), ROOT)}")


if __name__ == "__main__":
    main()

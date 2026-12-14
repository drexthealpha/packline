import pytest

from packline import scorecard


def cards(data, asof="2026-12-11"):
    return scorecard.scorecards(data["suppliers"], data["supplyShipments"], data["supplyShipmentLines"],
                                data["purchaseOrders"], data["purchaseOrderLines"], asof)


def test_weights_must_add_to_100():
    with pytest.raises(ValueError):
        scorecard.validate({"onTime": 60, "onTimeInFull": 30})
    with pytest.raises(ValueError):
        scorecard.validate(standings=[(10, "a", ""), (50, "b", "")])


def test_period_weight_fades_over_twelve_weeks():
    assert scorecard.period_weight(0) == 1 and scorecard.period_weight(6) == 0.5
    assert scorecard.period_weight(12) == 0 and scorecard.period_weight(20) == 0


def test_standing_bands():
    assert scorecard.standing(0)["standing"] == "Very poor"
    assert scorecard.standing(59.9)["standing"] == "Very poor"
    assert scorecard.standing(60)["standing"] == "Poor"
    assert scorecard.standing(79.9)["standing"] == "Poor"
    assert scorecard.standing(85)["standing"] == "Watch"
    assert scorecard.standing(100)["standing"] == "Reliable"


def test_scorecards_on_real_data(data):
    out = cards(data)
    assert len(out) == 6
    assert out[0]["name"] == "Prairie Crunch Snacks" and out[0]["standing"] == "Very poor"
    assert out[-1]["name"] == "Ribbon & Box Packaging" and out[-1]["standing"] == "Reliable"
    for c in out:
        assert 0 <= c["score"] <= 100
        assert sum(p["shipments"] for p in c["periods"]) > 0
        assert all(0 <= p["onTimeInFull"] <= 100 for p in c["periods"] if p["onTimeInFull"] is not None)


def test_score_is_the_weighted_mean_of_periods(data):
    c = cards(data)[0]
    num = sum(p["weight"] * p["score"] for p in c["periods"])
    den = sum(p["weight"] * 100 for p in c["periods"])
    assert abs(100 * num / den - c["score"]) < 0.2


def test_four_weekly_periods_in_the_snapshot(data):
    weeks = {p["week"] for c in cards(data) for p in c["periods"]}
    assert weeks == {0, 1, 2, 3}       # 20 Nov to 11 Dec


def test_no_supplier_to_call_reads_fine(data):
    """A supplier under 80% on time (red on the screens) never gets a standing that reads as fine."""
    from packline import board
    for s in board.monday_board(data, "2026-12-11")["suppliers"]:
        if s["onTimePct"] is not None and s["onTimePct"] < 80:
            assert s["standing"] in ("Very poor", "Poor"), s


def test_standing_and_on_time_colour_share_bands(data):
    """The standing word and the on-time colour (red under 80, amber 80-90, green 90+) agree:
    Cocoa Ridge, score 91.8 but 89.5% on time, reads Watch, not Reliable."""
    from packline import board
    band = lambda p: "red" if p < 80 else "amber" if p < 90 else "green"
    word = {"Very poor": "red", "Poor": "red", "Watch": "amber", "Reliable": "green"}
    for s in board.monday_board(data, "2026-12-11")["suppliers"]:
        if s["onTimePct"] is None:
            continue
        if band(s["onTimePct"]) != "green":
            assert word[s["standing"]] == band(s["onTimePct"]) or s["standing"] == "Very poor", s
        else:
            assert s["standing"] != "Reliable" or s["score"] >= 90, s
    cocoa = [s for s in board.monday_board(data, "2026-12-11")["suppliers"] if s["name"].startswith("Cocoa")][0]
    assert cocoa["standing"] == "Watch"


def test_no_in_full_measure_the_receipt_data_cannot_tell(dataset):
    """Why the on-time KPI has no in-full measure beside it: the data has no received
    quantity, only what each shipment line carried, and on every line of the 1,250 closed POs
    the delivered shipments carried exactly the ordered quantity, so in full would read 100%
    for every supplier. Counted on the CSV files as they come."""
    import csv
    import os
    from collections import defaultdict

    def rows(name):
        return list(csv.DictReader(open(os.path.join(dataset, name), encoding="utf-8-sig")))
    pos = {p["ID"]: p for p in rows("purchaseOrders.csv")}
    ships = {s["ID"]: s for s in rows("supplyShipments.csv")}
    lines = rows("supplyShipmentLines.csv")
    assert not any("receiv" in k.lower() for k in list(lines[0]) + list(next(iter(ships.values()))))
    got = defaultdict(float)
    for l in lines:
        if ships[l["ShipmentId"]]["DeliveryDate"]:
            got[l["OrderLineId"]] += float(l["Quantity"])
    closed = [l for l in rows("purchaseOrderLines.csv") if pos[l["OrderId"]]["Status"] == "Closed"]
    assert len({l["OrderId"] for l in closed}) == 1250
    assert all(got[l["ID"]] == float(l["Quantity"]) for l in closed)

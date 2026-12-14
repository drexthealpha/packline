import pytest

from packline import scorecard


def cards(data, asof="2026-12-11"):
    return scorecard.otif(data["suppliers"], data["supplyShipments"], data["supplyShipmentLines"],
                          data["purchaseOrders"], data["purchaseOrderLines"], asof)


def test_standings_must_rise():
    with pytest.raises(ValueError):
        scorecard.validate(standings=[(10, "a", ""), (50, "b", "")])


def test_standing_bands():
    assert scorecard.standing(0)["standing"] == "Very poor"
    assert scorecard.standing(59.9)["standing"] == "Very poor"
    assert scorecard.standing(60)["standing"] == "Poor"
    assert scorecard.standing(79.9)["standing"] == "Poor"
    assert scorecard.standing(85)["standing"] == "Watch"
    assert scorecard.standing(100)["standing"] == "Reliable"
    assert scorecard.standing(None)["standing"] == "No data"


def test_otif_by_po_line_matches_sql(data):
    """The counts SQL on SC_Data gives (PO lines whose PO's requested date is before Fri 11 Dec;
    on time in full when deliveries by that date carried the whole quantity), per supplier:
    (due, on time in full, late, not in yet)."""
    sql = {"SUP-0001": (462, 428, 28, 6), "SUP-0002": (439, 270, 161, 8), "SUP-0003": (402, 346, 41, 15),
           "SUP-0004": (373, 335, 27, 11), "SUP-0005": (389, 231, 154, 4), "SUP-0006": (390, 379, 8, 3)}
    out = {c["supplierId"]: c for c in cards(data)}
    assert {k: (c["linesDue"], c["linesOtif"], c["missedLate"], c["missedShort"]) for k, c in out.items()} == sql
    assert sum(c["linesOtif"] for c in out.values()) == 1989 and sum(c["linesDue"] for c in out.values()) == 2455
    assert out["SUP-0005"]["otifPct"] == 59.4 and out["SUP-0005"]["standing"] == "Very poor"
    assert out["SUP-0003"]["otifPct"] == 86.1 and out["SUP-0003"]["standing"] == "Watch"


def test_worst_first_and_weeks_add_up(data):
    out = cards(data)
    assert out[0]["name"] == "Prairie Crunch Snacks" and out[-1]["name"] == "Ribbon & Box Packaging"
    pcts = [c["otifPct"] for c in out]
    assert pcts == sorted(pcts)
    for c in out:
        assert sum(w["due"] for w in c["weeks"]) == c["linesDue"]
        assert sum(w["otif"] for w in c["weeks"]) == c["linesOtif"]


def test_no_delivered_line_came_short(data):
    """In full never fails on its own in this data: every line due that is not in full by Fri 11
    Dec has nothing delivered yet, so each miss is late or still missing."""
    lines = scorecard.lines(data["supplyShipments"], data["supplyShipmentLines"], data["purchaseOrders"],
                            data["purchaseOrderLines"], "2026-12-11")
    short = [l for l in lines if l["received"] < l["ordered"]]
    assert len(short) == 47 and all(l["received"] == 0 for l in short)


def test_a_line_part_on_time_is_a_miss():
    """One line of 100: 60 on its date and 40 a day late is late, not 60% on time."""
    ships = [{"uid": "s1", "deliveredDateTime": "2026-12-05 09:00"}, {"uid": "s2", "deliveredDateTime": "2026-12-06 09:00"}]
    sl = [{"supplyShipmentId": "s1", "purchaseOrderLineId": "L", "purchaseOrderId": "P", "quantityShipped": "60"},
          {"supplyShipmentId": "s2", "purchaseOrderLineId": "L", "purchaseOrderId": "P", "quantityShipped": "40"}]
    pos = [{"uid": "P", "SupplierId": "S", "requestedDeliveryDate": "2026-12-05"}]
    pl = [{"uid": "L", "purchaseOrderId": "P", "Quantity": "100"}]
    c = scorecard.otif([{"uid": "S", "Name": "S"}], ships, sl, pos, pl, "2026-12-11")[0]
    assert (c["linesDue"], c["linesOtif"], c["missedLate"], c["otifPct"]) == (1, 0, 1, 0.0)
    # Due on the as-of day itself: not counted yet.
    pos[0]["requestedDeliveryDate"] = "2026-12-11"
    assert scorecard.otif([{"uid": "S", "Name": "S"}], ships, sl, pos, pl, "2026-12-11")[0]["linesDue"] == 0


def test_standing_follows_the_one_figure(data):
    from packline import board
    for s in board.monday_board(data, "2026-12-11")["suppliers"]:
        assert s["standing"] == scorecard.standing(s["otifPct"])["standing"], s
        assert "score" not in s and "onTimePct" not in s


def test_committed_date_is_a_second_basis_on_the_same_lines(data):
    """CHALLENGES.md: the baseline date matters. On the requested date (the default, SCO's KPI)
    1,989 of 2,455 lines are on time in full; judged by the date each line's shipment was
    committed to arrive, 1,443 of the same 2,455 (58.8%): the commitments are often earlier."""
    args = (data["suppliers"], data["supplyShipments"], data["supplyShipmentLines"], data["purchaseOrders"],
            data["purchaseOrderLines"], "2026-12-11")
    req, com = scorecard.otif(*args), scorecard.otif(*args, basis="committed")
    assert sum(c["linesDue"] for c in req) == sum(c["linesDue"] for c in com) == 2455
    assert (sum(c["linesOtif"] for c in req), sum(c["linesOtif"] for c in com)) == (1989, 1443)
    with pytest.raises(ValueError):
        scorecard.otif(*args, basis="promised")
    from packline import board
    s = {x["supplierId"]: x for x in board.monday_board(data, "2026-12-11")["suppliers"]}["SUP-0005"]
    assert (s["otifPct"], s["otifCommittedPct"]) == (59.4, 57.3)


def test_a_line_without_a_commitment_keeps_its_requested_date():
    ships = [{"uid": "s1", "deliveredDateTime": "2026-12-05 09:00", "committedTimeOfArrival": "2026-12-04 09:00"},
             {"uid": "s2", "deliveredDateTime": "2026-12-05 09:00", "committedTimeOfArrival": ""}]
    sl = [{"supplyShipmentId": "s1", "purchaseOrderLineId": "L1", "purchaseOrderId": "P", "quantityShipped": "10"},
          {"supplyShipmentId": "s2", "purchaseOrderLineId": "L2", "purchaseOrderId": "P", "quantityShipped": "10"}]
    pos = [{"uid": "P", "SupplierId": "S", "requestedDeliveryDate": "2026-12-05"}]
    pl = [{"uid": "L1", "purchaseOrderId": "P", "Quantity": "10"}, {"uid": "L2", "purchaseOrderId": "P", "Quantity": "10"}]
    by = {l["lineId"]: l["otif"] for l in scorecard.lines(ships, sl, pos, pl, "2026-12-11", "committed")}
    assert by == {"L1": False, "L2": True}      # L1 came a day after its commitment; L2 had none
    assert all(l["otif"] for l in scorecard.lines(ships, sl, pos, pl, "2026-12-11"))

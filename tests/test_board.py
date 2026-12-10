import csv
import os
from collections import defaultdict

from packline import board


# ---- task 2: next-expiring lot
def test_part004_lot_on_day_21_is_skipped(data):
    # Lots of PART004 on 11 Dec: 30 Nov, 15/20/24 Dec, 1 Jan (exactly 21 days), 4 Jan ...
    res = board.next_lot(data["productInventory"], "PART004", "2026-12-11")
    assert res["lot"]["expirationDate"] == "2027-01-04"
    assert res["lot"]["quantity"] == 93
    reasons = [s["reason"] for s in res["skipped"]]
    assert reasons.count("expired") == 1
    assert reasons.count("expires within 21 days") == 4


def test_min_days_moves_the_boundary(data):
    res = board.next_lot(data["productInventory"], "PART004", "2026-12-11", min_days=20)
    assert res["lot"]["expirationDate"] == "2027-01-01"


def test_part002_skips_its_mid_december_lot(data):
    res = board.next_lot(data["productInventory"], "PART002", "2026-12-11")
    assert res["lot"]["expirationDate"] == "2027-01-02"


def test_unknown_item_has_no_lot(data):
    assert board.next_lot(data["productInventory"], "NOPE", "2026-12-11")["lot"] is None


def test_empty_lot_is_skipped():
    rows = [{"uid": "a", "ProductId": "X", "Quantity": "0", "expirationDate": "2027-06-01"},
            {"uid": "b", "ProductId": "X", "Quantity": "5", "expirationDate": "2027-07-01"}]
    res = board.next_lot(rows, "X", "2026-12-11")
    assert res["lot"]["lotId"] == "b" and res["skipped"][0]["reason"] == "no stock"


# ---- task 1: supplier on-time
def test_scorecard_covers_all_deliveries(data):
    rows = board.supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                    data["supplyShipmentLines"], data["purchaseOrders"])
    assert len(rows) == 6
    assert sum(r["delivered"] for r in rows) == 1667
    assert sum(r["inTransit"] for r in rows) == 110


def test_scorecard_ranks_worst_first(data):
    rows = board.supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                    data["supplyShipmentLines"], data["purchaseOrders"])
    assert rows[0]["name"] == "Prairie Crunch Snacks" and rows[0]["onTimePct"] == 59.6
    assert rows[-1]["name"] == "Ribbon & Box Packaging" and rows[-1]["onTimePct"] == 97.4
    pcts = [r["onTimePct"] for r in rows]
    assert pcts == sorted(pcts)


def test_scorecard_respects_asof(data):
    early = board.supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                     data["supplyShipmentLines"], data["purchaseOrders"],
                                     asof="2026-11-30")
    assert sum(r["delivered"] for r in early) < 1667


# ---- task 4 numbers, checked against a second, plain computation
def test_expiring_inventory(data):
    e = board.expiring_inventory(data["productInventory"], data["products"], "2026-12-11")
    total = sum(float(r["Quantity"]) for r in data["productInventory"])
    assert e["unitsOnHand"] == total
    expired = sum(float(r["Quantity"]) for r in data["productInventory"]
                  if r["expirationDate"][:10] <= "2026-12-11")
    assert e["unitsExpired"] == expired
    assert 0 < e["pctExpiring"] < 100


def test_late_sales_orders(data):
    late = board.late_sales_orders(data["salesOrders"], "2026-12-11")
    expect = [o for o in data["salesOrders"] if o["orderStatus"] in ("Open", "PartialShip")
              and o["committedShipDate"][:10] < "2026-12-11"]
    assert late["count"] == len(expect) == 93


def test_revenue_by_product(data):
    rev = board.revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"])
    assert rev["total"] == round(sum(float(l["Value"]) for l in data["salesOrderLines"]), 2)
    assert len(rev["products"]) == 8
    assert all(p["productId"].startswith("PROD") for p in rev["products"])


def test_board_names_the_suppliers_to_call(data):
    b = board.monday_board(data, "2026-12-11")
    calls = [a for a in b["actions"] if a.startswith("Call ")]
    assert calls and "Prairie Crunch Snacks" in calls[0]
    assert len(b["nextLots"]) == 16


# ---- the screens: structured "do first" lines and one supplier's detail
def test_action_items_match_the_sentences(data):
    b = board.monday_board(data, "2026-12-11")
    assert [a["text"] for a in b["actionItems"]] == b["actions"]
    kinds = [a["kind"] for a in b["actionItems"]]
    assert kinds[0] == "short" and b["actionItems"][0]["ref"] == "PART001"
    assert {"call", "pull", "expiring", "late"} <= set(kinds)
    calls = [a["ref"] for a in b["actionItems"] if a["kind"] == "call"]
    assert calls and all(r.startswith("SUP-") for r in calls)


def test_supplier_detail_agrees_with_the_scorecard(data):
    b = board.monday_board(data, "2026-12-11")
    for s in b["suppliers"]:
        d = board.supplier_detail(data, s["supplierId"], "2026-12-11")
        assert d["name"] == s["name"]
        assert len(d["late"]) == s["lateDeliveries"]
        assert len(d["overdueInTransit"]) == s["overdueInTransit"]
        assert sum(p["dueSoon"] for p in d["openPOs"]) == s["openPOsDueSoon"]
        assert all(r["daysLate"] > 0 for r in d["late"])


def test_supplier_detail_unknown_supplier_is_empty(data):
    d = board.supplier_detail(data, "SUP-NOPE", "2026-12-11")
    assert d["name"] is None and d["late"] == [] and d["openPOs"] == []

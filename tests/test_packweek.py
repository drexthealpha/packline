from collections import defaultdict

from packline import lots, packweek


def test_demand_counts_only_what_is_left_to_ship(data):
    demand = packweek.basket_demand(data["salesOrders"], data["salesOrderLines"],
                                    data["salesShipmentLines"], "2026-12-11", 7)
    assert demand and all(k.startswith("PROD") and v > 0 for k, v in demand.items())


def test_explode_uses_primary_components(data):
    parts = packweek.explode({"PROD001": 1}, data["BOM"])
    expect = {r["itemId"]: float(r["quantity"]) for r in data["BOM"]
              if r["productId"] == "PROD001" and r["isAlternate"] == "0"}
    assert parts == expect


def test_week_check_on_real_data(data):
    week = packweek.week_check(data, "2026-12-11", 7)
    short = {r["productId"]: r for r in week["short"]}
    assert set(short) == {"PART001"}
    r = short["PART001"]
    assert (r["need"], r["shippable"], r["shortfall"]) == (180, 70, 110)
    assert r["shippable"] == lots.available(data["productInventory"], "PART001", "2026-12-11")
    assert r["cover"] and r["cover"][0]["supplier"] == "North Pole Confections"


def test_need_matches_a_plain_count(data):
    week = packweek.week_check(data, "2026-12-11", 7)
    need = defaultdict(float)
    for prod, units in week["baskets"].items():
        for b in data["BOM"]:
            if b["productId"] == prod and b["isAlternate"] == "0":
                need[b["itemId"]] += units * float(b["quantity"])
    assert {r["productId"]: r["need"] for r in week["parts"]} == dict(need)

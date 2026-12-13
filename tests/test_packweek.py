from collections import defaultdict

from packline import lots, packweek


def test_demand_counts_only_what_is_left_to_ship(data):
    demand = packweek.basket_demand(data["salesOrders"], data["salesOrderLines"],
                                    data["salesShipmentLines"], "2026-12-11", 7)
    assert demand and all(k.startswith("PROD") and v > 0 for k, v in demand.items())


def test_demand_goes_by_committed_ship_date():
    """The committed date is the promise (late store orders use it too); the requested date
    only counts when there is no committed one."""
    orders = [
        {"uid": "A", "orderStatus": "Open", "requestedShipDate": "2026-12-12", "committedShipDate": "2026-12-26"},
        {"uid": "B", "orderStatus": "Open", "requestedShipDate": "2026-12-26", "committedShipDate": "2026-12-15"},
        {"uid": "C", "orderStatus": "PartialShip", "requestedShipDate": "2026-12-14", "committedShipDate": ""},
        {"uid": "D", "orderStatus": "Closed", "requestedShipDate": "2026-12-12", "committedShipDate": "2026-12-12"}]
    lines = [{"uid": o + "1", "salesOrderId": o, "ProductId": "P" + o, "Quantity": "2"} for o in "ABCD"]
    demand = packweek.basket_demand(orders, lines, [], "2026-12-11", 7)
    assert demand == {"PB": 2, "PC": 2}


def test_explode_uses_primary_components(data):
    parts = packweek.explode({"PROD001": 1}, data["BOM"])
    expect = {r["itemId"]: float(r["quantity"]) for r in data["BOM"]
              if r["productId"] == "PROD001" and r["isAlternate"] == "0"}
    assert parts == expect


def test_week_check_on_real_data(data):
    """Candy Canes, checked by hand against the CSVs: need 174 on orders with a committed
    ship date by Fri 18 Dec, 70 shippable, so 104 off the shelf. 2,448 are on 10 supply shipments still in transit (status Shipped), and 2,082 are
    still to ship on PO lines due by Fri 18 Dec (870 on Open POs; 390 + 290 + 330 + 63 + 139
    left on PartialShip POs). The earliest cover is a shipment due Tue 8 Dec: chase that."""
    week = packweek.week_check(data, "2026-12-11", 7)
    short = {r["productId"]: r for r in week["short"]}
    assert set(short) == {"PART001"}
    r = short["PART001"]
    assert (r["need"], r["shippable"], r["gap"]) == (174, 70, 104)
    assert r["shippable"] == lots.available(data["productInventory"], "PART001", "2026-12-11")
    assert (r["inTransit"], r["arriving"], r["shortfall"]) == (2448, 4530, 0)
    c = r["cover"][0]
    assert c["kind"] == "shipment" and c["overdue"] and c["date"] == "2026-12-08"
    assert c["shipmentId"].startswith("5b2b1e26") and c["carrier"] == "FedEx" and c["daysOverdue"] == 3
    assert [x["productId"] for x in week["atRisk"]] == ["PART001"]


def _supply_data(ship_status="Shipped", eta="2026-12-09", po_status="PartialShip"):
    return {
        "purchaseOrders": [
            {"uid": "PO1", "SupplierId": "S1", "orderStatus": po_status, "requestedDeliveryDate": "2026-12-14"},
            {"uid": "PO2", "SupplierId": "S2", "orderStatus": "Open", "requestedDeliveryDate": "2026-12-16"},
            {"uid": "PO3", "SupplierId": "S2", "orderStatus": "Closed", "requestedDeliveryDate": "2026-12-12"}],
        "purchaseOrderLines": [
            {"uid": "PO1-10", "purchaseOrderId": "PO1", "ProductId": "P", "Quantity": "100"},
            {"uid": "PO1-20", "purchaseOrderId": "PO1", "ProductId": "P", "Quantity": "40"},
            {"uid": "PO2-10", "purchaseOrderId": "PO2", "ProductId": "P", "Quantity": "25"},
            {"uid": "PO3-10", "purchaseOrderId": "PO3", "ProductId": "P", "Quantity": "999"}],
        "supplyShipments": [
            {"uid": "SH1", "SupplierId": "S1", "Status": ship_status, "CarrierID": "C1",
             "estimatedTimeOfArrival": eta, "deliveredDateTime": "" if ship_status == "Shipped" else eta}],
        "supplyShipmentLines": [
            {"supplyShipmentId": "SH1", "purchaseOrderId": "PO1", "purchaseOrderLineId": "PO1-10", "quantityShipped": "60"}],
        "carriers": [{"uid": "C1", "Name": "UPS"}],
    }


def test_incoming_counts_transit_and_part_shipped_lines():
    d = _supply_data()
    rows = packweek.incoming_supply(d["purchaseOrders"], d["purchaseOrderLines"], d["supplyShipments"],
                                    d["supplyShipmentLines"], d["carriers"], "2026-12-11")["P"]
    got = [(r["kind"], r.get("shipmentId") or r["poId"], r["quantity"], r["overdue"]) for r in rows]
    # in transit 60 (overdue), then 40 + 40 left on the part-shipped PO, then the Open PO; Closed PO ignored
    assert got == [("shipment", "SH1", 60, True), ("po", "PO1", 40, False), ("po", "PO1", 40, False),
                   ("po", "PO2", 25, False)]
    assert rows[0]["carrier"] == "UPS" and rows[0]["daysOverdue"] == 2


def test_delivered_shipment_is_not_incoming():
    d = _supply_data(ship_status="Delivered")
    rows = packweek.incoming_supply(d["purchaseOrders"], d["purchaseOrderLines"], d["supplyShipments"],
                                    d["supplyShipmentLines"], d["carriers"], "2026-12-11")["P"]
    assert all(r["kind"] == "po" for r in rows) and sum(r["quantity"] for r in rows) == 105


def test_overdue_shipment_is_what_the_card_chases(data):
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    first = b["actionItems"][0]
    assert first["kind"] == "short" and "chase FedEx shipment 5b2b1e26" in first["text"]
    assert "North Pole" not in first["text"]


def test_card_orders_when_nothing_covers_in_time():
    from packline import board
    r = {"name": "Bows", "need": 50, "shippable": 10, "gap": 40, "arriving": 15, "inTransit": 0,
         "shortfall": 25, "cover": [{"kind": "po", "overdue": False, "quantity": 15}]}
    assert "25 not covered by what arrives within 7 days, order now" in board.short_text(r, 7)


def test_need_matches_a_plain_count(data):
    week = packweek.week_check(data, "2026-12-11", 7)
    need = defaultdict(float)
    for prod, units in week["baskets"].items():
        for b in data["BOM"]:
            if b["productId"] == prod and b["isAlternate"] == "0":
                need[b["itemId"]] += units * float(b["quantity"])
    assert {r["productId"]: r["need"] for r in week["parts"]} == dict(need)


def test_reorder_on_real_data(data):
    """Candy Canes: if the overdue FedEx shipment does not come, the 117 on Prairie Crunch's
    shipment due Fri 11 Dec would cover the 104, but Prairie Crunch is Very poor, so a backup
    is ordered from the best source: Ribbon & Box Packaging, 33 of 33 candy-cane deliveries by the PO date,
    5 days (median) from PO to delivery."""
    from packline import board
    r = {x["productId"]: x for x in packweek.week_check(data, "2026-12-11", 7)["atRisk"]}["PART001"]
    ro = r["reorder"]
    assert ro["quantity"] == 0
    assert (ro["backup"]["supplierId"], ro["backup"]["quantity"], ro["backup"]["date"]) == ("SUP-0005", 117, "2026-12-11")
    assert (ro["supplierId"], ro["deliveries"], ro["onTimePct"], ro["leadDays"], ro["arrives"]) == ("SUP-0006", 33, 100.0, 5, "2026-12-16")
    step = board.monday_board(data, "2026-12-11")["actionItems"][0]["nextStep"]
    # Prairie Crunch is Very poor: its 117 "were due" on the data day, never counted on: a backup order.
    assert "117 were due Fri 11 Dec from Prairie Crunch Snacks, a Very poor supplier (59.6% on time)" in step
    assert "order a backup of 104 from Ribbon & Box Packaging (100% on time for this part, about 5 days)" in step
    assert "arrive on time" not in step and "no extra order" not in step


def test_fallback_never_counts_on_a_poor_supplier(data):
    """On 14 Dec the fallback for Candy Canes is Golden Oven (Poor): a backup order, not
    "no extra order needed". A Reliable supplier's arrival is still enough."""
    from packline import board
    b = board.monday_board(data, "2026-12-14")
    for a in b["actionItems"]:
        assert "arrive on time" not in a["nextStep"]
    step = b["actionItems"][0]["nextStep"]
    assert "from Golden Oven Bakery, a Poor supplier (63.7% on time): order a backup of 159" in step
    r = {"reorder": {"quantity": 0, "supplierId": None,
                     "backup": {"quantity": 50, "supplier": "X", "supplierId": "S1", "date": "2026-12-12",
                                "standing": "Reliable", "onTimePct": 95.0}},
         "cover": [{"overdue": True}], "gap": 40}
    assert board.short_next_step(r).endswith("50 from X are due Sat 12 Dec: no extra order needed.")


def test_part_sources_match_a_plain_count(dataset, data):
    """Deliveries, on time and lead time per part and supplier, counted on the raw CSVs."""
    import csv
    import os
    from datetime import date
    rd = lambda n: list(csv.DictReader(open(os.path.join(dataset, n + ".csv"), encoding="utf-8-sig")))
    po = {p["ID"]: p for p in rd("purchaseOrders")}
    ship = {s["ID"]: s for s in rd("supplyShipments")}
    d = lambda v: date.fromisoformat(v[:10])
    for sup in ("SUP-0005", "SUP-0006"):
        seen, on, lead = set(), 0, []
        for l in rd("supplyShipmentLines"):
            s, p = ship[l["ShipmentId"]], po.get(l["OrderId"])
            if l["ProductId"] != "PART001" or not p or p["SupplierId"] != sup or not s["DeliveryDate"] or l["ShipmentId"] in seen:
                continue
            seen.add(l["ShipmentId"])
            on += d(s["DeliveryDate"]) <= d(p["RequestedDeliveryDate"])
            lead.append((d(s["DeliveryDate"]) - d(p["PlacedDate"])).days)
        got = packweek.part_sources(data)[("PART001", sup)]
        assert (got["delivered"], got["onTime"], got["leadDays"]) == (len(seen), on, sorted(lead)[len(lead) // 2])


def test_reorder_orders_what_on_time_supply_leaves():
    """Gap 100: an overdue 80 does not count, an on-time 30 within the week does, a 50 after
    the week does not: order 70, from the source with the best on-time share over 5 or more
    deliveries (a perfect record over 2 deliveries is not enough)."""
    supply = [{"kind": "shipment", "shipmentId": "S1", "poId": "P1", "supplierId": "A", "date": "2026-12-08", "quantity": 80, "overdue": True},
              {"kind": "po", "poId": "P2", "supplierId": "B", "date": "2026-12-14", "quantity": 30, "overdue": False},
              {"kind": "po", "poId": "P3", "supplierId": "B", "date": "2026-12-25", "quantity": 50, "overdue": False}]
    sources = {("X", "A"): {"delivered": 10, "onTime": 9, "leadDays": 6},
               ("X", "B"): {"delivered": 10, "onTime": 7, "leadDays": 3},
               ("X", "C"): {"delivered": 2, "onTime": 2, "leadDays": 1}}
    row = {"productId": "X", "gap": 100}
    ro = packweek.reorder(row, supply, sources, {"A": "Acme"}, "2026-12-11", "2026-12-18")
    assert ro["quantity"] == 70 and ro["backup"]["poId"] == "P2"
    assert (ro["supplierId"], ro["supplier"], ro["onTimePct"], ro["leadDays"], ro["arrives"]) == ("A", "Acme", 90.0, 6, "2026-12-17")
    from packline import board
    step = board.short_next_step(dict(row, cover=supply[:1], reorder=ro))
    assert step == "Chase it for a firm date. If the chase fails, order 70 now from Acme (90% on time for this part, about 6 days)."

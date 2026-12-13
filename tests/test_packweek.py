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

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
    ship date by Fri 18 Dec, 70 shippable, so 104 off the shelf. 2,448 are on 10 supply
    shipments in transit (status Shipped) whose PO date is by Fri 18 Dec (the one date rule,
    packweek.shipment_due), and 2,082 are still to ship on PO lines due by Fri 18 Dec (870 on
    Open POs; 390 + 290 + 330 + 63 + 139 left on PartialShip POs): 4,530 arrive, no
    shortfall. The earliest cover is Cocoa Ridge's d9882c88, PO date Thu 10 Dec: 1 day
    overdue, chase that. FedEx 5b2b1e26 (estimated 8 Dec) has PO date 14 Dec: not overdue."""
    week = packweek.week_check(data, "2026-12-11", 7)
    short = {r["productId"]: r for r in week["short"]}
    assert set(short) == {"PART001"}
    r = short["PART001"]
    assert (r["need"], r["shippable"], r["gap"]) == (174, 70, 104)
    assert r["shippable"] == lots.available(data["productInventory"], "PART001", "2026-12-11")
    assert (r["inTransit"], r["arriving"], r["shortfall"]) == (2448, 4530, 0)
    c = r["cover"][0]
    assert c["kind"] == "shipment" and c["overdue"] and c["date"] == "2026-12-10"
    assert c["shipmentId"].startswith("d9882c88") and c["carrier"] == "FedEx" and c["daysOverdue"] == 1
    fedex = next(x for x in packweek.incoming_supply(
        data["purchaseOrders"], data["purchaseOrderLines"], data["supplyShipments"],
        data["supplyShipmentLines"], data["carriers"], "2026-12-11")["PART001"] if x.get("shipmentId", "").startswith("5b2b1e26"))
    assert (fedex["date"], fedex["overdue"]) == ("2026-12-14", False)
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
    """Card 1 says what the shortfall maths says (shortfall 0: what is due this week covers
    the 104) and chases the one arrival past its PO date, at the lower severity."""
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    r = b["week"]["atRisk"][0]
    text = board.short_text(r, 7, board.to_date("2026-12-18"))
    assert text == ("104 Candy Canes (12 ct) short now; 94% likely in by Sat 12 Dec. "
                    "Chase 2 Dec PO ($3,605) by FedEx, 1 day late.")
    assert board.short_next_step(r).startswith("Ask Cocoa Ridge Chocolatiers for a firm date and the FedEx tracking number (SCO has none).")
    assert "5b2b1e26" not in text and "this week:" not in text
    # Covered by what is due this week: not a card to act on, an info line, and its overdue
    # shipment is asked about on the first supplier call.
    assert not any(a["kind"] == "short" for a in b["actionItems"]) and "One delivery on the way, from Cocoa Ridge Chocolatiers, is 1 day late: ask for a firm date on that call." in b["covered"][0]
    sup = next(c for c in b["cards"] if c["kind"] == "suppliers")
    assert sup["nextStep"] == "Short of Candy Canes (12 ct): get a date for the overdue FedEx shipment."
    assert sup["why"] == "Owed: 2 Dec PO ($3,605), due Thu 10 Dec."


def test_card_orders_when_nothing_covers_in_time():
    from datetime import date
    from packline import board
    r = {"name": "Bows", "need": 50, "shippable": 10, "gap": 40, "arriving": 15, "inTransit": 0,
         "shortfall": 25, "cover": [{"kind": "po", "overdue": False, "quantity": 15}]}
    assert "40 Bows short now; 25 not covered by what is due by Fri 18 Dec: order now." == board.short_text(r, 7, date(2026, 12, 18))


def test_need_matches_a_plain_count(data):
    week = packweek.week_check(data, "2026-12-11", 7)
    need = defaultdict(float)
    for prod, units in week["baskets"].items():
        for b in data["BOM"]:
            if b["productId"] == prod and b["isAlternate"] == "0":
                need[b["itemId"]] += units * float(b["quantity"])
    assert {r["productId"]: r["need"] for r in week["parts"]} == dict(need)


def test_reorder_on_real_data(data):
    """Candy Canes on 11 Dec: if the overdue Cocoa Ridge shipment does not come, Golden Oven's
    430 due Sat 12 Dec is not counted on (Poor), but Harvest Hollow (Reliable) has
    210 due that day: no backup order. Should one be needed, it goes to North
    Pole, the supplier most likely to deliver by Fri 18 Dec (cover.plan: 0% late in its last
    20 deliveries, 6 days for this part). No other arrival of the part is past its PO date."""
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    r = {x["productId"]: x for x in b["week"]["atRisk"]}["PART001"]
    ro = r["reorder"]
    assert ro["quantity"] == 0
    assert [(c["supplierId"], c["quantity"], c["date"]) for c in ro["covers"]] == [("SUP-0004", 210, "2026-12-11")]
    assert (ro["skipped"]["supplierId"], ro["skipped"]["quantity"]) == ("SUP-0002", 430)
    assert (ro["supplierId"], ro["deliveries"], ro["onTimePct"], ro["leadDays"], ro["arrives"]) == ("SUP-0001", 30, 90.0, 6, "2026-12-17")
    step = board.short_next_step(r)
    assert step == ("Ask Cocoa Ridge Chocolatiers for a firm date and the FedEx tracking number (SCO has none). If it fails, 210 from Harvest Hollow Nut Co. due Fri 11 Dec "
                    "cover it: no extra order needed.")
    assert ro["chase"] == []


def test_fallback_never_counts_on_a_poor_supplier(data):
    """On 14 Dec Prairie Crunch's 260 (Very poor), due that day, is skipped; Harvest Hollow's
    280 (Reliable), due the same day, covers the 159."""
    from packline import board
    b = board.monday_board(data, "2026-12-14")
    step = board.short_next_step(b["week"]["atRisk"][0])
    assert "280 from Harvest Hollow Nut Co. due Mon 14 Dec cover it: no extra order needed" in step
    ro = b["week"]["atRisk"][0]["reorder"]
    assert (ro["skipped"]["supplierId"], ro["skipped"]["quantity"]) == ("SUP-0005", 260)
    assert "Prairie" not in step.split("Also chase")[0]


_SOURCES = {("X", "A"): {"delivered": 10, "onTime": 9, "leadDays": 6},
            ("X", "B"): {"delivered": 10, "onTime": 7, "leadDays": 3},
            ("X", "C"): {"delivered": 2, "onTime": 2, "leadDays": 1}}
_LATE = {"kind": "shipment", "shipmentId": "S1", "poId": "P1", "supplierId": "A", "date": "2026-12-08",
         "quantity": 80, "overdue": True, "daysOverdue": 3}


def _fallback(supply, gap=100, poor=("P",)):
    from packline import board
    row = {"productId": "X", "gap": gap, "cover": [_LATE]}
    ro = packweek.reorder(row, [_LATE] + supply, _SOURCES, {"A": "Acme", "B": "Best", "P": "Poorly"},
                          "2026-12-11", "2026-12-18", poor=set(poor))
    for c in ro["covers"] + [ro["skipped"] or {}]:
        c["standing"] = "Very poor" if c.get("supplierId") == "P" else "Reliable"
    return ro, board.short_next_step(dict(row, reorder=ro))


def test_fallback_covered_by_good_arrivals():
    """A Very poor 120 first is skipped; good arrivals of 60 and 50 before a backup could
    arrive (17 Dec) cover the 100: no backup."""
    ro, step = _fallback([
        {"kind": "po", "poId": "P2", "supplierId": "P", "date": "2026-12-12", "quantity": 120, "overdue": False},
        {"kind": "po", "poId": "P3", "supplierId": "B", "date": "2026-12-13", "quantity": 60, "overdue": False},
        {"kind": "po", "poId": "P4", "supplierId": "B", "date": "2026-12-15", "quantity": 50, "overdue": False}])
    assert ro["quantity"] == 0 and [c["poId"] for c in ro["covers"]] == ["P3", "P4"]
    assert step == ("Ask the supplier for a firm date and the carrier tracking number (SCO has none). If it fails, 60 from Best due Sun 13 Dec and 50 from Best "
                    "due Tue 15 Dec cover it: no extra order needed.")


def test_fallback_partly_covered_orders_the_rest():
    """Good 30 within the week; a good 50 after a backup could arrive (17 Dec) does not
    count: a backup of 70, the same number as reorder.quantity."""
    ro, step = _fallback([
        {"kind": "po", "poId": "P2", "supplierId": "B", "date": "2026-12-14", "quantity": 30, "overdue": False},
        {"kind": "po", "poId": "P3", "supplierId": "B", "date": "2026-12-18", "quantity": 50, "overdue": False}])
    assert ro["quantity"] == 70 and ro["by"] == "2026-12-17"
    assert (ro["supplierId"], ro["supplier"], ro["onTimePct"], ro["leadDays"], ro["arrives"]) == ("A", "Acme", 90.0, 6, "2026-12-17")
    assert step == ("Ask the supplier for a firm date and the carrier tracking number (SCO has none). If it fails, 30 from Best due Mon 14 Dec cover 30: order a backup "
                    "of 70 now from Acme (90.0% on time for this part, about 6 days).")


def test_fallback_only_poor_arrivals_orders_all():
    """Only a Very poor supplier's arrival: a backup for the whole gap. Another overdue
    shipment of the part is named to chase."""
    from packline import common
    common.name_pos([{"uid": "P9", "SupplierId": "B", "orderPlacedDate": "2026-12-01", "OrderValue": "120"}])
    other = {"kind": "shipment", "shipmentId": "S9", "poId": "P9", "supplierId": "B", "date": "2026-12-09",
             "quantity": 40, "overdue": True, "daysOverdue": 2}
    ro, step = _fallback([other,
        {"kind": "po", "poId": "P2", "supplierId": "P", "date": "2026-12-12", "quantity": 500, "overdue": False}])
    assert ro["quantity"] == 100 and ro["covers"] == []
    assert step == ("Ask the supplier for a firm date and the carrier tracking number (SCO has none). If it fails, nothing you can count on arrives by Thu 17 Dec "
                    "(500 from Poorly, a Very poor supplier, is not counted on): order a backup of 100 now "
                    "from Acme (90.0% on time for this part, about 6 days). Also chase 40 from Best on 1 Dec PO ($120) by carrier (due Wed 9 Dec).")


def test_best_source_falls_back_to_the_overall_record():
    """No supplier has delivered the part 5 times: the best overall on-time record is named,
    and said to be overall."""
    from packline import board
    sources = {("Y", "A"): {"delivered": 10, "onTime": 10, "leadDays": 2},
               (None, "A"): {"delivered": 20, "onTime": 14, "leadDays": 4},
               (None, "B"): {"delivered": 20, "onTime": 18, "leadDays": 5}}
    row = {"productId": "X", "gap": 100, "cover": [_LATE]}
    ro = packweek.reorder(row, [_LATE], sources, {"A": "Acme", "B": "Best"}, "2026-12-11", "2026-12-18")
    assert (ro["supplier"], ro["onTimePct"], ro["onTimeFor"]) == ("Best", 90.0, "all")
    assert "from Best (90.0% on time overall, about 5 days)" in board.short_next_step(dict(row, reorder=ro))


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


def test_whatif_one_late_arrival_names_the_orders_that_fail(data):
    # Of the arrivals due this week, only Harvest Hollow's shipment due today carries Candy
    # Canes that store orders need today: one day late, three orders miss their ship date.
    choices = packweek.whatif_choices(data, "2026-12-11")
    assert all("2026-12-11" <= c["date"] <= "2026-12-18" for c in choices)
    breaks = [c for c in choices if c["breaksAfter"]]
    assert [(c["supplier"], c["date"], c["breaksAfter"]) for c in breaks] == [("Harvest Hollow Nut Co.", "2026-12-11", 1)]
    r = packweek.whatif(data, "2026-12-11", breaks[0]["id"], 1)
    assert r["newDate"] == "2026-12-12" and r["failBefore"] == 0 and r["failAfter"] == 3
    assert sorted(o["customer"] for o in r["orders"]) == ["Lakeview Supermarket", "Main Street Market", "Riverbend Pharmacy"]
    assert {o["partName"] for o in r["orders"]} == {"Candy Canes (12 ct)"}


def test_whatif_a_delay_stock_covers_breaks_nothing(data):
    choices = packweek.whatif_choices(data, "2026-12-11")
    calm = next(c for c in choices if c["breaksAfter"] is None)
    r = packweek.whatif(data, "2026-12-11", calm["id"], 7)
    assert r["orders"] == [] and r["failAfter"] == r["failBefore"]
    assert packweek.whatif(data, "2026-12-11", "no-such-arrival", 1) is None


def test_order_the_rest_goes_to_the_most_reliable_source(data):
    """The pick plan's "Order the rest": a supplier whose trade makes the part (its name: the
    Bakery for cookies), passed over under 80% on time overall (Golden Oven Bakery: Poor); then a
    strategic supplier (North Pole Confections), the best on-time record for the part, its lead
    time and arrival, and the value at the part's PO unit cost. Panel 57: Gingerbread Cookies
    went to Ribbon & Box Packaging."""
    o = packweek.order_choice(data, "PART004", "2026-12-11", 350)
    assert (o["supplier"], o["onTimePct"], o["deliveries"]) == ("North Pole Confections", 96.4, 28)
    assert (o["unitCost"], o["value"]) == (4.5, 1575.0)
    assert packweek.order_choice(data, "NOPE", "2026-12-11", 1)["onTimeFor"] == "all"


def test_every_reorder_goes_to_a_supplier_that_has_supplied_the_item(data):
    """Panel 57: a reorder must go to a supplier that supplies the item in the contest data.
    For every part, "Order the rest" names a supplier with PO lines for that part."""
    from collections import Counter
    po = {p["uid"]: p["SupplierId"] for p in data["purchaseOrders"]}
    lines = Counter((l["ProductId"], po[l["purchaseOrderId"]]) for l in data["purchaseOrderLines"] if l["purchaseOrderId"] in po)
    parts = sorted({p for p, _ in lines})
    assert len(parts) == 16
    for part in parts:
        o = packweek.order_choice(data, part, "2026-12-11", 10)
        assert lines[(part, o["supplierId"])] > 0, part


def test_a_reorder_goes_to_a_supplier_whose_trade_makes_the_part(data):
    """The contest PO history has every supplier on every part. A reorder never goes to the box
    maker for food, and the box maker gets the packaging."""
    names = {p["uid"]: p["Name"] for p in data["products"]}
    got = {names[p]: packweek.order_choice(data, p, "2026-12-11", 1)["supplier"]
           for p in ("PART001", "PART002", "PART010", "PART009", "PART016")}
    assert got == {"Candy Canes (12 ct)": "North Pole Confections", "Peppermint Bark (8 oz)": "North Pole Confections",
                   "Roasted Cinnamon Almonds (8 oz)": "Harvest Hollow Nut Co.",
                   "Hot Cocoa Mix (6 pk)": "Cocoa Ridge Chocolatiers", "Gift Basket & Wrap Set": "Ribbon & Box Packaging"}
    food = [p["uid"] for p in data["products"] if p["uid"].startswith("PART") and p["productCategory"] != "Packaging"]
    assert all(packweek.order_choice(data, p, "2026-12-11", 1)["supplier"] != "Ribbon & Box Packaging" for p in food)

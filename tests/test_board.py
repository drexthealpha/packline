from datetime import date
import csv
import json
import os
from collections import defaultdict

from packline import board, stock, plain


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
    """Without the lines, every open or part-shipped order past its committed date: 93."""
    late = board.late_sales_orders(data["salesOrders"], "2026-12-11")
    expect = [o for o in data["salesOrders"] if o["orderStatus"] in ("Open", "PartialShip")
              and o["committedShipDate"][:10] < "2026-12-11"]
    assert late["count"] == len(expect) == 93


def test_shipped_in_full_is_not_late(data):
    """11 of those 93 are PartialShip in the data but every unit is shipped (425dc658: 1
    ordered, 1 shipped). Nothing is left to ship, so they are not late: 82 late orders,
    $8,133.38 booked, $4,909.04 unshipped (the same in IRIS SQL), and none at $0.00."""
    late = board.late_sales_orders(data["salesOrders"], "2026-12-11", (), data["salesOrderLines"],
                                   data["salesShipmentLines"])
    assert (late["count"], late["value"], late["unshipped"], late["shippedInFull"]) == (82, 8133.38, 4909.04, 11)
    assert all(o["unshipped"] > 0 for o in late["orders"])
    assert not any(o["orderId"].startswith("425dc658") for o in late["orders"])
    assert late["orders"][0]["orderId"].startswith("6950087e")


def test_late_orders_say_what_is_still_unshipped(data):
    """Late orders are mostly part-shipped: the money still to ship is what is left on
    their lines (units not shipped x unit price), not the orders' full value."""
    late = board.late_sales_orders(data["salesOrders"], "2026-12-11", (), data["salesOrderLines"],
                                   data["salesShipmentLines"])
    sent = defaultdict(float)
    for s in data["salesShipmentLines"]:
        sent[s["salesOrderLineId"]] += float(s["quantityShipped"])
    ids = {o["orderId"] for o in late["orders"]}
    left = sum(float(l["Value"]) / float(l["Quantity"]) * max(0.0, float(l["Quantity"]) - sent[l["uid"]])
               for l in data["salesOrderLines"] if l["salesOrderId"] in ids and float(l["Quantity"]) > 0)
    assert late["unshipped"] == round(left, 2) == 4909.04
    assert late["value"] == 8133.38
    assert all(o["unshipped"] <= o["value"] + 0.01 for o in late["orders"])


def test_revenue_by_product(data):
    rev = board.revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"])
    assert rev["total"] == round(sum(float(l["Value"]) for l in data["salesOrderLines"]), 2)
    assert len(rev["products"]) == 8
    assert all(p["productId"].startswith("PROD") for p in rev["products"])


def test_revenue_shipped_and_booked(data):
    """Checked against the CSVs: $361,968.39 booked on all store orders, of which $41,361.88
    is on Open orders with nothing shipped; shipped units x unit price give $315,647.55
    (all of Closed and FullShip, $5,868.83 of the $10,827.79 on PartialShip)."""
    rev = board.revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"],
                                   shipment_lines=data["salesShipmentLines"])
    assert (rev["total"], rev["shipped"]) == (361968.39, 315647.55)
    assert all(p["shipped"] <= p["revenue"] for p in rev["products"])
    assert abs(sum(p["shipped"] for p in rev["products"]) - rev["shipped"]) < 0.05


def test_board_names_the_suppliers_to_call(data):
    b = board.monday_board(data, "2026-12-11")
    calls = [a for a in b["actions"] if a.startswith("Call ")]
    assert calls and "Cocoa Ridge Chocolatiers" in calls[0] and "Prairie Crunch Snacks" in calls[1]
    assert len(b["nextLots"]) == 16


# ---- the screens: structured "do first" lines and one supplier's detail
def test_action_items_match_the_sentences(data):
    b = board.monday_board(data, "2026-12-11")
    assert [a["text"] for a in b["actionItems"]] == b["actions"]
    kinds = [a["kind"] for a in b["actionItems"]]
    # High severity first, as in SCO (the late orders past LateStoreOrders' warning level of 50,
    # the mark-down at StockExpiringRate's), then what Sam acts on today (board.PRIORITY); the
    # Candy Canes gap that this week's arrivals cover is an info line, not a line to act on.
    assert kinds == ["late", "expiring", "pull", "call", "call", "call", "chase"]
    sev = [a["severity"] for a in b["actionItems"]]
    assert sev == sorted(sev) and sev[:2] == [1, 1]
    # One story with the late-orders card (the 31 orders that wait) and the call card (the
    # late delivery it chases): short now, on the way, so no extra order.
    assert b["covered"] == ["104 Candy Canes (12 ct) short now and 31 late store orders wait on them; 94% likely in "
                            "by Sat 12 Dec, so no extra order. One delivery on the way, from Cocoa Ridge Chocolatiers, "
                            "is 1 day late: ask for a firm date on that call."]
    calls = [a["ref"] for a in b["actionItems"] if a["kind"] == "call"]
    assert calls and all(r.startswith("SUP-") for r in calls)


def test_one_call_rule_cocoa_ridge_holds_the_candy_canes(data):
    """Call today (board.CALL_RULE): a supplier holding an overdue arrival a short item waits
    on (Cocoa Ridge, Watch at 89.5% on time vs the PO date, holds the Candy Canes shipment
    d9882c88, 1 day past its PO date), then the Poor and Very poor suppliers that owe
    POs this week. Every page reads the same callWhy and callRank."""
    b = board.monday_board(data, "2026-12-11")
    by_id = {s["supplierId"]: s for s in b["suppliers"]}
    calls = [a["ref"] for a in b["actionItems"] if a["kind"] == "call"]
    assert calls == ["SUP-0003", "SUP-0005", "SUP-0002"]
    assert [by_id[r]["callRank"] for r in calls] == [1, 2, 3]
    assert all(by_id[r]["callWhy"] for r in calls)
    assert not any(s["callWhy"] or s["callRank"] for s in b["suppliers"] if s["supplierId"] not in calls)
    cocoa = by_id["SUP-0003"]
    assert cocoa["standing"] == "Watch" and cocoa["overdueInTransit"] == 7
    assert cocoa["callWhy"] == "overdue Candy Canes (12 ct) shipment"
    card = next(a for a in b["actionItems"] if a["ref"] == "SUP-0003")
    assert card["text"].startswith("Call Cocoa Ridge Chocolatiers (Watch): 2 Dec PO ($3,605) for short Candy Canes (12 ct) is 1 day overdue.")
    assert "7 shipments overdue; 10 POs (2,410 units) due by Fri 18 Dec, 7 part-shipped." in card["text"]
    assert card["nextStep"].startswith("Start with 2 Dec PO ($3,605) by FedEx")
    prairie = next(a for a in b["actionItems"] if a["ref"] == "SUP-0005")
    assert prairie["text"].startswith("Call Prairie Crunch Snacks (Very poor): 11 POs (3,203 units) due by Fri 18 Dec, 8 part-shipped.")
    chase = next(a for a in b["actionItems"] if a["kind"] == "chase")
    assert chase["nextStep"].endswith("Ask Cocoa Ridge Chocolatiers, Prairie Crunch Snacks and Golden Oven Bakery when you call them.")


def test_supplier_owes_part_shipped_balances_too(data):
    """The supplier sheet and the call cover every PO the supplier still owes this week, the
    part-shipped balances included, with the units the shortage maths counts as incoming
    (packweek.incoming_supply). SQL on SC_Data gives the same: 50 part-shipped POs owe
    10,655 units by Fri 18 Dec (Prairie 8 owe 1,253); Prairie in all: 11 POs, 3,203 units."""
    from collections import defaultdict
    from packline import packweek
    b = board.monday_board(data, "2026-12-11")
    by_id = {s["supplierId"]: s for s in b["suppliers"]}
    sup = packweek.incoming_supply(data["purchaseOrders"], data["purchaseOrderLines"], data["supplyShipments"],
                                   data["supplyShipmentLines"], (), "2026-12-11")
    incoming = defaultdict(float)
    for rows in sup.values():
        for r in rows:
            if r["kind"] == "po" and r["date"] <= "2026-12-18":
                incoming[r["supplierId"]] += r["quantity"]
    part = [0, 0.0]
    for sid, s in by_id.items():
        d = board.supplier_detail(data, sid, "2026-12-11")
        due = [p for p in d["openPOs"] if p["dueSoon"]]
        assert len(due) == s["openPOsDueSoon"] and sum(p["unitsLeft"] for p in due) == s["unitsOwedSoon"] == incoming[sid]
        part[0] += sum(p["partShipped"] for p in due)
        part[1] += sum(p["unitsLeft"] for p in due if p["partShipped"])
    assert part == [50, 10655.0]
    assert (by_id["SUP-0005"]["openPOsDueSoon"], by_id["SUP-0005"]["partShippedDueSoon"], by_id["SUP-0005"]["unitsOwedSoon"]) == (11, 8, 3203.0)
    po = next(p for p in board.supplier_detail(data, "SUP-0005", "2026-12-11")["openPOs"] if p["poId"].startswith("140ed512"))
    assert po["partShipped"] and (po["unitsOrdered"], po["unitsLeft"]) == (640.0, 380.0)


def test_expiring_line_has_a_next_step(data):
    """The expiring line's next step: this week's baskets first, then the soonest expiry week
    of the mark-down (markdown_summary)."""
    b = board.monday_board(data, "2026-12-11")
    line = next(a for a in b["actionItems"] if a["kind"] == "expiring")
    assert line["nextStep"].startswith("This week: 17 lots, 21,721 units with 7 days or fewer left, $100,981 at cost.")
    b = board.monday_board(data, "2026-12-11", basket_near_dated=True)
    line = next(a for a in b["actionItems"] if a["kind"] == "expiring")
    assert line["nextStep"].startswith("First pack 4,983 into this week's 1,044 baskets")
    assert " This week: 17 lots, 21,721 units with 7 days or fewer left, $100,981 at cost." in line["nextStep"]
    assert "Issues page" not in line["nextStep"]


def test_markdown_is_a_decision_with_its_size_and_first_step(data):
    """The mark-down is half the stock, so the card says so: its share of units and of value
    at cost, SCO's warning level (25% on StockExpiringRate) makes it high severity, and it is
    split into what Sam does first: by expiry week, soonest first, and the biggest lots."""
    import json
    import os
    b = board.monday_board(data, "2026-12-11")
    m = b["expiring"]["summary"]
    assert (m["units"], m["value"], m["pctUnits"], m["pctValue"]) == (64569, 344561.0, 52.6, 49.8)
    assert [(w["to"], w["units"]) for w in m["weeks"]] == [("2026-12-18", 21721), ("2026-12-25", 25723), ("2027-01-01", 17125)]
    kpi = json.load(open(os.path.join(os.path.dirname(__file__), "..", "kpi", "StockExpiringRate.json")))
    assert m["warnPct"] == kpi["warningThreshold"] and m["severe"]
    assert sum(w["units"] for w in m["weeks"]) == m["units"] == b["expiring"]["baskets"]["markdownUnits"]
    assert round(sum(w["value"] for w in m["weeks"]), 2) == m["value"] == b["expiring"]["baskets"]["markdownValue"]
    card = next(c for c in b["cards"] if c["kind"] == "expiring")
    line = next(a for a in b["actionItems"] if a["kind"] == "expiring")
    assert line["severity"] == 1 and card["severity"] == 1
    # The face leads with this week's job: the lots with 7 days or fewer left (week 1-7), what
    # to do and who does it; the share the rule catches is second, as context.
    w = m["weeks"][0]
    assert (w["days"], w["units"], w["lots"], w["value"]) == ("1-7", 21721, 17, 100981.0)
    # The headline is the face (one source for GET /board and the screen); the larger figure
    # leads the rule under Details.
    assert card["headline"] == "21,721 units to mark down this week."
    assert card["owner"] == "Sam"
    assert card["nextStep"] == "Price these 17 lots down today for local sale."
    # Why the whole is so large, one plain sentence on the face: the stock's own dates (95% of
    # the units on hand expire by 27 Jan), not transit or lead times; what the number counts
    # is the second line under Details.
    assert b["expiring"]["horizon"] == "2027-01-27"
    assert card["rule"] == ("64,569 units can't reach stores in time. Why so many: 95% of all stock expires by Wed 27 Jan 2027; "
                            f"the 21-day rule catches {plain.pct(m['pctUnits'])} today.")
    # The expiry figures, each once, in one story (the README says the same): expired, expiring
    # within the 21-day rule, and of those, this week's mark-down.
    # The card: who and by when, one line of why, and Details of three lines at most (longer
    # Details were too much to read): this week's job, the same units by item type (the
    # mark-down split by type), the sign-off.
    assert (card["by"], card["why"]) == ("today", "Stores take only lots with more than 21 days left.")
    assert card["details"] == [
        "This week: 17 lots, 21,721 units with 7 days or fewer left, $100,981 at cost.",
        "By type: snacks 8,162, cookies 5,290, nuts 2,920, other 5,349 units.",
        "Over the 25% warning level: a manager signs off."]
    # The full count, one line in the API (figures): expired, expiring within the 21-day rule, and
    # of those, this week's mark-down. The rest is no longer on the card.
    f = card["figures"]
    assert len(f) == 1
    assert f[0] == (f"Expired: 5,091 units, to pull. Expire within 21 days: 64,569 units ({plain.pct(m['pctUnits'])} of stock), "
                    "too late for stores. Of those, 21,721 expire within 7 days: mark them down this week.")
    bands = {x["band"]: x["units"] for x in b["expiring"]["bands"]}
    assert (sum(bands.values()), bands["91-180 days"] + bands["181-365 days"] + bands["over a year"]) == (122783, 70)
    assert stock.markdown_rule(b["expiring"]).startswith("Rule used: ")
    assert stock.markdown_value_line(m) == "The whole mark-down: $344,561 at cost, 49.8% of the stock's value."
    assert any(d.startswith("Biggest lots: ") for d in stock.markdown_details(m))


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


def test_action_texts_read_plainly(data, weather_payload):
    """What Sam reads: no ISO dates or times, no "PO(s)", no ">=", thousands separated."""
    import re
    from packline import weather
    hum = weather.summary(weather.readings(weather_payload))
    b = board.monday_board(data, "2026-12-11", hum)
    assert {a["kind"] for a in b["actionItems"]} >= {"call", "pull", "expiring", "late", "damp"}
    for t in b["actions"]:
        assert not re.search(r"\d{4}-\d\d-\d\d|T\d\d:\d\d|\(s\)|>=|<=|\d\.0\b", t), t
        assert not re.search(r"(?<![\w,.])\d{4,}(?![\w%])", t), t   # 5091 -> 5,091 (not ids)
    damp = next(a["text"] for a in b["actionItems"] if a["kind"] == "damp")
    assert re.search(r"(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2} \w{3}[, ]+\d\d:\d\d", damp), damp
    assert "inside at 12 °C" in damp


def test_one_sco_issue_per_event(data, weather_payload):
    """Each line stands for SCO issues; an event that has its own issue (a damp spell, the
    lots SCO's KPI raises mark-down issues for) is pointed at, never filed a second time."""
    from packline import weather
    rows = weather.readings(weather_payload)
    b = board.monday_board(data, "2026-12-11", weather.summary(rows))
    every = [u for a in b["actionItems"] for u in a["uids"]]
    assert len(set(every)) == len(every)
    by = {a["kind"]: a for a in b["actionItems"]}
    assert by["damp"]["uids"] == [board.damp_uid(weather.damp_spells(rows)[0])]
    assert by["expiring"]["uids"] == [] and by["expiring"]["uid"] is None   # SCO's uids, filled in IRIS
    for a in b["actionItems"]:
        assert a["owner"] and a["nextStep"] and a["uid"] == (a["uids"] or [None])[0]
        if (a["uid"] or "").startswith("DO-2026-12-11-"):
            body = board.action_issue(a)
            assert len(body["description"]) <= 128 and len(body["issueData"]) <= 512
        else:
            assert a["kind"] in ("damp", "expiring")


def test_sco_otif_counts_win(data):
    b0 = board.monday_board(data, "2026-12-11")
    worst = b0["suppliers"][0]
    kpi = {s["name"]: {"due": s["linesDue"], "otif": s["linesOtif"]} for s in b0["suppliers"]}
    b1 = board.monday_board(data, "2026-12-11", otif=kpi)
    assert [s["otifPct"] for s in b1["suppliers"]] == [s["otifPct"] for s in b0["suppliers"]]
    assert b1["suppliers"][0]["otifSource"].startswith("SCO KPI")
    best = b0["suppliers"][-1]
    kpi[best["name"]] = {"due": 10, "otif": 1}
    b2 = board.monday_board(data, "2026-12-11", otif=kpi)
    assert b2["suppliers"][0]["name"] == best["name"] and b2["suppliers"][0]["otifPct"] == 10.0
    assert b2["suppliers"][0]["standing"] == "Very poor"


def test_plain_words():
    from packline import plain
    assert plain.day("2026-12-15", this_year=2026) == "Tue 15 Dec"
    assert plain.day("2028-01-14", this_year=2026) == "Fri 14 Jan 2028"
    assert plain.day("2027-01-04", this_year=2027) == "Mon 4 Jan"
    assert plain.span("2026-12-10T07:00", "2026-12-10T09:00") == "Thu 10 Dec, 07:00-09:00"
    assert plain.span("2026-12-10T21:00", "2026-12-11T10:00") == "Thu 10 Dec 21:00 to Fri 11 Dec 10:00"
    assert plain.hour_after("2026-12-10T23:00") == "2026-12-11T00:00"
    assert plain.num(5091.0) == "5,091" and plain.num(59.0, 1) == "59" and plain.num(62.9, 1) == "62.9"
    assert plain.count(1, "open PO") == "1 open PO" and plain.count(3, "open PO") == "3 open POs"
    assert plain.count(2, "delivery") == "2 deliveries" and plain.count(1, "day") == "1 day"


def test_issue_texts_fit_sco_and_read_plainly(data, weather_payload):
    import re
    from packline import lots, weather
    spells = weather.damp_spells(weather.readings(weather_payload))
    texts = [weather.issue_text(s) for s in spells]
    texts += [lots.issue_text(l) for l in lots.reached_alert(data["productInventory"], "2026-12-11")]
    assert len(texts) > len(spells)
    # SCO's lot issues (issueKpi), each worded with its item, units and expiry (kpi_issue):
    # no two alike, so the 54 mark-down issues no longer all carry the KPI's text.
    names = {p["uid"]: p["Name"] for p in data["products"]}
    md = lots.markdown_order(data["productInventory"], data["products"], data["purchaseOrderLines"], "2026-12-11")
    words = [lots.kpi_issue("StockExpiringRate", l, names[l["productId"]]) for l in md]
    assert len(words) == 54 and len({w["description"] for w in words}) == 54
    assert words[0]["description"] == ("Mark down 2,190 Cranberry Granola Bars (6 ct): 1 day left (expires Sat 12 Dec), "
                                       "can't reach stores in time.")
    assert all(len(w["issueData"]) <= 512 and json.loads(w["issueData"])["owner"] == "Sam" for w in words)
    # Only this week's mark-downs (7 days or fewer left: the card's 17 lots, 21,721 units) are
    # High; the other 37 are Low, so SCO's issue list does not cry wolf 54 times.
    high = [l for l, w in zip(md, words) if w["severity"] == 1]
    assert len(high) == 17 and sum(l["quantity"] for l in high) == 21721
    assert {w["severity"] for w in words} == {1, 3}
    pack = [lots.kpi_issue("StockPackFirst", l, None) for l in lots.reached_alert(data["productInventory"], "2026-12-11")]
    assert pack and {w["severity"] for w in pack} == {3}
    texts += [w["description"] for w in words]
    for t in texts:
        assert len(t) <= 128 and not re.search(r"\d{4}-\d\d-\d\d|RH|%\+|(?<![\w,])(?<![A-Z][a-z]{2} )\d{4,}(?![\w])", t), t


def test_plan_has_no_card_from_sample_zone_data(data):
    """The damp-air card comes from the forecast alone: the zone sensors are sample data, a
    check on the Weather page, and put no card or SCO issue on the plan."""
    import inspect
    b = board.monday_board(data, "2026-12-11")
    assert not any(a["kind"] == "zone" for a in b["actionItems"])
    assert not any(c["kind"] == "zone" for c in b["cards"])
    assert "zones" not in inspect.signature(board.monday_board).parameters


def test_card_1_chase_list_is_in_every_supplier_sheet(data):
    """One overdue rule (packweek.days_overdue: PO date passed, not delivered): every shipment
    Monday's card 1 says to chase is in that supplier's chase list and its overdue shipments
    (sheet and call dialog), and that supplier never reads "No action."."""
    import re
    b = board.monday_board(data, "2026-12-11")
    by_id = {s["supplierId"]: s for s in b["suppliers"]}
    text = board.short_text(b["week"]["atRisk"][0], 7, board.to_date("2026-12-18"))
    # No SCO record id anywhere: the shipment is named by its PO's day and value and its carrier.
    hexid = r"(?<![0-9a-f])([0-9a-f]{8})(?![0-9a-f])"
    assert not re.findall(hexid, b["covered"][0]) and not re.findall(hexid, text)
    assert "Chase 2 Dec PO ($3,605) by FedEx, 1 day late." in text
    row = b["week"]["atRisk"][0]
    for c in row["reorder"]["chase"] + [c for c in row["cover"] if c["overdue"]][:1]:
        s = by_id[c["supplierId"]]
        assert c["kind"] != "shipment" or c["shipmentId"] in {x["shipmentId"] for x in s["chase"]}
        assert s["advice"].startswith("Chase"), s["name"]
        if c["kind"] == "shipment":
            d = board.supplier_detail(data, c["supplierId"], "2026-12-11")
            assert c["shipmentId"] in {o["shipmentId"] for o in d["overdueInTransit"]}
    # Card 1's button opens the supplier sheet: its first words name the shipment to chase.
    assert by_id["SUP-0003"]["advice"] == "Chase the FedEx shipment of 440 Candy Canes (12 ct), 1 day overdue. Also 6 other overdue shipments."
    assert not any(c["shipmentId"] or "" for c in by_id["SUP-0004"]["chase"])
    assert all(s["advice"] != "No action." for s in b["suppliers"] if s["overdueInTransit"])


def test_sco_descriptions_read_whole(data):
    """SCO's issue description holds 128 characters: every "Do first" line goes in as whole
    sentences, never cut mid-sentence with an ellipsis; a longer line is kept in full in
    issueData (512 characters), which Packline's Issues page shows."""
    import json
    for asof in ("2026-12-11", "2026-12-14", "2026-12-18"):
        for a in board.monday_board(data, asof)["actionItems"]:
            if not (a["uid"] or "").startswith("DO-"):
                continue
            body = board.action_issue(a)
            d = body["description"]
            assert len(d) <= 128 and not d.endswith("…") and d.endswith("."), d
            assert len(body["issueData"]) <= 512
            step = json.loads(body["issueData"])["nextStep"]
            assert a["nextStep"].startswith(step) and step.endswith("."), step
            if d not in (a["text"], f"{board.LABEL[a['kind']]}: {a['text']}"):
                assert a["text"].startswith(d[:-1]) and json.loads(body["issueData"])["text"] == a["text"]
    card = next(a for a in board.monday_board(data, "2026-12-11")["actionItems"] if a["kind"] == "late")
    assert board.action_issue(card)["description"] == "Late store orders: " + card["text"] == (
        "Late store orders: 82 store orders are past the committed ship date with units still to ship: $4,909.04 unshipped.")


def test_every_overdue_shipment_is_on_the_plan(data, dataset):
    """The plan's overdue line names every supply shipment past its PO date, the date on-time
    counts from too (23 on Fri 11 Dec, as a plain count of the CSV file gives), supplier by supplier, oldest
    first, by PO and carrier; each supplier's count is its scorecard and sheet count, and card
    1's shipment is in Cocoa Ridge's line under the same name."""
    import csv
    import os
    from collections import Counter
    raw = list(csv.DictReader(open(os.path.join(dataset, "supplyShipments.csv"), encoding="utf-8-sig")))
    plain_count = Counter(r["SupplierId"] for r in raw if not r["DeliveryDate"] and r["RequestedDeliveryDate"][:10] < "2026-12-11")
    assert sum(plain_count.values()) == 23
    b = board.monday_board(data, "2026-12-11")
    line = next(a for a in b["actionItems"] if a["kind"] == "chase")
    assert line["text"] == "23 supplier shipments from 6 suppliers are overdue; oldest 9 days (Cocoa Ridge Chocolatiers)."
    assert line["uid"] == "DO-2026-12-11-chase" and line["owner"] == "Purchasing"
    assert {l["supplierId"]: l["count"] for l in line["lines"]} == plain_count
    by_id = {s["supplierId"]: s for s in b["suppliers"]}
    for l in line["lines"]:
        d = board.supplier_detail(data, l["supplierId"], "2026-12-11")["overdueInTransit"]
        assert l["count"] == by_id[l["supplierId"]]["overdueInTransit"] == len(d)
        assert [r["daysLate"] for r in d] == sorted((r["daysLate"] for r in d), reverse=True)
        # scannable: the count and the oldest; the shipments by PO and carrier are on the sheet
        assert l["oldest"] == d[0]["daysLate"] and not any(r["shipmentId"][:8] in l["text"] for r in d)
    cocoa = line["lines"][0]
    assert cocoa["text"] == "Cocoa Ridge Chocolatiers: 7 shipments, oldest 9 days late"
    hollow = next(l for l in line["lines"] if l["supplierId"] == "SUP-0004")
    assert hollow["text"] == "Harvest Hollow Nut Co.: 5 shipments, oldest 6 days late"
    assert line["nextStep"].startswith("Ask each supplier for a new date and tracking number; log it with Call.")


def test_chase_names_po_and_tracking_number():
    """A PO is named as Sam says it on the phone: the supplier's own number when SCO holds one
    (sourceOrderId), else the day it was placed and its value, with its due day when the same
    supplier has two such POs. A shipment adds its carrier and a tracking number when SCO has
    one. No SCO record id (uid) appears."""
    from packline import common
    common.name_pos([
        {"uid": "2f68421d-1b40", "SupplierId": "S1", "orderPlacedDate": "2026-12-02", "OrderValue": "3605.0"},
        {"uid": "5ea8ffee-8bad", "SupplierId": "S1", "orderPlacedDate": "2026-12-03", "OrderValue": "90", "requestedDeliveryDate": "2026-12-14"},
        {"uid": "5ea8ffee-8bae", "SupplierId": "S1", "orderPlacedDate": "2026-12-03", "OrderValue": "90", "requestedDeliveryDate": "2026-12-16"},
        {"uid": "b2bded6f-2", "SupplierId": "S2", "orderPlacedDate": "2026-11-29", "OrderValue": "1230", "sourceOrderId": "PC-1182"},
    ])
    c = {"kind": "shipment", "poId": "2f68421d-1b40", "shipmentId": "d9882c88-e199", "carrier": "FedEx"}
    assert board.ship_ref(c) == "2 Dec PO ($3,605) by FedEx"
    assert board.ship_ref(dict(c, tracking="7790 1234")) == "2 Dec PO ($3,605) by FedEx, tracking 7790 1234"
    assert board.ship_ref({"kind": "po", "poId": "5ea8ffee-8bad"}) == "3 Dec PO ($90, due 14 Dec)"
    assert board.ship_ref({"shipmentId": "b78908ef-1", "poIds": ["b2bded6f-2"], "carrier": "DHL"}) == "PO PC-1182 by DHL"
    assert board.ship_ref({"kind": "po", "poId": "never-read"}) == "a PO"


def test_damp_line_says_where_the_forecast_comes_from(data, weather_payload):
    """Live from the weather service, or the recorded fallback: the damp line says which,
    with the date the weather service issued it: a real forecast for the warehouse, said to be
    shown from Fri 11 Dec, so it never passes for today's. A live one keeps Fri 11 Dec as the
    page's today and says the real date beside it."""
    from packline import weather
    hum = weather.summary(weather.readings(weather_payload))
    texts = {}
    for source in ("nws", "mock", None, "live"):
        h = dict(hum, source=source, issuedAt="2026-12-10T11:05:04+00:00")
        if source == "live":
            h.update(source="nws", realDay=weather.real_day(weather.contest_shift(date(2026, 12, 14))))
        texts[source] = next(a["text"] for a in board.monday_board(data, "2026-12-11", h)["actionItems"] if a["kind"] == "damp")
        if source in ("nws", None):
            assert "real" not in texts[source].lower()
    assert "(live forecast, shown as Fri 11 Dec):" in texts["nws"]
    assert "(real forecast for Mon 14 Dec, shown as Fri 11 Dec):" in texts["live"]
    assert "(real National Weather Service forecast issued Thu 10 Dec, shown from Fri 11 Dec):" in texts["mock"]
    assert "(forecast):" in texts[None]


def test_late_orders_say_what_holds_them_up(data):
    """Each late store order names its basket and the part of it short on the shelf this week
    (bill of materials against stock with more than 21 days left, packweek): 31 of the 82 wait
    on Candy Canes, the only short part; the other 51 have every part on the shelf."""
    b = board.monday_board(data, "2026-12-11")
    late = b["lateSalesOrders"]
    assert (late["count"], late["heldByStock"]) == (82, 31)
    assert all(o["baskets"] for o in late["orders"])
    assert {p["productId"] for o in late["orders"] for p in o["short"]} == {"PART001"}
    line = next(a for a in b["actionItems"] if a["kind"] == "late")
    assert line["nextStep"] == ("Ship the 51 ready orders first. The other 31 wait on "
                                "Candy Canes (12 ct), already on the way. "
                                "Tell those stores: Candy Canes (12 ct) are 94% likely in by Sat 12 Dec, counting every shipment.")
    # The card's face is the first sentence; why is the wait, and what to tell the stores is under Details.
    card = next(c for c in b["cards"] if c["kind"] == "late")
    assert card["nextStep"] == "Ship the 51 ready orders first."
    assert card["why"] == "The other 31 wait on Candy Canes (12 ct), already on the way."
    assert card["details"][0].startswith("Tell those stores: ")


def test_damp_card_has_the_severity_of_its_sco_issue(data, weather_payload):
    """The plan's damp card and the Issues page show one severity for a spell: the one its SCO
    issue gets (zones.spell_issue, from issues.damp_severity). The forecast's estimate alone is
    a watch, one level under High, whatever its peak; only a real reading makes it High."""
    from packline import weather, zones
    hum = weather.summary(weather.readings(weather_payload))
    b = board.monday_board(data, "2026-12-11", hum)
    sp = hum["spells"][0]
    sco = zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"))["severity"]
    card = next(c for c in b["cards"] if c["kind"] == "damp")
    assert sp["peak"] >= 80 and card["severity"] == sco == 2
    # The estimate's card says in one plain line, its why, what it assumes and that a reading
    # replaces it; it is due before the spell starts.
    assert card["why"] == weather.estimate_why() and len(card["details"]) <= board.DETAIL_LINES
    assert card["by"] == "before " + plain.at(sp["start"])


def test_dehumidifier_setting_lowers_only_the_estimate(data, weather_payload):
    """Sam's setting "The chocolate room has a dehumidifier or air conditioning" (off by
    default): the forecast's estimate is then likely too damp, so its spell is one severity
    lower on the card and in SCO, and the card's step and Details ask for a meter reading. A
    spell a meter or sensor measured keeps its severity. The face says "Worst case" as large as
    the number, on or off."""
    from packline import issues, weather, zones
    from packline.common import DEHUMIDIFIER_NOTE, DEHUMIDIFIER_STEP
    assert [issues.damp_severity(p) for p in (94, 70)] == [2, 2]
    assert [issues.damp_severity(p, True) for p in (94, 70)] == [3, 3]
    hum = weather.summary(weather.readings(weather_payload))
    off = next(c for c in board.monday_board(data, "2026-12-11", hum)["cards"] if c["kind"] == "damp")
    on = next(c for c in board.monday_board(data, "2026-12-11", dict(hum, dehumidifier=True))["cards"] if c["kind"] == "damp")
    assert off["figure"]["qualifier"] == on["figure"]["qualifier"] == "Worst case"
    assert off["severity"] == 2 and on["severity"] == 3
    assert on["nextStep"] == DEHUMIDIFIER_STEP and on["why"] == DEHUMIDIFIER_NOTE[0] and on["details"][0] == weather.estimate_line()
    assert off["nextStep"] != DEHUMIDIFIER_STEP and not set(DEHUMIDIFIER_NOTE) & set(off["details"])
    sp = hum["spells"][0]
    forecast = zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"), dehumidifier=True)
    assert forecast["severity"] == 3 and DEHUMIDIFIER_STEP in forecast["issueData"]
    measured = dict(sp, zoneId="CANDY", zoneName="Candy aisle", source="sensor")
    assert zones.spell_issue(measured, dehumidifier=True)["severity"] == zones.spell_issue(measured)["severity"] == 1


def test_readings_beat_the_estimate(data, weather_payload):
    """Three real readings of 72% in the candy aisle, where the estimate said
    about 42%. The card's face is the reading ("Measured"), Details opens with it and with how
    far the estimate ran from it, in one plain line. The readings do not move the forecast's
    figure (a 30-point gap seen at 42% says nothing sure about 94%, and humidity stops at 100%):
    no "correctedPeak" anywhere. The card is rated by the measured value against the threshold
    (72% >= 65%: high); the forecast's SCO issue keeps its own words and its watch severity.
    The generated samples never count."""
    from packline import weather, zones
    hum = weather.summary(weather.readings(weather_payload))
    sp = hum["spells"][0]
    est = [{"time": f"2026-12-11T{h:02d}:00", "inRH": 42} for h in range(7, 12)]
    rows = [{"zoneId": "CANDY", "readingTime": f"2026-12-11 {h:02d}:00", "relativeHumidity": 72, "source": "sensor"} for h in (8, 9, 10)]
    assert zones.from_readings([dict(r, source="sample") for r in rows], est) is None
    fr = zones.from_readings(rows, est)
    assert (fr["top"], fr["measured"], fr["zones"][0]["gap"]) == ("CANDY", 72, 30)
    assert not hasattr(zones, "corrected_peak")
    card = next(c for c in board.monday_board(data, "2026-12-11", dict(hum, fromReadings=fr, dehumidifier=True))["cards"] if c["kind"] == "damp")
    assert card["figure"] == {"qualifier": "Measured", "value": "72%", "label": "in the candy aisle"}
    # The reading leads the face; the why line keeps the forecast spell still ahead, its worst
    # case and its step, and the reading's own line opens the Details.
    assert card["why"].startswith("Ahead ") and "worst case 94%" in card["why"] and "18 °C" in card["why"], card["why"]
    assert card["details"][0] == "Measured: candy aisle 72% at Fri 11 Dec, 10:00 (sensor)."
    assert card["details"][1] == weather.estimate_line() and card["by"] == "now"
    assert "100%" not in " ".join(card["details"] + [card["why"]])
    assert card["severity"] == 1, "72% measured is over the 65% threshold: high, whatever the dehumidifier setting"
    # The forecast's own issue keeps its words and its watch severity: readings never reword it.
    issue = zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"), readings=fr, dehumidifier=True)
    assert issue == zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"), dehumidifier=True)
    assert issue["description"].startswith("Damp air ") and "measured" not in issue["description"]
    data_ = json.loads(issue["issueData"])
    assert issue["severity"] == 3 and "measured" not in data_ and "correctedPeak" not in data_
    # Fewer than 3 hours with both: the reading leads, no gap line.
    one = zones.from_readings(rows[:1], est)
    assert one["zones"][0]["gap"] is None and zones.gap_text(one["zones"][0]) is None


def test_a_damp_reading_moves_the_deadline_to_now(data, weather_payload):
    """With "Measured 72% in the candy aisle" on its face, the damp card still said
    "Do it before Tue 15 Dec, 03:00", the forecast spell's start. A reading at the damp line or
    over is damp now: the card's step and its deadline line say now, and so do the zone's own
    SCO issue and the Weather page's line (all from zones.act_now). A reading
    under the line leaves the forecast spell's start as the deadline."""
    from packline import weather, zones
    hum = weather.summary(weather.readings(weather_payload))
    sp = hum["spells"][0]
    start = plain.at(sp["start"])
    est = [{"time": f"2026-12-11T{h:02d}:00", "inRH": 42} for h in range(7, 12)]
    def card_for(rh):
        rows = [{"zoneId": "CANDY", "readingTime": f"2026-12-11 {h:02d}:00", "relativeHumidity": rh, "source": "sensor"} for h in (8, 9, 10)]
        fr = zones.from_readings(rows, est)
        b = board.monday_board(data, "2026-12-11", dict(hum, fromReadings=fr))
        return fr, next(c for c in b["cards"] if c["kind"] == "damp")
    # Forecast only: before the spell.
    plain_card = next(c for c in board.monday_board(data, "2026-12-11", hum)["cards"] if c["kind"] == "damp")
    assert plain_card["when"].startswith(f"Do it before {start}.") and not plain_card.get("actNow")
    # 72% measured: now, everywhere.
    fr, card = card_for(72)
    now = zones.act_now(fr, weather.DEFAULT_THRESHOLD)
    assert card["figure"]["qualifier"] == "Measured" and card.get("actNow") is True
    assert card["nextStep"] == now["step"] and card["nextStep"].startswith("Now: ")
    assert card["when"].startswith("Do it now: the candy aisle read 72% at Fri 11 Dec, 10:00")
    assert "before" not in card["when"] and start not in card["when"]
    # The candy aisle's own spell issue says now; the forecast's issue keeps "Before" its start.
    mine = dict(zoneId="CANDY", zoneName="Candy aisle", source="sensor", start="2026-12-11T08:00",
                end="2026-12-11T10:00", hours=3, peak=72)
    issue = zones.spell_issue(mine, readings=fr)
    d = json.loads(issue["issueData"])
    assert d["nextStep"].startswith("Now: ") and issue["severity"] == 1 and len(issue["issueData"]) <= 512
    d = json.loads(zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"), readings=fr)["issueData"])
    assert d["nextStep"].startswith(f"Before {start}") and weather.sop_recommendation(d).startswith(f"Option {2 if weather.warm_step(d) else 1} before {start}")
    assert now["text"].startswith("Damp now: the candy aisle read 72%")
    # In the Mon 14 Dec preview, Friday's 72% is three days old: not "now".
    pv = next(c for c in board.monday_board(data, "2026-12-14", dict(hum, fromReadings=fr))["cards"] if c["kind"] == "damp")
    assert not pv.get("actNow") and not pv["nextStep"].startswith("Now: "), pv
    assert zones.act_now(fr, weather.DEFAULT_THRESHOLD, "2026-12-14T07:00") is None
    # Nor does the preview's face lead with it: the forecast's worst case does.
    assert pv["figure"].get("qualifier") == "Worst case" and "72%" not in pv["why"], pv
    # 58% measured (under 65%): the face stays the spell's worst case (a harmless
    # reading hid Tuesday's risk), the reading is the supporting line, the deadline the spell's start.
    fr, card = card_for(58)
    assert zones.act_now(fr, weather.DEFAULT_THRESHOLD) is None and not card.get("actNow")
    assert card["figure"]["qualifier"] == "Worst case" and card["when"].startswith(f"Do it before {start}.")
    assert card["why"].startswith("Measured: candy aisle 58%") and card["severity"] == 2 and card["by"] == f"before {start}"
    d = json.loads(zones.spell_issue(dict(sp, zoneId=zones.ESTIMATE, source="forecast"), readings=fr)["issueData"])
    assert d["nextStep"].startswith(f"Before {start}") and weather.sop_recommendation(d).startswith(f"Option {2 if weather.warm_step(d) else 1} before {start}")


def test_an_open_measured_spell_leads_the_damp_card(data, weather_payload):
    """Readings of 72% in the candy aisle from 03:00 to 06:00 raise a High SCO issue; a meter
    reading of 40% at 07:00 comes after. While that issue is open the Plan's damp card is High,
    its face is the measured 72% and its step is to check the candy cases now, as the issue says.
    Once the issue is closed the card goes back to the forecast."""
    from packline import weather, zones
    hum = weather.summary(weather.readings(weather_payload))
    rows = [{"zoneId": "CANDY", "readingTime": f"2026-12-11 {h:02d}:00", "relativeHumidity": 72, "source": "sensor"} for h in (3, 4, 5, 6)]
    rows.append({"zoneId": "CANDY", "readingTime": "2026-12-11 07:00", "relativeHumidity": 40, "source": "meter"})
    fr = zones.from_readings(rows)
    spell = dict(zoneId="CANDY", zoneName="Candy aisle", source="sensor", start="2026-12-11T03:00",
                 end="2026-12-11T06:00", hours=4, peak=72, state="open", issue="KPI-DAMP-0002")
    def damp(measured):
        b = board.monday_board(data, "2026-12-11", dict(hum, fromReadings=fr, measured=measured))
        return next(c for c in b["cards"] if c["kind"] == "damp")
    card = damp([spell])
    assert card["severity"] == 1 and card["badge"] == "High"
    assert card["figure"] == {"qualifier": "Measured", "value": "72%", "label": "in the candy aisle"}
    assert card["nextStep"] == "Now: check the candy cases in the candy aisle." and card["by"] == "now"
    assert card["details"][0] == "Measured: candy aisle up to 72%, Fri 11 Dec, 03:00-07:00 (its own SCO issue).", card["details"]
    assert card["why"].startswith("Ahead ") and "worst case" in card["why"], card["why"]
    # A reading at the line or over leads as before: its own figure and line.
    fr = zones.from_readings(rows[:4])
    now = damp([spell])
    assert now["details"][0].startswith("Measured: candy aisle 72% at Fri 11 Dec, 06:00") and now["why"].startswith("Ahead "), now
    fr = zones.from_readings(rows)
    closed = damp([dict(spell, issueStatus="closed")])
    assert closed["severity"] == 2 and closed["figure"]["qualifier"] == "Worst case"


def test_severity_rests_on_measured_values_against_the_threshold():
    """A reading at the threshold or over makes the warning high; under it, the forecast's
    estimate rates it, so readings under the limit never raise the alarm by themselves, and
    three moderate readings never push anything to 100%."""
    from packline import zones
    from packline.weather import DEFAULT_THRESHOLD as T
    def fr(rh):
        return {"measured": rh, "top": "CANDY", "zones": []}
    assert zones.damp_level(None, fr(T), T) == 1
    assert zones.damp_level(None, fr(T - 1), T) == 2
    assert zones.damp_level(70, fr(T - 10), T) == 2            # an estimate alone: a watch
    assert zones.damp_level(94, fr(T - 10), T) == 2            # however high: only a reading makes it high
    assert zones.damp_level(94, None, T, dehumidifier=True) == 3   # an unchecked estimate, dehumidifier on
    z = {"name": "Candy aisle", "gap": -12, "paired": 4}
    assert zones.gap_text(z) == "Your candy aisle readings ran 12 points below the estimate (4 hours), so it may be high there."


def test_plan_cards_are_few_short_and_ordered_by_today(data, weather_payload):
    """The plan page shows cards, not every line: what Sam acts on today first, each with a
    one-sentence headline, an owner and one next step, the rest behind a click. The calls and
    the overdue shipments are one card (one round of phone calls); every line is in exactly
    one card, so ticking a card closes exactly its SCO issues."""
    import re
    from packline import weather
    b = board.monday_board(data, "2026-12-11", weather.summary(weather.readings(weather_payload)))
    cards = b["cards"]
    assert [c["kind"] for c in cards] == ["late", "expiring", "pull", "suppliers", "damp"]
    # High first, by the severity each card's SCO issue has (the order a reader sees the badges in).
    assert [c["severity"] for c in cards] == sorted(c["severity"] for c in cards)
    # One headline: the sentence GET /board gives says what the card's face shows.
    for c in cards:
        assert c["kind"] == "damp" or c["figure"]["value"] in c["headline"], (c["figure"], c["headline"])
    assert cards[1]["headline"] == "21,721 units to mark down this week."
    assert sorted(i for c in cards for i in c["members"]) == list(range(len(b["actionItems"])))
    for c in cards:
        assert c["owner"] and c["nextStep"] and len(re.findall(r"[.!?](\s|$)", c["headline"])) == 1, c["headline"]
        assert len(c["headline"].split()) <= 16, c["headline"]
        assert board.split_first(c["nextStep"])[1] == "", c["nextStep"]     # one sentence
    sup = cards[3]
    assert sup["headline"] == "Call 3 suppliers today, Cocoa Ridge Chocolatiers first."
    assert {b["actionItems"][i]["kind"] for i in sup["members"]} == {"call", "chase"}
    assert [l["supplierId"] for l in sup["lines"]] == ["SUP-0003", "SUP-0005", "SUP-0002"]
    assert cards[0]["headline"] == "82 store orders are late."
    assert cards[0]["details"][-1] == "$4,909.04 still to ship; the list is on Orders."
    # Few numbers on a card's face (headline and next step); the rest are under Details.
    for c in cards:
        face = c["headline"] + " " + c["nextStep"]
        assert len(re.findall(r"\d[\d,.]*%?", re.sub(r"\b\d{1,2}:\d\d\b|\(\d+ ct\)", "", face))) <= 4, face


def test_lateness_forecast_from_each_suppliers_own_record(data):
    """forecast.py on the contest data: Golden Oven's last 20 deliveries (by 11 Dec) had 12
    late, by 3.2 days on average: 8 on time and 3 a day late, so a PO due later is 60% likely
    late and 55% likely in a day after its date, the day it is expected; North Pole's had none, so its POs are expected on time. An overdue PO is never
    in for sure: 3 days overdue, it counts as often as Golden Oven's 8 deliveries that were 3
    or more days late got in (late by 3, 3, 3, 3, 5, 5, 5, 6): 4 of 8 that day, 7 by 5 days
    late, all 8 by 6, so it is expected on the first day it is 50% likely."""
    from packline import forecast
    d = board.supplier_detail(data, "SUP-0002", "2026-12-11")
    f = d["forecast"]
    assert (f["deliveries"], f["late"], f["chanceLate"], f["daysWhenLate"]) == (20, 12, 60, 3.2)
    assert f["line"] == "Last 20 deliveries: 12 late (60%), by 3.2 days on average. Expect its 30 open POs about 1 day late."
    po = d["openPOs"][0]
    assert po["forecast"] == {"chanceLate": 60, "daysLate": 1, "arrive": "2026-12-13"} and po["requestedDeliveryDate"] == "2026-12-12"
    assert board.supplier_detail(data, "SUP-0001", "2026-12-11")["forecast"]["line"].endswith("Expect its 28 open POs on time.")
    assert f["record"] == [0] * 8 + [1, 1, 1, 2, 3, 3, 3, 3, 5, 5, 5, 6]
    # Evened out with every supplier's deliveries that were as late (forecast.pool), its own 4 of
    # 8 in today becomes 51% by Sat 12 Dec, the first day it is more likely in than not.
    assert forecast.po_forecast({"requestedDeliveryDate": "2026-12-08", "daysOverdue": 3}, f, "2026-12-11") == {
        "chanceLate": 100, "daysLate": 4, "arrive": "2026-12-12",
        "odds": "3 days overdue: 51% likely by Sat 12 Dec, 100% by Mon 14 Dec."}
    # Later than any of its last 20: not counted on, and no day given.
    assert forecast.po_forecast({"requestedDeliveryDate": "2026-12-01", "daysOverdue": 10}, f, "2026-12-11") == {
        "chanceLate": 100, "daysLate": 10, "arrive": None,
        "odds": "10 days overdue: not counted on, as none of its last 20 deliveries ran this late."}
    assert forecast.supplier_forecast([("2026-12-01", 0)] * 4) is None


def test_plan_card_faces_name_no_sco_record(data, weather_payload):
    """No SCO record id (8 hex digits) on a plan card, face or Details: a PO is named as Sam
    says it on the phone (common.po_name), a tracking number only when SCO has one."""
    import re
    from packline import weather
    b = board.monday_board(data, "2026-12-11", weather.summary(weather.readings(weather_payload)))
    hexid = re.compile(r"(?<![0-9a-f])[0-9a-f]{8}(?![0-9a-f])")
    for c in b["cards"]:
        assert not hexid.search(c["headline"] + " " + c["nextStep"]), c
    assert not any(hexid.search(d) for c in b["cards"] for d in c["details"] + [c["why"] or ""])
    assert any("2 Dec PO ($3,605), due Thu 10 Dec" in (c["why"] or "") for c in b["cards"])


def test_markdown_card_lists_the_options_with_their_units(data):
    """Under Details, the mark-down card lists what Sam can do with these lots, each with its
    units from the data: mark down this week's, a short-dated buyer for the rest, donate the
    last days', write off the expired."""
    opts = stock.markdown_options(board.monday_board(data, "2026-12-11")["expiring"])
    i = opts.index("Options for these lots:")
    assert opts[i + 1:i + 5] == [
        "- Mark down: 21,721 units with 7 days or fewer left, sold locally this week",
        "- Short-dated buyer (outlet, discount grocer): 42,848 units with 8 days or more left",
        "- Donate: the 8,392 of them with 3 days or fewer left, if they will not sell in time",
        "- Write off: the 5,091 expired units (the pull card), and any unsold at expiry"]
    assert 21721 + 42848 == 64569


def test_markdown_card_says_its_rule_and_the_other_setting(data):
    """The mark-down card says, in plain words, the rule it counts by and what the mark-down
    would be under the other basket setting (the first line under Details), so a manager sees
    both numbers without changing a setting; each side's number is the other's headline."""
    off = next(c for c in board.monday_board(data, "2026-12-11")["cards"] if c["kind"] == "expiring")
    on = next(c for c in board.monday_board(data, "2026-12-11", basket_near_dated=True)["cards"] if c["kind"] == "expiring")
    assert "Expire within 21 days: 64,569 units (52.6% of stock), too late for stores." in off["figures"][0]
    assert "Fit no store or basket: 59,586 units (48.5% of stock)." in on["figures"][0]
    assert off["rule"].startswith("64,569 units can't reach stores in time.")
    assert on["rule"].startswith("59,586 units fit no store or basket.")
    assert off["headline"] == on["headline"] == "21,721 units to mark down this week."
    eo = board.monday_board(data, "2026-12-11")["expiring"]
    en = board.monday_board(data, "2026-12-11", basket_near_dated=True)["expiring"]
    assert stock.markdown_value_line(eo["summary"]) == "The whole mark-down: $344,561 at cost, 49.8% of the stock's value."
    assert stock.markdown_value_line(en["summary"]) == "The whole mark-down: $318,734 at cost, 46.1% of the stock's value."
    assert stock.markdown_rule(eo) == ("Rule used: stores take only lots with more than 21 days left, and baskets follow the same rule. "
                           "If baskets may take lots with over 14 days left: 48.5% of stock ($318,734).")
    assert stock.markdown_rule(en) == ("Rule used: stores take only lots with more than 21 days left; baskets may take lots with over "
                          "14 days left. If baskets follow the stores' rule: 52.6% of stock ($344,561).")


def test_board_counts_only_open_calls(data):
    """The server words the supplier card from the calls still open (calls_logged, run by
    Packline.Board once SCO's statuses are read): after Prairie Crunch's call line is closed,
    the board itself says 2, and with every call logged it says so."""
    b = board.monday_board(data, "2026-12-11")
    card = next(c for c in b["cards"] if c["kind"] == "suppliers")
    assert card["headline"] == "Call 3 suppliers today, Cocoa Ridge Chocolatiers first." and card["callsLeft"] == 3
    for a in b["actionItems"]:
        a["status"] = "closed" if a["kind"] == "call" and a["ref"] == "SUP-0005" else "open"
    board.calls_logged(b)
    assert card["headline"] == "Call 2 suppliers today, Cocoa Ridge Chocolatiers first." and card["callsLeft"] == 2
    assert [l["supplierId"] for l in card["lines"]] == ["SUP-0003", "SUP-0002"]
    for a in b["actionItems"]:
        a["status"] = "closed" if a["kind"] == "call" and a["ref"] != "SUP-0002" else "open"
    board.calls_logged(b)
    assert card["headline"] == "Call Golden Oven Bakery today." and card["callsLeft"] == 1
    assert not any(d.startswith("The shipment: ") for d in card["details"])
    for a in b["actionItems"]:
        a["status"] = "closed"
    board.calls_logged(b)
    assert card["headline"] == "Every supplier call is logged." and card["callsLeft"] == 0 and card["lines"] == []


def test_a_call_asks_about_each_po_due_and_each_overdue_shipment(data):
    """Prairie Crunch's call asks about its 11 POs owed by Fri 18 Dec and its 3 shipments past
    their PO date: as many as the card counts. One answer leaves 13 open; the rest on time
    answers them all. A shipment is found by its PO, as its label reads."""
    from packline import suppliers
    b = board.monday_board(data, "2026-12-11")
    for s in (x for x in b["suppliers"] if x.get("callRank")):
        asks = suppliers.supplier_detail(data, s["supplierId"], "2026-12-11")["asks"]
        assert len(asks) == s["openPOsDueSoon"] + s["overdueInTransit"]
    asks = suppliers.supplier_detail(data, "SUP-0005", "2026-12-11")["asks"]
    assert [a["kind"] for a in asks].count("PO") == 11 and [a["kind"] for a in asks].count("shipment") == 3
    po = suppliers.find_ask(asks, "9c2e279b")
    assert po["ref"] == "9c2e279b-358d-4d10-88ce-0f309e8a6ee4"
    ship = suppliers.find_ask(asks, "26af9348")
    assert ship["kind"] == "shipment" and ship["label"] == "29 Nov PO ($1,230) by DHL" and ship["ref"].startswith("ac0411e8")
    assert suppliers.find_ask(asks, "nope") is None and suppliers.find_ask(asks, "") is None
    one = suppliers.call_progress(asks, {po["ref"]: "2026-12-17"})
    assert (one["asked"], one["answered"], len(one["left"])) == (14, 1, 13)
    assert suppliers.still_to_confirm(one).startswith("1 of 14 answered. Still to confirm: 29 Nov PO ($1,230) by DHL; 4 Dec PO ($900) by FedEx; ")
    every = {a["ref"]: suppliers.ON_TIME for a in asks}
    assert suppliers.call_progress(asks, every)["left"] == []
    given = [(po["ref"], "2026-12-17")] + [(a["ref"], suppliers.ON_TIME) for a in asks if a is not po]
    # The three shipments already past their date are still coming, never "on time".
    assert suppliers.answers_note(given, asks) == ("New date Thu 17 Dec for 5 Dec PO ($450), saved in SCO. On time as planned: 10 orders. "
                                                   "Late, still coming, no new date: 29 Nov PO ($1,230) by DHL, 4 Dec PO ($900) by FedEx, 7 Dec PO ($2,115) by DHL.")
    assert [a["late"] for a in asks][:3] == [True, True, True]


def test_the_second_call_leaves_no_stale_still_to_confirm(data):
    """README step 4: one date, then "All others on time". After the second call every
    order has an answer, so the line's next step reads 14 of 14 and names nothing left: the
    closed issue does not keep the first call's "1 of 14 answered. Still to confirm" list."""
    from packline import suppliers
    asks = suppliers.supplier_detail(data, "SUP-0005", "2026-12-11")["asks"]
    po = suppliers.find_ask(asks, "9c2e279b")
    answers = {po["ref"]: "2026-12-17"}
    assert suppliers.call_progress(asks, answers)["answered"] == 1
    answers.update({a["ref"]: suppliers.ON_TIME for a in asks if a["ref"] not in answers})
    done = suppliers.call_progress(asks, answers)
    assert (done["answered"], done["left"]) == (14, [])
    step = suppliers.all_answered(done)
    assert step == "14 of 14 answered: nothing left to confirm."
    assert "Still to confirm" not in step and "1 of 14" not in step


def test_each_card_face_is_one_number_and_a_few_words(data):
    """Each plan card's face is one number and a short label (figure); the sentence, its cause
    and the counts behind it are under Details. The supplier card's figure follows the calls
    still open, as its headline does."""
    b = board.monday_board(data, "2026-12-11")
    faces = {c["kind"]: c["figure"] for c in b["cards"]}
    assert faces["late"] == {"value": "82", "label": "store orders late"}
    assert faces["pull"] == {"value": "5,091", "label": "expired units to pull"}
    assert faces["suppliers"] == {"value": "3", "label": "suppliers to call, Cocoa Ridge Chocolatiers first"}
    assert faces["expiring"] == {"value": "21,721", "label": "units to mark down this week"}
    for f in faces.values():
        assert len(f["label"].split()) <= 9, f
    card = next(c for c in b["cards"] if c["kind"] == "suppliers")
    for a in b["actionItems"]:
        if a["kind"] == "call" and a["ref"] == card["calls"][0]["supplierId"]:
            a["status"] = "closed"
    board.calls_logged(b)
    assert card["figure"]["value"] == "2" and card["figure"]["label"].startswith("suppliers to call, ")


def test_cards_show_who_when_why_and_three_detail_lines_at_most(data):
    """Dense cards. Each card shows its number and action, who does it and by
    when, one line of why; Details holds board.DETAIL_LINES lines at most, and the rest stays
    on the page the card's button opens. No card carries the old "brief" or "more" lists."""
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    for c in b["cards"]:
        assert c["by"] and c["owner"] and c["nextStep"], c["kind"]
        assert len(c["details"]) <= board.DETAIL_LINES and c["why"] not in c["details"], c["kind"]
        assert "brief" not in c and "more" not in c, c["kind"]
        assert not c["why"] or len(c["why"].split()) <= 18, c["why"]
    card = next(c for c in b["cards"] if c["kind"] == "expiring")
    assert card["details"][-1].endswith("a manager signs off.")

def test_card_severity_and_badges_follow_their_sco_kpis(data):
    """82 late store orders, past SCO's LateStoreOrders warning of 50, showed no
    badge. Each card with an SCO KPI takes its KPI's level (High at warning, Watch at
    watching); the thresholds are the KPIs' own (kpi/*.json)."""
    import json
    from packline.common import KPI_THRESHOLDS, kpi_level
    for name, (watch, warn, up) in KPI_THRESHOLDS.items():
        k = json.load(open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "kpi", name + ".json")))
        assert (k["watchingThreshold"], k["warningThreshold"]) == (watch, warn), name
    assert [kpi_level("LateStoreOrders", v) for v in (82, 50, 20, 19)] == [1, 1, 2, 3]
    assert [kpi_level("SupplierOTIF", v) for v in (79.9, 81.0, 95)] == [1, 2, 3]
    cards = {c["kind"]: c for c in board.monday_board(data, "2026-12-11")["cards"]}
    assert (cards["late"]["severity"], cards["late"]["badge"], cards["late"]["kpi"]) == (1, "High", "LateStoreOrders")
    assert (cards["expiring"]["severity"], cards["expiring"]["badge"]) == (1, "High")
    assert (cards["suppliers"]["severity"], cards["suppliers"]["badge"], cards["suppliers"]["kpi"]) == (2, "Watch", "SupplierOTIF")
    assert cards["pull"]["badge"] == "Watch", "every card says how urgent it is"


def test_this_weeks_markdown_by_type_adds_up(data):
    """The by-type line on the mark-down card sums to this week's units (21,721)."""
    from packline import lots, stock
    m = lots.markdown_order(data["productInventory"], data["products"], data["purchaseOrderLines"], "2026-12-11")
    line = stock.by_type(m, data["products"], top=10)
    nums = [int(x.replace(",", "")) for x in __import__("re").findall(r"\d[\d,]*", line)]
    assert sum(nums) == 21721 and line.startswith("By type: snacks 8,162, cookies 5,290")


def test_the_supplier_cards_why_line_names_the_due_date_once(data):
    """The Mon 14 Dec preview read "Owed: 8 Dec PO ($4,132), due Sat 12 Dec, due Sat
    12 Dec." The why line is built from the PO and its date, not cut out of a sentence."""
    from packline import board as b_
    for asof in ("2026-12-11", "2026-12-14"):
        card = next(c for c in b_.monday_board(data, asof)["cards"] if c["kind"] in ("suppliers", "chase"))
        assert card["why"].count(", due ") <= 1, card["why"]

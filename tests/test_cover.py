from packline import board, cover

F = {"A": {"chanceLate": 60, "daysWhenLate": 3.2}, "B": {"chanceLate": 15, "daysWhenLate": 4.3},
     "C": {"chanceLate": 0, "daysWhenLate": 0.0}}


def _row(gap):
    return {"productId": "X", "gap": gap}


def test_two_arrivals_due_today():
    """430 from A (60% late) and 210 from B (15% late), both due today, for a gap of 104:
    either one covers it, so the chance is 1 - 0.6 x 0.15 = 91%."""
    supply = [{"kind": "shipment", "shipmentId": "s1", "poId": "p1", "supplierId": "A", "date": "2026-12-11", "quantity": 430, "overdue": False},
              {"kind": "shipment", "shipmentId": "s2", "poId": "p2", "supplierId": "B", "date": "2026-12-11", "quantity": 210, "overdue": False}]
    p = cover.plan(_row(104), supply, F, {}, {}, "2026-12-11", "2026-12-18")
    assert (p["inBy"], p["chance"], p["order"], p["countOn"]) == ("2026-12-11", 91, 0, 104)
    # Each is in for sure once its usual days late have passed: B by 15 Dec.
    assert p["chanceByEnd"] == 100


def test_order_what_cannot_be_counted_on():
    """By Tue 15 Dec nothing arrives (A's 50 are due on the 17th), so all 80 are ordered, from
    the supplier most likely to deliver by then: C (0% late, 4 days, in by the 15th for sure),
    not A, which is faster (2 days) but late 60% of the time, by 3 days."""
    supply = [{"kind": "po", "poId": "p1", "supplierId": "A", "date": "2026-12-17", "quantity": 50, "overdue": False}]
    sources = {("X", "A"): {"delivered": 9, "onTime": 4, "leadDays": 2},
               ("X", "C"): {"delivered": 6, "onTime": 6, "leadDays": 4},
               ("X", "B"): {"delivered": 2, "onTime": 2, "leadDays": 1}}
    p = cover.plan(_row(80), supply, F, sources, {"C": "Cee"}, "2026-12-11", "2026-12-15")
    assert (p["inBy"], p["countOn"], p["order"]) == (None, 0, 80)
    assert (p["supplier"]["supplierId"], p["supplier"]["arrives"], p["supplier"]["chanceByEnd"]) == ("C", "2026-12-15", 100)
    assert cover.text(p) == "only 0 are 90% likely by Tue 15 Dec: order 80 from Cee (0% late, about 4 days)"


def test_an_overdue_arrival_counts_from_its_forecast_date():
    """2 days overdue, its supplier usually 4 days late: expected 2 days from now."""
    r = {"date": "2026-12-09", "overdue": True, "daysOverdue": 2}
    assert [(d.isoformat(), c) for d, c in cover.arrival_chances(r, {"chanceLate": 25, "daysWhenLate": 4.0},
                                                                   cover.to_date("2026-12-11"))] == [("2026-12-13", 1.0)]


def test_a_bom_alternate_with_stock_comes_first():
    bom = [{"productId": "B1", "itemId": "Y", "isAlternate": "1", "substituteFor": "X"},
           {"productId": "B1", "itemId": "Z", "isAlternate": "0", "substituteFor": ""}]
    p = cover.plan(_row(30), [], F, {}, {}, "2026-12-11", "2026-12-18", bom, {"Y": 12})
    assert p["substitutes"] == [{"productId": "Y", "units": 12}]
    assert cover.text(p).startswith("use 12 of Y (BOM alternate); ")


def test_candy_canes_on_real_data(data):
    """The contest data has no BOM alternate. The 104 Candy Canes short are 91% sure to be in
    on 11 Dec (Golden Oven's 430 and Harvest Hollow's 210 are due that day): no extra order,
    and the plan tells the stores waiting on them that day."""
    b = board.monday_board(data, "2026-12-11")
    p = {r["productId"]: r for r in b["week"]["atRisk"]}["PART001"]["coverPlan"]
    assert (p["gap"], p["substitutes"], p["inBy"], p["chance"], p["order"]) == (104, [], "2026-12-11", 91, 0)
    assert p["supplier"]["name"] == "North Pole Confections"
    late = next(c for c in b["cards"] if c["kind"] == "late")
    assert late["details"][0] == "Tell those stores: Candy Canes (12 ct) are 91% likely in today, Fri 11 Dec."


def test_a_date_from_a_call_replaces_the_po_date():
    """The supplier said Wed 16 Dec on the call (saved in SCO as the PO's committed date):
    the PO counts from then, not from its requested date of 12 Dec."""
    supply = [{"kind": "po", "poId": "p1", "supplierId": "C", "date": "2026-12-12", "quantity": 50,
               "overdue": False, "promised": "2026-12-16"}]
    p = cover.plan(_row(40), supply, F, {}, {}, "2026-12-11", "2026-12-18")
    assert (p["arrivals"][0]["date"], p["inBy"]) == ("2026-12-16", "2026-12-16")


def test_cards_and_table_give_one_date(data):
    """One rule, one date: the late-orders card, the "Covered this week" line and the "Short
    on the shelf" table all say when the Candy Canes are likely in with the same phrase
    (cover.when), and the table no longer counts from the end of the week."""
    import os
    b = board.monday_board(data, "2026-12-11")
    r = {x["productId"]: x for x in b["week"]["short"]}["PART001"]
    when = r["when"]
    assert when == "91% likely in today, Fri 11 Dec"
    late = next(c for c in b["cards"] if c["kind"] == "late")
    assert when in late["details"][0]
    assert when in b["covered"][0] and when in r["coverText"]
    # The table's "When it is in" cell shows the row's when (the same phrase as the cards), and
    # the late deliveries to chase have their own column, so "in today" never sits beside "overdue".
    ui = open(os.path.join(os.path.dirname(__file__), "..", "src", "ui", "src", "pages", "monday.tsx"),
              encoding="utf-8").read()
    assert "{r.when ??" in ui and "Late deliveries to chase" in ui and "day\")} overdue" not in ui
    every = " ".join([late["details"][0], b["covered"][0], r["coverText"]])
    assert "Fri 18 Dec" not in every and "sure" not in every

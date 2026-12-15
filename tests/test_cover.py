from packline import board, cover

# Each supplier's last 20 deliveries, days late (forecast.supplier_forecast's "record").
F = {"A": {"chanceLate": 60, "daysWhenLate": 3.2, "record": [0] * 8 + [1, 1, 1, 2, 3, 3, 3, 3, 5, 5, 5, 6]},
     "B": {"chanceLate": 15, "daysWhenLate": 4.3, "record": [0] * 17 + [3, 4, 6]},
     "C": {"chanceLate": 0, "daysWhenLate": 0.0, "record": [0] * 20}}


def _row(gap):
    return {"productId": "X", "gap": gap}


def test_two_arrivals_due_today():
    """430 from A (60% late) and 210 from B (15% late), both due today, for a gap of 104:
    either one covers it, so the chance is 1 - 0.6 x 0.15 = 91%."""
    supply = [{"kind": "shipment", "shipmentId": "s1", "poId": "p1", "supplierId": "A", "date": "2026-12-11", "quantity": 430, "overdue": False},
              {"kind": "shipment", "shipmentId": "s2", "poId": "p2", "supplierId": "B", "date": "2026-12-11", "quantity": 210, "overdue": False}]
    p = cover.plan(_row(104), supply, F, {}, {}, "2026-12-11", "2026-12-18")
    assert (p["inBy"], p["chance"], p["order"], p["countOn"]) == ("2026-12-11", 91, 0, 104)
    # Each is in for sure once its latest delivery's days late have passed: both by 17 Dec.
    assert p["chanceByEnd"] == 100


def test_an_arrival_counts_as_its_suppliers_lateness_record():
    """Not due yet, an arrival is in by its date + k days as often as its supplier's last 20
    deliveries were k days late or less: A's 20 were 8 on time, 3 a day late, 1 two days late,
    4 three days late, 3 five and 1 six, so one due Mon 14 Dec is 40% likely that day, 55% a
    day later, 60% two days later and 100% six days later."""
    got = [(d.isoformat(), c) for d, c in cover.arrival_chances({"date": "2026-12-14"}, F["A"], cover.to_date("2026-12-11"))]
    assert got == [("2026-12-14", 0.4), ("2026-12-15", 0.55), ("2026-12-16", 0.6), ("2026-12-17", 0.8),
                   ("2026-12-19", 0.95), ("2026-12-20", 1.0)]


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


def test_an_overdue_arrival_is_never_certain():
    """2 days overdue. Of the supplier's last 20 deliveries, 5 were late: by 2, 2, 4, 6 and 6
    days. All 5 were 2 or more days late, so this one counts as often as they got in: 2 of 5
    on day 2 (today), 3 of 5 by day 4, 5 of 5 by day 6. Never 1.0 at once."""
    f = {"deliveries": 20, "chanceLate": 25, "daysWhenLate": 4.0, "record": [0] * 15 + [2, 2, 4, 6, 6]}
    r = {"date": "2026-12-09", "overdue": True, "daysOverdue": 2}
    got = [(d.isoformat(), c) for d, c in cover.arrival_chances(r, f, cover.to_date("2026-12-11"))]
    assert got == [("2026-12-11", 0.4), ("2026-12-13", 0.6), ("2026-12-15", 1.0)]
    # 7 days overdue: none of the 20 was that late, so it is not counted on at all.
    assert cover.arrival_chances(dict(r, daysOverdue=7), f, cover.to_date("2026-12-11")) == []


def test_an_overdue_arrival_lowers_the_chance():
    """A gap of 100 that only one shipment covers: on time it would count as its supplier's
    record says; 2 days overdue it counts only as often as that supplier's deliveries that
    were 2 or more days late got in, so the chance today is 40%, not certain."""
    f = {"Z": {"deliveries": 20, "chanceLate": 25, "daysWhenLate": 4.0, "record": [0] * 15 + [2, 2, 4, 6, 6]}}
    supply = [{"kind": "shipment", "shipmentId": "s1", "poId": "p1", "supplierId": "Z", "date": "2026-12-09",
               "quantity": 150, "overdue": True, "daysOverdue": 2}]
    p = cover.plan(_row(100), supply, f, {}, {"Z": "Zed"}, "2026-12-11", "2026-12-18")
    assert (p["inBy"], p["chance"], p["chanceByEnd"]) == ("2026-12-15", 100, 100)
    a = p["arrivals"][0]
    assert (a["chance"], a["daysOverdue"]) == (40, 2)
    # One sentence that says what the counts are: past deliveries of the supplier, not open orders.
    assert a["odds"] == ("2 days overdue: 40% likely in today, 100% by Tue 15 Dec. Counted from the 5 of the "
                         "supplier's last 20 deliveries that were 2 days late or more. Fewer than 8 cases, so it is a rough guess.")
    assert cover.basis(p) == ["That 100% is for all the shipments on the way together; each counts by how late its supplier's last 20 deliveries were:",
                              "- 150 from Zed (PO p1), 2 days overdue: this shipment alone is 40% likely in today (rough: 2 of 5 past late deliveries)"]
    # The chance by day is a small table under Details: "2 of 5" counts those past deliveries.
    assert cover.odds_tables(p) == [{"label": "150 from Zed (PO p1), 2 days overdue",
                                     "basis": "Counted from the 5 of the supplier's last 20 deliveries that were 2 days late or more. Fewer than 8 cases, so it is a rough guess.",
                                     "rows": [{"day": "2026-12-11", "pct": 40, "came": 2, "of": 5},
                                              {"day": "2026-12-13", "pct": 60, "came": 3, "of": 5},
                                              {"day": "2026-12-15", "pct": 100, "came": 5, "of": 5}]}]


def test_a_bom_alternate_with_stock_comes_first():
    bom = [{"productId": "B1", "itemId": "Y", "isAlternate": "1", "substituteFor": "X"},
           {"productId": "B1", "itemId": "Z", "isAlternate": "0", "substituteFor": ""}]
    p = cover.plan(_row(30), [], F, {}, {}, "2026-12-11", "2026-12-18", bom, {"Y": 12})
    assert p["substitutes"] == [{"productId": "Y", "units": 12}]
    assert cover.text(p).startswith("use 12 of Y (BOM alternate); ")


def test_candy_canes_on_real_data(data):
    """The contest data has no BOM alternate. The 104 Candy Canes short: Harvest Hollow's 210
    is due today (85% on time) and Golden Oven's 430 tomorrow (40%); Cocoa Ridge's 440, 1 day
    past its PO date of Thu 10 Dec, counts only as its own record allows: of its last 20
    deliveries, 5 were 1 day late or more (by 2, 2, 4, 6, 6), so 2 of 5 by Sat 12 Dec. Today
    only Harvest Hollow can come: 85%, under 90. By Sat 12 Dec the gap stays open only if all
    three fail: 0.15 x 0.6 x 0.6 = 5.4%, so 94%. No extra order; the stores are told Sat 12
    Dec, and the card says what that counts as a short list; the supplier sheet has the full words."""
    b = board.monday_board(data, "2026-12-11")
    p = {r["productId"]: r for r in b["week"]["atRisk"]}["PART001"]["coverPlan"]
    assert (p["gap"], p["substitutes"], p["inBy"], p["chance"], p["order"]) == (104, [], "2026-12-12", 94, 0)
    assert p["supplier"]["name"] == "North Pole Confections"
    cocoa = next(a for a in p["arrivals"] if a["ref"].startswith("d9882c88"))
    assert (cocoa["chance"], cocoa["expected"], cocoa["daysOverdue"]) == (40, "2026-12-12", 1)
    late = next(c for c in b["cards"] if c["kind"] == "late")
    assert late["details"][0] == "The other 31 wait on Candy Canes (12 ct), which are on the way: no extra order."
    assert late["details"][1] == "Tell those stores: Candy Canes (12 ct) are 94% likely in by Sat 12 Dec, counting every shipment."
    assert late["details"][2:6] == [
        "That 94% is for all the shipments on the way together; each counts by how late its supplier's last 20 deliveries were:",
        "- 210 from Harvest Hollow Nut Co., due today",
        "- 430 from Golden Oven Bakery, due Sat 12 Dec",
        "- 440 from Cocoa Ridge Chocolatiers (PO 2f68421d), 1 day overdue: this shipment alone is 40% likely by Sat 12 Dec (rough: 2 of 5 past late deliveries)"]
    assert late["oddsTables"][0]["rows"][0] == {"day": "2026-12-12", "pct": 40, "came": 2, "of": 5}
    # The supplier sheet says the same of the same shipment.
    sheet = board.supplier_detail(data, "SUP-0003", "2026-12-11")["overdueInTransit"]
    assert next(t for t in sheet if t["shipmentId"].startswith("d9882c88"))["odds"] == cocoa["odds"]
    assert cocoa["odds"] == ("1 day overdue: 40% likely by Sat 12 Dec, 100% by Wed 16 Dec. Counted from the 5 of "
                             "the supplier's last 20 deliveries that were 1 day late or more. Fewer than 8 cases, so it is a rough guess.")


def test_a_chance_from_few_cases_says_its_count_and_rough():
    """A chance from fewer than 8 past cases says its count beside it and that it is rough; from
    8 or more, the count alone. (The counts stay the sheet's: no smoothing.)"""
    from packline import forecast
    few = forecast.overdue_odds({"deliveries": 20, "record": [0] * 15 + [1, 1, 3, 5, 5]}, 1, "2026-12-11")
    assert few["short"] == "40% likely in today (rough: 2 of 5 past late deliveries)" and few["rough"]
    many = forecast.overdue_odds({"deliveries": 20, "record": [0] * 10 + [1] * 6 + [3, 3, 5, 5]}, 1, "2026-12-11")
    assert many["short"] == "60% likely in today (6 of 10 past late deliveries)" and not many["rough"]
    assert "rough" not in many["basis"]


def test_no_details_line_lists_three_chances(data):
    """A card's Details never list chances by date in one line: that is the small table
    (oddsTables), so each line holds at most two percentages."""
    import re
    b = board.monday_board(data, "2026-12-11")
    for c in b["cards"]:
        for line in c["details"]:
            assert len(re.findall(r"\d+%", line)) <= 2, line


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
    assert when == "94% likely in by Sat 12 Dec"
    late = next(c for c in b["cards"] if c["kind"] == "late")
    assert when in late["details"][1]
    assert when in b["covered"][0] and when in r["coverText"]
    # The table's "When it is in" cell shows the row's when (the same phrase as the cards), and
    # the late deliveries to chase have their own column, so "in today" never sits beside "overdue".
    ui = open(os.path.join(os.path.dirname(__file__), "..", "src", "ui", "src", "pages", "monday.tsx"),
              encoding="utf-8").read()
    assert "{r.when ??" in ui and "Late deliveries to chase" in ui and "day\")} overdue" not in ui
    every = " ".join([late["details"][1], b["covered"][0], r["coverText"]])
    assert "Fri 18 Dec" not in every and "sure" not in every

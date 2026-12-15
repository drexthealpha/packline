from packline import lots

ASOF = "2026-12-11"


def test_dates_and_state_of_a_lot():
    lot = lots.lot_view({"uid": "a", "ProductId": "X", "Quantity": "5",
                         "expirationDate": "2027-01-05 10:00:00"}, ASOF)
    assert lot["removalDate"] == "2026-12-15" and lot["alertDate"] == "2026-12-06"
    assert lot["lastShipDate"] == "2026-12-14"
    assert lot["state"] == "alert" and lot["daysLeft"] == 25


def test_states_cover_the_boundaries():
    def st(exp, qty="5"):
        return lots.lot_view({"uid": "a", "ProductId": "X", "Quantity": qty, "expirationDate": exp}, ASOF)["state"]
    assert st("2026-12-11") == "expired"
    assert st("2027-01-01") == "remove"      # day 21: cannot ship
    assert st("2027-01-02") == "alert"       # day 22: ship, first
    assert st("2027-01-10") == "alert"       # day 30
    assert st("2027-01-11") == "good"        # day 31
    assert st("2027-06-01", qty="0") == "empty"


def test_part004_next_lot(data):
    res = lots.next_lot(data["productInventory"], "PART004", ASOF)
    assert res["lot"]["expirationDate"] == "2027-01-04" and res["lot"]["quantity"] == 93
    assert [s["reason"] for s in res["skipped"]].count("expires within 21 days") == 4


def test_a_null_lot_always_says_why(data):
    """GET /lots/next never answers "lot": null without a reason: no stock rows, or the
    skipped lots counted by why. A found lot carries no reason."""
    assert "reason" not in lots.next_answer(data["productInventory"], "PART004", ASOF)
    none = lots.next_answer([], "PART999", ASOF)
    assert none["lot"] is None and none["reason"] == "No stock of PART999 on hand."
    rows = [{"uid": "a", "ProductId": "X", "Quantity": "5", "expirationDate": "2026-12-01"},
            {"uid": "b", "ProductId": "X", "Quantity": "5", "expirationDate": "2026-12-20"},
            {"uid": "c", "ProductId": "X", "Quantity": "5", "expirationDate": "2026-12-24"}]
    res = lots.next_answer(rows, "X", ASOF)
    assert res["lot"] is None and len(res["skipped"]) == 3
    assert res["reason"] == "No lot can ship: 1 expired, 2 expire within 21 days."


def test_same_day_lots_go_by_time(data):
    res = lots.next_lot(data["productInventory"], "PART006", ASOF)
    assert res["lot"]["expiresAt"] == "2027-01-10 12:46:00"   # before the 12:48 lot


def test_pick_plan_splits_across_lots_first_expiry_first(data):
    plan = lots.pick_plan(data["productInventory"], "PART004", 150, ASOF)
    dates = [p["expirationDate"] for p in plan["picks"]]
    assert dates == sorted(dates) and dates[0] == "2027-01-04"
    assert plan["picks"][0]["take"] == 93 and plan["picked"] == 150 and plan["shortfall"] == 0


def test_pick_plan_reports_shortfall(data):
    have = lots.available(data["productInventory"], "PART001", ASOF)
    plan = lots.pick_plan(data["productInventory"], "PART001", have + 25, ASOF)
    assert plan["shortfall"] == 25 and plan["picked"] == have


def test_bands_add_up_to_stock_on_hand(data):
    bands = lots.expiry_bands(data["productInventory"], ASOF)
    total = sum(float(r["Quantity"]) for r in data["productInventory"] if float(r["Quantity"]) > 0)
    assert sum(b["units"] for b in bands) == total
    assert bands[0] == {"band": "expired", "units": 5091.0}


def test_write_off_lists_expired_lots(data):
    out = lots.write_off(data["productInventory"], data["products"], ASOF)
    assert len(out) == 8 and sum(l["quantity"] for l in out) == 5091
    assert all(l["state"] == "expired" for l in out)


def test_reached_alert_only_shippable_lots(data):
    out = lots.reached_alert(data["productInventory"], ASOF)
    assert out and all(22 <= l["daysLeft"] <= 30 for l in out)


def test_markdown_order_values_and_ranks_the_expiring_lots(data):
    """The 54 lots SCO's KPI raises an issue for (expiring within 21 days, not expired), with a
    value at cost (units x PO line value / quantity) and soonest expiry first, then value."""
    m = lots.markdown_order(data["productInventory"], data["products"], data["purchaseOrderLines"], "2026-12-11")
    assert len(m) == 54 and sum(l["quantity"] for l in m) == 64569
    assert round(sum(l["value"] for l in m)) == 344561
    keys = [(l["expirationDate"], -l["value"]) for l in m]
    assert keys == sorted(keys) and [l["rank"] for l in m] == list(range(1, 55))
    first = m[0]
    assert first["name"].startswith("Cranberry Granola Bars") and first["value"] == 2190 * 3.5


def test_expiring_card_is_one_line_with_a_value(data):
    """The card is one short line with the mark-down's share of stock. Stores take a lot only
    with more than 21 days left (as lots/next and the pick plan) and baskets go to stores too,
    so by default they follow the same rule and take none of it: the card's units are the KPI's
    64,569. The setting basketNearDated lets this week's baskets (packed and shipped within 7
    days) take lots with more than 14 days left first: 4,983 units, and the card says so."""
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    line = [a for a in b["actionItems"] if a["kind"] == "expiring"][0]
    card = line["text"]
    # This week's job first (the lots with 7 days or fewer left), the whole as context.
    assert card == ("64,569 units (52.6% of stock) can't reach stores in time; "
                    "mark down the 21,721 that expire by Fri 18 Dec.")
    assert len(card) <= 128 and "lot " not in card
    assert "Baskets go to stores too, so they follow the same rule." in line["nextStep"]
    assert "this week's 1,044 baskets use 4,983 of these units ($25,827)" in line["nextStep"]
    assert b["shipRule"]["basketNearDated"] is False and b["expiring"]["baskets"]["units"] == 0
    near = board.monday_board(data, "2026-12-11", basket_near_dated=True)
    nline = [a for a in near["actionItems"] if a["kind"] == "expiring"][0]
    assert nline["text"] == ("59,586 units (48.5% of stock) fit no store or basket; "
                             "mark down the 21,721 that expire by Fri 18 Dec. Pack 4,983 into baskets first.")
    assert nline["nextStep"].startswith("First pack 4,983 into this week's 1,044 baskets")
    assert "Setting on: baskets ship within 7 days, so lots with over 14 days left go in" in nline["nextStep"]
    b = near
    e = b["expiring"]
    assert e["unitsExpiring"] == 64569 and e["valueExpiring"] == 344561.0
    assert e["baskets"]["units"] + e["baskets"]["markdownUnits"] == e["unitsExpiring"]
    # The pick plan's rule is the same: a lot with 21 days left is skipped.
    assert lots.pick_plan(data["productInventory"], "PART004", 1000, "2026-12-11")["picked"] == 233


def test_baskets_take_near_dated_stock_before_the_mark_down(data):
    """markdown.basket_use, checked by hand on the contest data: this week (Fri 11 to Thu 17
    Dec) the baskets are the larger of open store orders due and the demand plan's share
    (PROD001: 120 x 3/7 + 60 x 4/7 = 85.7, so 86 baskets; orders due: 37). Their parts take
    lots with 15 to 21 days left, soonest expiry first: 4,983 units ($25,827 at cost) of 11
    parts; 59,586 units ($318,734) are left to mark down. A part with no such lot (PART008,
    every near-dated lot 13 days or fewer) takes none."""
    from packline import markdown
    md = lots.markdown_order(data["productInventory"], data["products"], data["purchaseOrderLines"], ASOF)
    b = markdown.basket_use(data, md, ASOF)
    assert b["baskets"]["PROD001"] == {"orders": 37.0, "plan": 86, "baskets": 86}
    assert b["basketCount"] == 1044 and b["minDays"] == 14
    assert (b["units"], b["value"]) == (4983.0, 25827.0)
    assert (b["markdownUnits"], b["markdownValue"]) == (59586.0, 318734.0)
    parts = {p["productId"]: p["units"] for p in b["parts"]}
    assert len(parts) == 11 and "PART008" not in parts and parts["PART004"] == 70
    assert all(l["daysLeft"] > 14 for l in md if l["lotId"] in b["lots"])
    assert all(n <= next(l["quantity"] for l in md if l["lotId"] == lid) for lid, n in b["lots"].items())


def test_last_day_to_ship_is_the_last_day_next_lot_offers_the_lot(data):
    """One definition (lots.ship_dates): on a lot's last day to ship lots/next does not skip
    it, and on the day after it does, for every lot with stock and an expiry."""
    from datetime import timedelta
    from packline.dates import to_date
    inv = data["productInventory"]
    n = 0
    for row in inv:
        lot = lots.lot_view(row, ASOF)
        if lot["state"] == "empty" or not lot["expirationDate"]:
            continue
        last = to_date(lot["lastShipDate"])
        assert lot["lastShipDate"] == (to_date(lot["removalDate"]) - timedelta(days=1)).isoformat()
        on_last = lots.next_lot(inv, lot["productId"], last)
        assert lot["lotId"] not in {s["lotId"] for s in on_last["skipped"]}, lot["lotId"]
        assert on_last["lot"] is not None
        after = lots.next_lot(inv, lot["productId"], last + timedelta(days=1))
        assert lot["lotId"] in {s["lotId"] for s in after["skipped"]}, lot["lotId"]
        n += 1
    assert n > 100


def test_gingerbread_lot_ships_until_sunday(data):
    """The Lots page's 'ships until' date for lot 7c6c1fec is the last day lots/next offers it."""
    inv = data["productInventory"]
    lot = next(lots.lot_view(r, ASOF) for r in inv if str(lots._get(r, "uid")).startswith("7c6c1fec"))
    assert lot["lastShipDate"] == "2026-12-13"
    assert lots.next_lot(inv, "PART004", "2026-12-13")["lot"]["lotId"] == lot["lotId"]
    assert lot["lotId"] in {s["lotId"] for s in lots.next_lot(inv, "PART004", "2026-12-14")["skipped"]}


def test_ship_rule_setting_moves_every_count(data):
    """Task 2's 21-day boundary is a setting (day21Ships, the organisers have not answered).
    Default: a lot with exactly 21 days left is skipped. The other reading lets it ship, and
    then the next lot, the pick plan, the mark-down count and the shelf numbers all move."""
    from packline import board
    assert lots.window_for(False) == 21 and lots.window_for(True) == 20
    assert "exactly 21 days left is skipped" in lots.rule_text(21)
    assert "exactly 21 days left still ships" in lots.rule_text(20)
    inv = data["productInventory"]
    assert lots.next_lot(inv, "PART004", ASOF, lots.window_for(True))["lot"]["expirationDate"] == "2027-01-01"
    strict, loose = board.monday_board(data, ASOF), board.monday_board(data, ASOF, window=20)
    assert strict["shipRule"] == {"windowDays": 21, "day21Ships": False, "basketNearDated": False,
                                  "text": lots.rule_text(21)}
    assert loose["shipRule"]["day21Ships"] is True
    day21 = sum(float(r["Quantity"]) for r in inv if float(r["Quantity"]) > 0
                and (lots.lot_view(r, ASOF)["daysLeft"] or 0) == 21)
    assert day21 > 0
    assert strict["expiring"]["unitsExpiring"] - loose["expiring"]["unitsExpiring"] == day21
    assert len(loose["expiring"]["markdown"]) < len(strict["expiring"]["markdown"])
    p4 = lambda b: next(p for p in b["nextLots"] if p["productId"] == "PART004")["lot"]["expirationDate"]
    assert (p4(strict), p4(loose)) == ("2027-01-04", "2027-01-01")

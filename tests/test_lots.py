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
    """The card is one short line; the lots in mark-down order are on the Issues page."""
    from packline import board
    b = board.monday_board(data, "2026-12-11")
    card = [a for a in b["actionItems"] if a["kind"] == "expiring"][0]["text"]
    assert card == "64,569 units ($344,561 at cost) expire within 21 days: too late for stores, mark down."
    assert len(card.split()) <= 15 and "lot " not in card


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

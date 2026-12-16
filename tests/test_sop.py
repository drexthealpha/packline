"""The SOPs for lot and late-supplier issues (packline.sop): three plain options each, the
first recommended, and the why and the risk taken from the issue's own fields."""
from packline import sop

LOT = {"productId": "PART004", "quantity": 1100, "expirationDate": "2026-12-15", "lastShipDate": "2026-12-11"}


def _shape(s):
    assert set(s) == {"rootCause", "impact", "recommendation", "options"}
    assert len(s["options"]) == 3
    assert [o["recommended"] for o in s["options"]] == [1, 0, 0]
    assert all(o["name"] and o["description"] for o in s["options"])
    # SCO keeps each option's name short; no ISO dates or brackets in what Sam reads.
    assert all(len(o["name"]) <= 40 for o in s["options"])
    assert "2026-" not in str(s)


def test_mark_down_lot_this_week():
    s = sop.lot_sop("markDown", LOT, asof="2026-12-11")
    _shape(s)
    assert "This lot of 1,100 PART004 expires" in s["rootCause"] and "Tue 15 Dec" in s["rootCause"] and "4 days from today" in s["rootCause"]
    assert s["options"][0]["name"] == "Mark it down"
    assert s["recommendation"] == "Option 1 this week: mark it down."
    assert "This is" not in s["impact"] and s["impact"].endswith("That is this week.")


def test_mark_down_lot_later_names_its_expiry():
    s = sop.lot_sop("markDown", dict(LOT, expirationDate="2026-12-26"), asof="2026-12-11")
    assert s["recommendation"] == "Option 1 before Sat 26 Dec: mark it down, or option 2."


def test_pack_first_lot():
    s = sop.lot_sop("packFirst", dict(LOT, name="Gingerbread Cookies", expirationDate="2027-01-09", lastShipDate="2026-12-18"), asof="2026-12-11")
    _shape(s)
    assert s["rootCause"].startswith("This lot of 1,100 Gingerbread Cookies expires")
    assert "until Fri 18 Dec" in s["rootCause"] and s["options"][0]["name"] == "Pick this lot first"


def test_supplier_call_and_chase():
    call = sop.supplier_sop("DO-2026-12-11-call-SUP-0003", "Call Cocoa Ridge Chocolatiers (Watch): PO 2f68421d is 1 day overdue.")
    _shape(call)
    assert call["rootCause"].startswith("Call Cocoa Ridge") and call["options"][0]["name"] == "Call and log the dates"
    chase = sop.supplier_sop("DO-2026-12-11-chase", "Overdue shipments: 23 supplier shipments from 6 suppliers are overdue.")
    _shape(chase)
    assert chase["options"][0]["name"] == "Ask for dates and tracking"


def test_the_words_follow_the_path_the_process_chose():
    """Packline.ExpiringLotSOP and Packline.LateSupplierSOP decide in their own BPL steps and
    pass the path on: the words follow it, whatever the days left or the uid would say."""
    late = dict(LOT, expirationDate="2026-12-30")
    assert sop.lot_sop("markDown", late, asof="2026-12-11", soon=True)["recommendation"] == "Option 1 this week: mark it down."
    assert "this week" not in sop.lot_sop("markDown", late, asof="2026-12-11", soon=False)["recommendation"]
    assert sop.supplier_sop("X", "Three overdue.", "chase")["options"][0]["name"] == "Ask for dates and tracking"
    assert sop.supplier_sop("DO-2026-12-11-chase", "Three overdue.", "call")["options"][0]["name"] == "Call and log the dates"


def test_lot_options_carry_a_dollar_cost():
    """Each option of a lot to mark down says what it costs, from the lot's value at cost: a
    mark-down at about half its cost loses half, selling locally at cost none, donating all.
    SCO keeps the number as the option's costImpact (Packline.Workflow.Fill)."""
    s = sop.lot_sop("markDown", dict(LOT, quantity=400, unitCost=2.5), asof="2026-12-11")
    assert [o["cost"] for o in s["options"]] == [500.0, 0.0, 1000.0]
    assert s["options"][0]["description"].endswith("Cost: $500.") and "half their cost" in s["options"][0]["description"]
    assert "cost" not in sop.lot_sop("markDown", LOT, asof="2026-12-11")["options"][0]

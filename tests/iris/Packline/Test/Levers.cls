/// The levers Sam pulls beyond the plan: "Check everything" (GET /check), the what-if on a late
/// delivery (GET /week/whatif), the Undo of a date a call wrote into SCO (POST /dates/:id/undo)
/// and "Order the rest" (POST and DELETE /orders): each through Packline.API, each putting back
/// what it changed. Run with scripts/test-iris.sh.
Class Packline.Test.Levers Extends Packline.Test.Case
{

/// One check per contest task, each a pass or a fail with what it found in words.
Method TestCheckEverything()
{
    set out = ##class(Packline.Test.API).Call("GET", "/check", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals($select($isobject(out): out.checks.%Size(), 1: 0), 4, "four tasks")
    quit:'$isobject(out)
    set it = out.checks.%GetIterator()
    while it.%GetNext(, .c) {
        do $$$AssertTrue(c.said '= "", "task "_c.task_" says what it found: "_c.said)
        do $$$AssertTrue(c.ok, "task "_c.task_" passes: "_c.said)
    }
    do $$$AssertTrue(out.checks.%Get(0).said [ "81.0%", "task 1 names SCO's on-time figure")
}

/// One delivery a day late: only Harvest Hollow's shipment due today makes store orders fail,
/// three of them, waiting on Candy Canes (as tests/test_packweek.py finds on the CSV files).
Method TestWhatIfLateDelivery()
{
    set out = ##class(Packline.Test.API).Call("GET", "/week/whatif", "", .status)
    do $$$AssertEquals(status, 200)
    set hit = ""
    set it = out.choices.%GetIterator()
    while it.%GetNext(, .c) { set:c.breaksAfter'="" hit = c }
    do $$$AssertTrue($isobject(hit), "a delivery the week's orders need")
    quit:'$isobject(hit)
    do $$$AssertEquals(hit.supplier, "Harvest Hollow Nut Co.")
    set r = ##class(Packline.Test.API).Call("GET", "/week/whatif?arrival="_hit.id_"&days=1", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals(r.orders.%Size(), 3, "three store orders would miss their ship date")
    do $$$AssertEquals(r.orders.%Get(0).partName, "Candy Canes (12 ct)")
    do ##class(Packline.Test.API).Call("GET", "/week/whatif?arrival="_hit.id_"&days=99", "", .status)
    do $$$AssertEquals(status, 400, "days over 14")
    do ##class(Packline.Test.API).Call("GET", "/week/whatif?arrival=nope&days=1", "", .status)
    do $$$AssertEquals(status, 404, "an unknown delivery")
}

/// A call writes a new date into SCO's PO; Undo puts the earlier value back through SCO's API
/// and keeps the change on record, marked undone; a second Undo is refused.
Method TestUndoADateFromACall()
{
    set po = "9c2e279b-358d-4d10-88ce-0f309e8a6ee4"
    set before = ##class(Packline.SCO).Record("PO", po).committedDeliveryDate
    do $$$AssertStatusOK(##class(Packline.SCO).Redate("SUP-0005", po, "2026-12-19", .what, .saved))
    do $$$AssertTrue(saved.changeId '= "", "the change is on record")
    set r = ##class(Packline.Test.API).Call("POST", "/dates/"_saved.changeId_"/undo", "", .status)
    do $$$AssertEquals(status, 200, "undo")
    do $$$AssertEquals(r.was, "2026-12-19", "the call's date is taken back")
    do $$$AssertEquals(##class(Packline.SCO).Record("PO", po).committedDeliveryDate, before, "SCO keeps the earlier value again")
    set row = ##class(Packline.Data.DateChange).%OpenId(saved.changeId)
    do $$$AssertTrue($isobject(row) && (row.undoneAt '= "") && (row.undoneBy = $username), "marked undone, by whom")
    do ##class(Packline.Test.API).Call("POST", "/dates/"_saved.changeId_"/undo", "", .status)
    do $$$AssertEquals(status, 409, "a second undo is refused")
    do ##class(Packline.Test.API).Call("POST", "/dates/999999999/undo", "", .status)
    do $$$AssertEquals(status, 404)
    do ##class(Packline.Data.DateChange).%DeleteId(saved.changeId)
}

/// "Order the rest": a real purchase order in SCO, with its line, from the most reliable of the
/// suppliers whose trade makes the item (packweek.best_source: North Pole Confections for
/// Gingerbread Cookies, not the box maker); cancelling deletes it again; an order Packline did not place cannot be cancelled.
Method TestOrderTheRest()
{
    set r = ##class(Packline.Test.API).Call("POST", "/orders", {"item":"PART004","qty":350}.%ToJSON(), .status, , "application/json")
    do $$$AssertEquals(status, 201, "placed")
    set uid = $select($isobject(r): r.uid, 1: "")
    &sql(SELECT p.supplierId, p.orderStatus, l.quantity, l.value INTO :sup, :st, :qty, :val FROM SC_Data.PurchaseOrder p JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = p.uid WHERE p.uid = :uid)
    do $$$AssertEquals($get(sup)_" "_$get(st)_" "_$get(qty)_" "_$get(val), "SUP-0001 Open 350 1575", "in SCO, with its line")
    set c = ##class(Packline.Test.API).Call("DELETE", "/orders/"_uid, "", .status)
    do $$$AssertEquals(status, 200, "cancelled")
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.PurchaseOrder WHERE uid = :uid)
    do $$$AssertEquals(n, 0, "gone from SCO")
    do ##class(Packline.Test.API).Call("DELETE", "/orders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4", "", .status)
    do $$$AssertEquals(status, 409, "a PO from the contest data stays")
    do ##class(Packline.Test.API).Call("POST", "/orders", {"item":"NOPE","qty":1}.%ToJSON(), .status, , "application/json")
    do $$$AssertEquals(status, 400, "an unknown item")
}

}

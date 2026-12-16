/// What Packline reads from and writes to SCO goes through SCO's own API classes, and
/// agrees with Packline's own Python rules. Run with scripts/test-iris.sh.
Class Packline.Test.SCO Extends Packline.Test.Case
{

/// The supplier figure the screens show is OTIF by PO line from SCO's SupplierOTIF KPI; it
/// must be what the Python scorecard counts on the same data, supplier by supplier, add up
/// to the KPI's own value (the share, one decimal), and match plain SQL on SC_Data.
Method TestOneOtifNumber()
{
    set kpi = ##class(Packline.SCO).SupplierOTIF()
    set py = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = py.suppliers.%GetIterator(), due = 0, otif = 0
    while it.%GetNext(, .s) {
        set k = kpi.%Get(s.name)
        do $$$AssertTrue($isobject(k), s.name_" is in the KPI")
        continue:'$isobject(k)
        do $$$AssertEquals(k.due, s.linesDue, s.name_": PO lines due")
        do $$$AssertEquals(k.otif, s.linesOtif, s.name_": on time in full")
        set due = due + k.due, otif = otif + k.otif
    }
    set v = ##class(Packline.SCO).KpiValue("SupplierOTIF").values.%Get(0)
    do $$$AssertEquals(due_"/"_otif, "2455/1989", "PO lines due and on time in full")
    do $$$AssertEquals(v.value, $fnumber(100 * otif / due, "", 1), "SCO's KPI value is the share, one decimal")
    // The same count in SQL: lines due before Fri 11 Dec, and those whose deliveries by the
    // PO's requested date carried the whole quantity.
    set q = "SELECT COUNT(*) AS due, SUM(CASE WHEN COALESCE((SELECT SUM(sl.quantityShipped) FROM SC_Data.SupplyShipmentLine sl JOIN SC_Data.SupplyShipment sh ON sh.uid = sl.supplyShipmentId"
        _" WHERE sl.purchaseOrderLineId = l.uid AND sh.deliveredDateTime IS NOT NULL AND CAST(sh.deliveredDateTime AS DATE) <= CAST(p.requestedDeliveryDate AS DATE)), 0) >= l.quantity THEN 1 ELSE 0 END) AS otif"
        _" FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId WHERE CAST(p.requestedDeliveryDate AS DATE) < ?"
    set rs = ##class(%SQL.Statement).%ExecDirect(, q, $zdateh("2026-12-11", 3))
    do rs.%Next()
    do $$$AssertEquals(rs.due_"/"_rs.otif, due_"/"_otif, "SQL on SC_Data agrees")
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 1))
    do $$$AssertEquals(b.suppliers.%Get(0).otifSource, "SCO KPI SupplierOTIF")
    do $$$AssertEquals(b.kpis.%Size(), 8, "eight Business KPIs read back")
    // The second basis beside it: the same lines by the date their shipments were committed
    // to arrive (the supplier sheet). The default figure stays SCO's.
    set it = b.suppliers.%GetIterator(), lines = 0
    while it.%GetNext(, .s) { set lines = lines + s.linesOtifCommitted }
    do $$$AssertEquals(lines, 1443, "on time in full by the committed date, from SC_Data")
}

/// GET /board itself moves on after a call: with the three call lines open the supplier card
/// says "Call 3 suppliers"; after a call to Prairie Crunch is logged through POST
/// /suppliers/SUP-0005/call, GET /board says 2, without the page recounting anything.
Method TestCallMovesTheBoard()
{
    // The start this test needs, today's call lines open with no answer yet, is the sandbox's
    // (Packline.Test.Case): the reviewer's own lines and answers stay as they are.
    set card = ..SupplierCard()
    do $$$AssertEquals(card.headline, "Call 3 suppliers today, Cocoa Ridge Chocolatiers first.", "before the call")
    do $$$AssertEquals(card.callsLeft, 3)
    // One PO answered: Prairie Crunch still owes 13 answers, so it stays on the card.
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call", "{""ref"":""9c2e279b"",""date"":""2026-12-17""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call logged")
    do $$$AssertEquals(..SupplierCard().callsLeft, 3, "one answer of 14: still 3 calls")
    // The rest on time as planned: every order answered, the call line closes.
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call", "{""rest"":""onTime""}", .status, , "application/json")
    do $$$AssertEquals(out.status, "closed", "every order answered")
    set card = ..SupplierCard()
    do $$$AssertEquals(card.headline, "Call 2 suppliers today, Cocoa Ridge Chocolatiers first.", "GET /board after the call")
    do $$$AssertEquals(card.callsLeft, 2, "the menu's badge count")
    set it = card.lines.%GetIterator(), names = ""
    while it.%GetNext(, .l) { set names = names_$lb(l.supplierId) }
    do $$$AssertEquals($listtostring(names), "SUP-0003,SUP-0002", "Prairie Crunch is off the card")
}

/// The supplier card as GET /packline/board answers it.
ClassMethod SupplierCard() As %DynamicObject
{
    set b = ##class(Packline.Test.API).Call("GET", "/board", "", .status)
    quit:status'=200 {}
    set it = b.cards.%GetIterator()
    while it.%GetNext(, .c) { if c.kind = "suppliers" quit }
    quit $select($isobject($get(c)) && (c.kind = "suppliers"): c, 1: {})
}

/// "Done" closes the line's issue in SCO with the note, "Not done" opens it again.
Method TestDoneRoundTrip()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    // The last line with an issue of its own (in the sandbox, "DOTEST-"), whichever kind.
    set uid = "", line = ##class(Packline.Actions).Line()
    for i = 0:1:b.actionItems.%Size() - 1 { if $extract(b.actionItems.%Get(i).uid, 1, $length(line)) = line set uid = b.actionItems.%Get(i).uid }
    do $$$AssertEquals($extract(uid, 1, 7), "DOTEST-", "the test's own line, not the plan's")
    do $$$AssertStatusOK(##class(Packline.Actions).Done(uid, "unit test"))
    set st = ##class(Packline.Actions).Statuses(uid).%Get(uid)
    do $$$AssertEquals(st.status, "closed")
    do $$$AssertEquals(st.note, "unit test")
    do $$$AssertTrue(st.owner '= "", "owner kept in SCO")
    do $$$AssertStatusOK(##class(Packline.Actions).Undo(uid))
    do $$$AssertEquals(##class(Packline.Actions).Statuses(uid).%Get(uid).status, "open")
    do $$$AssertStatusNotOK(##class(Packline.Actions).Done("DO-2026-12-11-nothing"))
}

/// The hourly re-check closes an open "Do first" issue whose line has left the board,
/// with a note, and leaves the lines still on the board open.
Method TestReconcileClosesCleared()
{
    set line = ##class(Packline.Actions).Line(), uid = line_"2026-12-11-short-PART999"
    set data = {"owner":"Purchasing", "nextStep":"test", "raisedBy":"Packline"}
    set body = {"uid":(uid), "description":"Short this week: test line no longer on the board", "severity":1,
        "impactedObjectType":"Product", "impactedObjectId":"PART001", "triggerType":"API", "triggerObjectId":"PacklineDoFirst", "issueData":(data.%ToJSON())}
    do $$$AssertStatusOK(##class(Packline.SCO).CreateIssue(body))
    do $$$AssertStatusOK(##class(Packline.Actions).Raise("2026-12-11"))
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set keep = ""
    for i = 0:1:b.actionItems.%Size() - 1 {
        set u = b.actionItems.%Get(i).uid
        if ($extract(u, 1, $length(line)) = line) && (##class(Packline.Actions).Statuses(u).%Get(u).status '= "closed") { set keep = u quit }
    }
    do $$$AssertStatusOK(##class(Packline.Actions).Reconcile("2026-12-11", .closed))
    do $$$AssertTrue(closed >= 1, "closed "_closed)
    set st = ##class(Packline.Actions).Statuses(uid).%Get(uid)
    do $$$AssertEquals(st.status, "closed", "the cleared line's issue is closed")
    do $$$AssertTrue(st.note [ "Cleared", "with a note: "_st.note)
    if keep '= "" do $$$AssertNotEquals(##class(Packline.Actions).Statuses(keep).%Get(keep).status, "closed", keep_" is still on the board: left open")
    do ..DeleteIssue(uid)
}

/// Today's "mark them down" line stands for SCO's own mark-down issues (StockExpiringRate
/// KPI), one per lot it counts, never for the pack-first issues; Done closes one, Undo opens it.
Method TestMarkDownLineClosesKpiIssues()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 1))
    set it = b.actionItems.%GetIterator(), line = ""
    while it.%GetNext(, .a) { if a.kind = "expiring" set line = a quit }
    do $$$AssertTrue($isobject(line), "today has the expiring line")
    quit:'$isobject(line)
    // The card names this week's lots (1 to 7 days left): Done closes their issues, no more.
    set week = 0, m = b.expiring.markdown.%GetIterator()
    while m.%GetNext(, .l) { set:l.week="1-7" week = week + 1 }
    do $$$AssertTrue(week > 0, "this week has lots to mark down")
    do $$$AssertEquals(line.uids.%Size(), week, "one SCO issue per lot the card names (this week's)")
    set u = line.uids.%GetIterator()
    while u.%GetNext(, .uid) {
        &sql(SELECT triggerType, triggerObjectId INTO :type, :kpi FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertTrue((SQLCODE = 0) && (type = "KPI") && (kpi = "StockExpiringRate"), uid_" is a StockExpiringRate issue")
    }
    // Done and Undo on a mark-down issue: a copy the test files (same lot, same KPI name), so
    // the issue SCO raised for the lot stays as the reviewer left it.
    set lot = line.uids.%Get(0)
    &sql(SELECT description, impactedObjectType, impactedObjectId, issueData INTO :desc, :otype, :oid, :data FROM SC_Data.Issue WHERE uid = :lot)
    set uid = "DOTEST-markdown-"_$job
    set body = {"uid":(uid), "description":(desc), "severity":2, "impactedObjectType":(otype),
        "impactedObjectId":(oid), "triggerType":"API", "triggerObjectId":"StockExpiringRate", "issueData":(data)}
    do $$$AssertStatusOK(##class(Packline.SCO).CreateIssue(body))
    set out = ##class(Packline.Test.API).Call("POST", "/issues/"_uid_"/done", "{""note"":""unit test""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "Done on a mark-down issue")
    do $$$AssertEquals(out.status, "closed")
    set out = ##class(Packline.Test.API).Call("POST", "/issues/"_uid_"/undo", "{}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "Undo on a mark-down issue")
    do $$$AssertEquals(out.status, "open")
}

/// Every call is kept: a second call to the same supplier is its own closed issue, even
/// three in the same second (a double click); and a taken uid gets -2.
Method TestCallsAreKept()
{
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "first", .a))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "second", .b))
    do $$$AssertStatusOK(##class(Packline.Actions).LogCall("SUP-0001", "third", .c))
    do $$$AssertNotEquals(a, b)
    do $$$AssertNotEquals(b, c)
    do $$$AssertNotEquals(a, c)
    do $$$AssertEquals(##class(Packline.Actions).Statuses(b).%Get(b).status, "closed")
    do $$$AssertEquals(##class(Packline.Actions).Statuses(c).%Get(c).status, "closed")
    for u = a, b, c { do ..DeleteIssue(u) }
}

/// A call always counts for today, even when the page previews another day (?asof= is
/// ignored): today's Monday call line is closed and Suppliers says "called"; a preview of
/// 14 Dec shows neither.
Method TestCallCountsForToday()
{
    // The start this test needs, today's call line open, is the sandbox's (DOTEST-).
    set line = ##class(Packline.Actions).Line()
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call?asof=2026-12-14", "{""note"":""unit test"",""rest"":""onTime""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call logged")
    do $$$AssertEquals(out.uid, line_"2026-12-11-call-SUP-0005", "it closes today's call line")
    for day = "2026-12-11", "2026-12-14" {
        set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(day, 1))
        set it = b.suppliers.%GetIterator()
        while it.%GetNext(, .s) { quit:s.supplierId="SUP-0005" }
        set it = b.actionItems.%GetIterator(), line = ""
        set want = ##class(Packline.Actions).Line()_day_"-call-SUP-0005", line = ""
        while it.%GetNext(, .a) { if a.uid = want set line = a quit }
        do $$$AssertTrue($isobject(line), day_": Monday has a call line for Prairie Crunch")
        do $$$AssertEquals(+s.called, day = "2026-12-11", day_": Suppliers counts the call today only")
        if $isobject(line) do $$$AssertEquals(line.status = "closed", day = "2026-12-11", day_": Monday's call line agrees")
    }
}

/// A new date from a call goes into SCO's own records through SCO's data API: a PO's
/// committed delivery date, a shipment's updated arrival. The supplier sheet and the Candy
/// Canes maths read it back from SC_Data; the PO's requested date is left as it was. A bad
/// ref or date is a 400 and no call is logged. (The base class puts the dates back.)
Method TestCallNewDateGoesIntoSCO()
{
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call", "{""note"":""unit test"",""ref"":""9c2e279b"",""date"":""2026-12-16""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call with a new date logged")
    do $$$AssertTrue(out.note [ "New date Wed 16 Dec for 5 Dec PO ($450), saved in SCO.", out.note)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TO_CHAR(committedDeliveryDate, 'YYYY-MM-DD') AS c, TO_CHAR(requestedDeliveryDate, 'YYYY-MM-DD') AS r FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH '9c2e279b'")
    do rs.%Next()
    do $$$AssertEquals(rs.c_"/"_rs.r, "2026-12-16/2026-12-14", "SC_Data: the new date beside the requested one")
    set d = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).SupplierJson("SUP-0005", "2026-12-11"))
    set it = d.openPOs.%GetIterator(), seen = ""
    while it.%GetNext(, .p) { if $extract(p.poId, 1, 8) = "9c2e279b" set seen = p.promised }
    do $$$AssertEquals(seen, "2026-12-16", "the supplier sheet shows it")
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.week.atRisk.%GetIterator(), date = ""
    while it.%GetNext(, .r) {
        continue:r.productId'="PART001"
        set ai = r.coverPlan.arrivals.%GetIterator()
        while ai.%GetNext(, .x) { if $extract(x.ref, 1, 8) = "9c2e279b" set date = x.date }
    }
    do $$$AssertEquals(date, "2026-12-16", "the Candy Canes maths counts it on the new date")
    // A shipment on its way: its updated arrival.
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0003/call", "{""ref"":""d9882c88"",""date"":""2026-12-14""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call with a shipment's new date")
    &sql(SELECT TO_CHAR(updatedEta, 'YYYY-MM-DD') INTO :eta FROM SC_Data.SupplyShipment WHERE uid %STARTSWITH 'd9882c88')
    do $$$AssertEquals(eta, "2026-12-14", "SC_Data: the shipment's updated arrival")
    set before = ##class(Packline.Test.API).Calls("SUP-0005")
    for body = "{""ref"":""nope"",""date"":""2026-12-16""}", "{""ref"":""9c2e279b"",""date"":""2026-12-01""}", "{""ref"":""9c2e279b"",""date"":""16 Dec""}", "{""ref"":""d9882c88"",""date"":""2026-12-16""}" {
        set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call", body, .status, , "application/json")
        do $$$AssertEquals(status, 400, body_" is 400")
    }
    do $$$AssertEquals(##class(Packline.Test.API).Calls("SUP-0005"), before, "no call logged for a bad date")
}

/// The README's check for a call's new date finds it in SCO's own store: the call's answer
/// names the record's full uid and the date SCO's data API returns, and the README's SQL
/// (run as written, from README.md) and SCO's GET /purchaseorders/:uid both show that date.
/// A lookup by the 8-character id the pages show (uid = '9c2e279b') finds no row; the
/// README says to use %STARTSWITH.
Method TestReviewerCheckFindsTheNewDate()
{
    set out = ##class(Packline.Test.API).Call("POST", "/suppliers/SUP-0005/call", "{""ref"":""9c2e279b"",""date"":""2026-12-17""}", .status, , "application/json")
    do $$$AssertEquals(status, 200, "call with a new date logged")
    set s = out.savedInSco
    do $$$AssertTrue($isobject(s), "the answer says what SCO kept")
    quit:'$isobject(s)
    do $$$AssertEquals(s.object_"."_s.field_" = "_s.value, "PurchaseOrder.committedDeliveryDate = 2026-12-17")
    do $$$AssertEquals(s.uid, "9c2e279b-358d-4d10-88ce-0f309e8a6ee4", "the full uid")
    // SCO's data API, as the README's curl reads it.
    do $$$AssertEquals($extract(##class(Packline.SCO).Record("PO", s.uid).committedDeliveryDate, 1, 10), "2026-12-17", "GET /purchaseorders/:uid")
    // The README's SQL, as written there.
    set file = ##class(%Stream.FileCharacter).%New(), sql = ""
    do file.LinkToFile("/opt/packline/README.md")
    while 'file.AtEnd {
        set line = file.ReadLine()
        if line [ "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder" set sql = "SELECT"_$piece($piece(line, "SELECT", 2), "'", 1, 2)_"'" quit
    }
    // The full id, as the call's answer gives it ready to paste (savedInSco.sql).
    do $$$AssertTrue(sql [ ("uid = '"_s.uid_"'"), "README has the SQL: "_sql)
    do $$$AssertEquals(s.sql, sql, "the call's answer gives the README's SQL")
    do $$$AssertEquals(s.api, "/api/SC/scdata/v1/purchaseorders/"_s.uid, "and SCO's API path")
    quit:sql=""
    set rs = ##class(%SQL.Statement).%ExecDirect(, $replace(sql, "%%", "%"))
    do $$$AssertTrue(rs.%Next(), "the README's SQL finds the PO")
    do $$$AssertEquals($extract(rs.committedDeliveryDate, 1, 10), "2026-12-17", "and its new date")
    do $$$AssertNotTrue(rs.%Next(), "one row")
}

/// The task 4 numbers are SCO Business KPIs too, and SCO gives the numbers Packline's own
/// rules give: % stock expiring within 21 days, late store orders, revenue by basket.
Method TestTask4Kpis()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set v = ##class(Packline.SCO).KpiValue("StockExpiringRate").values.%Get(0)
    do $$$AssertEquals(+v.details.rawValue, +b.expiring.unitsExpiring, "units expiring within 21 days")
    do $$$AssertEquals(+v.details.baseValue, +b.expiring.unitsOnHand, "units on hand")
    do $$$AssertEquals(+##class(Packline.SCO).KpiValue("LateStoreOrders").values.%Get(0).value, b.lateSalesOrders.count, "late store orders")
    set rev = ##class(Packline.SCO).KpiBreakdown("RevenueByBasket", "basket"), it = b.revenue.products.%GetIterator()
    while it.%GetNext(, .p) {
        do $$$AssertTrue($zabs(rev.%Get(p.name).value - p.revenue) < 0.01, p.name_": revenue")
    }
    do $$$AssertTrue($zabs(##class(Packline.SCO).KpiValue("RevenueByBasket").values.%Get(0).value - b.revenue.total) < 1, "revenue total")
}

}

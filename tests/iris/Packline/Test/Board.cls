/// The board answers on the loaded data, and the numbers match the CSV-based tests.
Class Packline.Test.Board Extends Packline.Test.Case
{

Method TestBoardNumbers()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11"))
    do $$$AssertEquals(b.suppliers.%Size(), 6)
    do $$$AssertEquals(b.suppliers.%Get(0).name, "Prairie Crunch Snacks")
    do $$$AssertEquals(b.lateSalesOrders.count, 82)
    do $$$AssertEquals(b.lateSalesOrders.shippedInFull, 11)
    do $$$AssertEquals(b.expiring.unitsExpired, 5091)
}

/// The board loads on the real calendar too: with ^Packline("AsOf") = "clock" (what
/// ./setup.sh --today sets), GET /board answers 200 for the server's date, with its cards, and
/// GET /lots/next and /info use the same today. The setting is put back after (Case).
Method TestBoardOnTheLiveDate()
{
    set ^||PacklineSetting("AsOf") = "clock"      // this process only: the live pages keep their today
    set today = $zdate(+$horolog, 3)
    do $$$AssertEquals(##class(Packline.Today).Date(), today, "today is the server's date")
    set b = ##class(Packline.Test.API).Call("GET", "/board", "", .code)
    do $$$AssertEquals(code, 200, "GET /board on the live date")
    do $$$AssertTrue($isobject(b) && (b.asof = today) && (b.today = today), "the board is for "_today)
    do $$$AssertTrue($isobject(b.cards) && (b.cards.%Size() > 0), "with its cards")
    do $$$AssertTrue($isobject(b.humidity) && (b.humidity.error = ""), "and its weather")
    set lot = ##class(Packline.Test.API).Call("GET", "/lots/next?item=PART004", "", .code)
    do $$$AssertEquals(code, 200, "GET /lots/next on the live date")
    do $$$AssertEquals(lot.asof, today, "the lot rule counts from the same today")
    set info = ##class(Packline.Test.API).Call("GET", "/info", "", .code)
    do $$$AssertEquals(info.today, today, "/info says it")
    kill ^||PacklineSetting("AsOf")
    do $$$AssertEquals($get(^Packline("AsOf"), "2026-12-11"), "2026-12-11", "the live setting never moved")
    do $$$AssertEquals(##class(Packline.Today).Date(), "2026-12-11", "the default: the snapshot")
}

/// One figure reads the same on every screen: SCO's KPI SupplierOTIF (GET /kpis, SCO's own
/// value, the share to one decimal), the board (GET /board: the supplier table, the call
/// lines), and the IRIS BI tiles (GET /bi), all one decimal; so is the stock share.
Method TestSameFigureOnEveryScreen()
{
    set kpis = ##class(Packline.Test.API).Call("GET", "/kpis", "", .code).kpis
    do $$$AssertEquals(code, 200)
    set it = kpis.%GetIterator()
    while it.%GetNext(, .k) { set kpi(k.name) = k }
    set o = kpi("SupplierOTIF")
    do $$$AssertEquals(o.raw_"/"_o.base, "1989/2455", "SCO's counts")
    do $$$AssertEquals($fnumber(o.exact, "", 1), "81.0", "exact share, one decimal")
    do $$$AssertEquals(o.value, "81.0", "SCO's own value is the same share")
    set b = ##class(Packline.Test.API).Call("GET", "/board", "", .code)
    set due = 0, otif = 0, it = b.suppliers.%GetIterator(), worst = ""
    while it.%GetNext(, .s) {
        continue:s.linesDue=""
        set due = due + s.linesDue, otif = otif + s.linesOtif, pct(s.name) = s.otifPct
        set:(worst = "")||(s.otifPct < worst) worst = s.otifPct
    }
    do $$$AssertEquals(otif_"/"_due, o.raw_"/"_o.base, "the board counts the KPI's PO lines")
    do $$$AssertEquals($fnumber(100 * otif / due, "", 1), $fnumber(o.exact, "", 1))
    do $$$AssertEquals($fnumber(pct("Golden Oven Bakery"), "", 1), "61.5", "Golden Oven in the supplier table")
    // The call line on the plan says the same figure, one decimal.
    set it = b.actionItems.%GetIterator(), said = ""
    while it.%GetNext(, .a) { set:(a.kind = "call")&&(a.ref = "SUP-0002") said = a.text }
    do $$$AssertTrue(said [ "On time: 61.5%", said)
    do $$$AssertNotTrue(said [ "On time: 62%", said)
    // The IRIS BI dashboard's tiles: the same numbers.
    set bi = ##class(Packline.Test.API).Call("GET", "/bi", "", .code)
    set it = bi.tiles.%GetIterator()
    while it.%GetNext(, .t) { set tile(t.name) = t }
    do $$$AssertEquals($fnumber(tile("WorstOTIF").value, "", 1), $fnumber(worst, "", 1), "worst OTIF on the BI dashboard")
    do $$$AssertEquals(tile("WorstOTIF").format, "#.#", "shown with one decimal")
    // The dashboard's "Call first" is the plan's first call, which can differ from the worst on
    // time (on the contest data: Cocoa Ridge, with an overdue shipment of a short item).
    set k = ##class(Packline.KPI.Warehouse).%New()
    do $$$AssertStatusOK(k.%OnLoadKPI())
    set it = b.suppliers.%GetIterator(), first = ""
    while it.%GetNext(, .s) { set:s.callRank=1 first = s.name }
    do $$$AssertEquals($get(k.%data(1, "CallFirst")), first, "Call first on the dashboard is the plan's first call")
    do $$$AssertEquals($get(k.%data(1, "WorstSupplier")), b.suppliers.%Get(0).name, "beside the worst on time")
    do $$$AssertTrue('$data(tile("CallFirst")), "a name, so no number tile on the plan")
    set e = kpi("StockExpiringRate")
    do $$$AssertEquals($fnumber(tile("PctExpiring").value, "", 1), $fnumber(e.exact, "", 1), "stock that can't reach stores in time: BI tile and KPI")
    do $$$AssertEquals($fnumber(b.expiring.pctExpiring, "", 1), $fnumber(e.exact, "", 1), "and the board")
    // The mark-down card's two numbers, as tiles in the same words.
    do $$$AssertEquals(+tile("UnitsLate").value, +e.raw, "units that can't reach stores in time: BI tile and KPI")
    do $$$AssertEquals(+tile("MarkDownWeek").value, 21721, "of those, to mark down this week")
}

/// Before the mark-down, this week's baskets take what they can of the stock too late for
/// stores. SQL on SC_Data gives the same numbers, worked out here on its own: baskets per
/// product are the larger of open store orders due by Fri 18 Dec and the demand plan's share
/// of each period inside Fri 11 to Thu 17 Dec; through the bill of materials into parts; each
/// part takes up to its need from lots with 15 to 21 days left. This is the setting
/// BasketNearDated; by default baskets follow the stores' rule and take none (below).
Method TestBasketsBeforeMarkDownMatchSQL()
{
    set ^||PacklineSetting("BasketNearDated") = 1     // this process only (Packline.Test.Case)
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set asof = $zdateh("2026-12-11", 3), win = ##class(Packline.Lots).Window()
    // Open store orders due within 7 days: units still to ship, per basket.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.productId, l.quantity - COALESCE((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0) AS lft"
        _" FROM SC_Data.SalesOrderLine l JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId"
        _" WHERE %EXACT(o.orderStatus) IN ('Open', 'PartialShip') AND CAST(COALESCE(o.committedShipDate, o.requestedShipDate) AS DATE) <= ?", asof + 7)
    while rs.%Next() { set:rs.lft>0 orders(rs.productId) = $get(orders(rs.productId)) + rs.lft }
    // The demand plan's share of each period inside the 7 days.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, CAST(startDate AS DATE) AS sd, timeFrameDays, quantity FROM SC_Data.DemandPlan")
    while rs.%Next() {
        set s = rs.sd, len = rs.timeFrameDays, from = $select(s > asof: s, 1: asof), to = $select(s + len < (asof + 7): s + len, 1: asof + 7)
        set:to>from plan(rs.productId) = $get(plan(rs.productId)) + (rs.quantity * (to - from) / len)
    }
    set p = "", baskets = 0
    for { set p = $order(plan(p)) quit:p=""  set orders(p) = $get(orders(p)) }
    for { set p = $order(orders(p)) quit:p=""  set pl = $normalize($get(plan(p)) + 0.5, -1) \ 1, n(p) = $select(pl > orders(p): pl, 1: orders(p)), baskets = baskets + n(p) }
    do $$$AssertEquals(baskets, b.expiring.baskets.basketCount, "baskets this week")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, itemId, quantity FROM SC_Data.BOM WHERE isAlternate IS NULL OR isAlternate NOT IN ('1', 'YES', 'Yes', 'true')")
    while rs.%Next() { set:$data(n(rs.productId)) need(rs.itemId) = $get(need(rs.itemId)) + (n(rs.productId) * rs.quantity) }
    // Lots with more than 14 and at most `win` days left, per part.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, SUM(quantity) AS q FROM SC_Data.ProductInventory WHERE quantity > 0 AND DATEDIFF('dd', ?, CAST(expirationDate AS DATE)) BETWEEN 15 AND ? GROUP BY productId", "2026-12-11", win)
    while rs.%Next() { set near(rs.productId) = rs.q }
    set it = b.expiring.baskets.parts.%GetIterator()
    while it.%GetNext(, .r) { set got(r.productId) = r.units }
    set p = "", total = 0
    for {
        set p = $order(need(p)) quit:p=""
        set use = $select(need(p) < +$get(near(p)): need(p), 1: +$get(near(p)))
        set total = total + use
        do $$$AssertEquals(+$get(got(p)), use, p_": units into baskets")
    }
    do $$$AssertEquals(total, b.expiring.baskets.units, "units into baskets: "_total)
    do $$$AssertEquals(b.expiring.baskets.markdownUnits, b.expiring.unitsExpiring - total, "the rest is marked down")
}

/// The mark-down card's numbers, worked out again in SQL on SC_Data: by default baskets take
/// no near-dated lot, so the mark-down is every unit with 1 to 21 days left; its share of all
/// units on hand and of their value at cost (PO line value / quantity per part); the units and
/// value per expiry week (1-7, 8-14, 15-21 days); high severity at SCO's 25% warning level.
Method TestMarkDownSummaryMatchesSQL()
{
    kill ^Packline("BasketNearDated")        // put back by Packline.Test.Case
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set win = ##class(Packline.Lots).Window(), m = b.expiring.summary
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity, %EXACT(value) AS v FROM SC_Data.PurchaseOrderLine WHERE quantity > 0")
    while rs.%Next() { if rs.v '= "" set val(rs.productId) = $get(val(rs.productId)) + rs.v, qty(rs.productId) = $get(qty(rs.productId)) + rs.quantity }
    set p = ""
    for { set p = $order(qty(p)) quit:p=""  set cost(p) = val(p) / qty(p) }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity AS q, DATEDIFF('dd', ?, CAST(expirationDate AS DATE)) AS d FROM SC_Data.ProductInventory WHERE quantity > 0", "2026-12-11")
    set all = 0, allv = 0, units = 0, value = 0
    while rs.%Next() {
        set c = $get(cost(rs.productId)), all = all + rs.q, allv = allv + (rs.q * c)
        continue:(rs.d = "")||(rs.d < 1)||(rs.d > win)
        set w = (rs.d - 1) \ 7, units = units + rs.q, value = value + (rs.q * c)
        set wk(w) = $get(wk(w)) + rs.q, wv(w) = $get(wv(w)) + (rs.q * c), wn(w) = $get(wn(w)) + 1
    }
    do $$$AssertEquals(b.expiring.baskets.units, 0, "baskets follow the stores' rule by default")
    do $$$AssertEquals(m.units, units, "units to mark down: "_units)
    do $$$AssertTrue($zabs(m.value - value) < 1, "value at cost: "_m.value_" vs "_value)
    do $$$AssertEquals(m.pctUnits, $fnumber(100 * units / all, "", 1), "share of units on hand")
    do $$$AssertEquals(m.pctValue, $fnumber(100 * value / allv, "", 1), "share of stock value")
    set it = m.weeks.%GetIterator(), w = 0
    while it.%GetNext(, .r) {
        do $$$AssertEquals(r.units, wk(w), "units, week "_r.days)
        do $$$AssertTrue($zabs(r.value - wv(w)) < 1, "value, week "_r.days)
        set w = w + 1
    }
    do $$$AssertEquals(w, 3, "three expiry weeks")
    // The card's first line, from the same SQL: the rule and the share of units; under Details,
    // the units that expire within 7 days (1 to 7 days left).
    set it = b.cards.%GetIterator(), card = ""
    while it.%GetNext(, .c) { if c.kind = "expiring" set card = c }
    // The face leads with this week's job: the lots with 1 to 7 days left (expiring by Fri 18
    // Dec), counted again here; the share of all stock is the second line under Details.
    set wunits = wk(0), wlots = wn(0)
    do $$$AssertEquals(wunits_"/"_wlots, "21721/17", "21,721 units in 17 lots with 1 to 7 days left")
    // The face and the headline GET /board gives: this week's units to mark down (one source);
    // the rule under Details starts with the units that can't reach stores in time.
    do $$$AssertEquals(card.figure.value, $fnumber(wunits, ",", 0), "the face: this week's units")
    do $$$AssertEquals(card.headline, $fnumber(wunits, ",", 0)_" units to mark down this week.", "the headline is the face")
    set want = $fnumber(units, ",", 0)_" units can't reach stores in time."
    do $$$AssertEquals($extract(card.rule, 1, $length(want)), want, "the rule starts with the units that can't reach stores")
    do $$$AssertTrue(card.nextStep [ ("Price these "_wlots_" lots down today"), card.nextStep)
    do $$$AssertEquals(card.owner, "Sam", "who does it")
    // Under the headline, its cause in one sentence: the stock's own dates, from the same SQL share.
    do $$$AssertTrue((card.rule [ "Why so many: 95% of all stock expires by ") && (card.rule [ ("the "_win_"-day rule catches "_$fnumber(100 * units / all, "", 1)_"% today.")), "the cause under the number: "_card.rule)
    // The expiry figures, each once, from the same SQL counts: expiring within the rule, its
    // share of stock, and of those, this week's mark-down.
    do $$$AssertTrue(card.figures.%Get(0) [ ("Expire within "_win_" days: "_$fnumber(units, ",", 0)_" units ("_$fnumber(100 * units / all, "", 1)_"% of stock), too late for stores. Of those, "_$fnumber(wunits, ",", 0)_" expire within 7 days: mark them down this week."), card.figures.%Get(0))
    // Details: this week's job first (four lines at most); the full count is figures.
    do $$$AssertTrue(card.details.%Size() <= 4, "short details")
    do $$$AssertEquals(card.details.%Get(0), "This week: "_wlots_" lots, "_$fnumber(wunits, ",", 0)_" units with 7 days or fewer left, $"_$fnumber(wv(0), ",", 0)_" at cost.")
    set it = b.actionItems.%GetIterator()
    while it.%GetNext(, .a) { do:a.kind="expiring" $$$AssertEquals(a.severity, $select(100 * units / all >= 25: 1, 1: 2), "severity") }
}

/// The lateness forecast on each supplier sheet counts what SQL counts in SC_Data: the
/// supplier's last 20 deliveries by 11 Dec, late against the earliest PO date on the shipment.
Method TestLatenessForecastMatchesSQL()
{
    set asof = $zdateh("2026-12-11", 3)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.Supplier")
    while rs.%Next() {
        set sid = rs.uid, n = 0, late = 0, days = 0
        set q = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 20 CAST(s.deliveredDateTime AS DATE) AS got,"
            _" (SELECT MIN(CAST(p.requestedDeliveryDate AS DATE)) FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId WHERE l.supplyShipmentId = s.uid) AS req"
            _" FROM SC_Data.SupplyShipment s WHERE s.supplierId = ? AND s.deliveredDateTime IS NOT NULL AND CAST(s.deliveredDateTime AS DATE) <= ?"
            _" ORDER BY CAST(s.deliveredDateTime AS DATE) DESC, %EXACT(s.uid) DESC", sid, asof)
        while q.%Next() {
            set n = n + 1
            if (q.req '= "") && (q.got > q.req) set late = late + 1, days = days + (q.got - q.req)
        }
        set f = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).SupplierJson(sid, "2026-12-11")).forecast
        do $$$AssertEquals(f.deliveries, n, sid_": deliveries counted")
        do $$$AssertEquals(f.late, late, sid_": late ones")
        do $$$AssertEquals(f.chanceLate, (100 * late / n + 0.5) \ 1, sid_": chance late %")
        do $$$AssertEquals(f.daysWhenLate, $select(late: +$fnumber(days / late, "", 1), 1: 0), sid_": days late when late")
    }
}

/// The plan's overdue line counts, supplier by supplier, what SQL counts in SC_Data: supply
/// shipments on their way (not delivered) past their PO date, the date on-time counts from
/// too (the shipment's requested arrival, the same date as its PO's).
Method TestOverdueLineMatchesSQL()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), line = ""
    while it.%GetNext(, .a) { if a.kind = "chase" set line = a }
    do $$$AssertTrue($isobject(line), "the plan has the overdue-shipments line")
    quit:'$isobject(line)
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT supplierId, COUNT(*) AS n FROM SC_Data.SupplyShipment WHERE deliveredDateTime IS NULL AND requestedTimeOfArrival < '2026-12-11' GROUP BY supplierId")
    set total = 0
    while rs.%Next() { set sql(rs.supplierId) = rs.n, total = total + rs.n }
    do $$$AssertEquals(total, 23, "23 overdue shipments in SC_Data")
    set it = line.lines.%GetIterator(), n = 0
    while it.%GetNext(, .l) {
        do $$$AssertEquals(l.count, $get(sql(l.supplierId)), l.name_": the line's count is SQL's")
        set n = n + l.count
    }
    do $$$AssertEquals(n, total, "every overdue shipment is on the line")
    do $$$AssertTrue(line.text [ "23 supplier shipments", line.text)
}

/// The supplier sheet and the call cover every PO the supplier still owes by Fri 18 Dec,
/// part-shipped balances included, with SQL's units: PO lines of Open and PartialShip POs,
/// ordered minus every supply shipment line against them (the shortage maths' incoming).
Method TestOwedPOsMatchSQL()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT po.supplierId AS sid, COUNT(DISTINCT po.uid) AS pos, SUM(l.quantity - COALESCE(s.shipped, 0)) AS owed, "
        _"COUNT(DISTINCT CASE WHEN %EXACT(po.orderStatus) = 'PartialShip' THEN po.uid END) AS part "
        _"FROM SC_Data.PurchaseOrder po JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = po.uid "
        _"LEFT JOIN (SELECT purchaseOrderLineId, SUM(quantityShipped) AS shipped FROM SC_Data.SupplyShipmentLine GROUP BY purchaseOrderLineId) s ON s.purchaseOrderLineId = l.uid "
        _"WHERE %EXACT(po.orderStatus) IN ('Open', 'PartialShip') AND po.requestedDeliveryDate < '2026-12-19' AND l.quantity > COALESCE(s.shipped, 0) GROUP BY po.supplierId")
    while rs.%Next() { set sql(rs.sid) = $lb(rs.pos, +rs.owed, rs.part) }
    set it = b.suppliers.%GetIterator(), part = 0
    while it.%GetNext(, .s) {
        set want = $get(sql(s.supplierId), $lb(0, 0, 0))
        do $$$AssertEquals(s.openPOsDueSoon, $lg(want, 1), s.name_": POs owed by Fri 18 Dec")
        do $$$AssertEquals(s.unitsOwedSoon, $lg(want, 2), s.name_": units owed")
        do $$$AssertEquals(s.partShippedDueSoon, $lg(want, 3), s.name_": part-shipped POs")
        set part = part + s.partShippedDueSoon
        set d = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).SupplierJson(s.supplierId, "2026-12-11"))
        set pi = d.openPOs.%GetIterator(), n = 0, u = 0
        while pi.%GetNext(, .p) { if p.dueSoon set n = n + 1, u = u + p.unitsLeft }
        do $$$AssertEquals(n_"/"_u, $lg(want, 1)_"/"_$lg(want, 2), s.name_": the sheet lists the same POs and units")
    }
    do $$$AssertEquals(part, 50, "50 part-shipped POs owe units by Fri 18 Dec")
    do $$$AssertEquals($lg(sql("SUP-0005"), 2), 3203, "Prairie owes 3,203 units")
}

/// One call rule: Cocoa Ridge (Watch) holds the overdue Candy Canes shipment and is called
/// first; then the Poor and Very poor suppliers that owe POs this week.
Method TestCallRule()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.actionItems.%GetIterator(), calls = ""
    while it.%GetNext(, .a) { if a.kind = "call" set calls = calls_$lb(a.ref) }
    do $$$AssertEquals($listtostring(calls), "SUP-0003,SUP-0005,SUP-0002", "who Sam calls, in order")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT supplierId FROM SC_Data.SupplyShipment WHERE uid %STARTSWITH 'd9882c88' AND deliveredDateTime IS NULL AND requestedTimeOfArrival < '2026-12-11'")
    do $$$AssertTrue(rs.%Next() && (rs.supplierId = "SUP-0003"), "the overdue Candy Canes shipment is Cocoa Ridge's")
}

/// Each late store order names what holds it up: SQL finds 31 of the 82 with a basket that
/// needs Candy Canes (the only part short on the shelf this week).
Method TestLateOrdersHeldUp()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(DISTINCT o.uid) AS n FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid "
        _"LEFT JOIN (SELECT salesOrderLineId, SUM(quantityShipped) AS shipped FROM SC_Data.SalesShipmentLine GROUP BY salesOrderLineId) s ON s.salesOrderLineId = l.uid "
        _"JOIN SC_Data.BOM m ON m.productId = l.productId AND m.itemId = 'PART001' AND (m.isAlternate IS NULL OR m.isAlternate NOT IN ('1', 'YES', 'Yes', 'true')) "
        _"WHERE %EXACT(o.orderStatus) IN ('Open', 'PartialShip') AND o.committedShipDate < '2026-12-11' AND l.quantity > COALESCE(s.shipped, 0)")
    do rs.%Next()
    do $$$AssertEquals(b.lateSalesOrders.heldByStock, rs.n, "late orders waiting on Candy Canes")
    do $$$AssertEquals(rs.n, 31)
}

/// The Candy Canes recommendation (cover.plan) on SQL's own numbers: the arrivals of PART001
/// due by Fri 18 Dec (shipments on their way and PO balances, by the PO date or a date from a
/// call), each counted with its supplier's lateness record, give the same chance that the
/// 104 short are in on the plan's day. One not due yet is in by day d as often as the
/// supplier's last 20 deliveries were (d - due) days late or less. An overdue one is never certain: N days overdue, it is
/// in by day d as often as the supplier's last 20 deliveries that were N or more days late
/// had come by N + (d - today) days late.
Method TestCoverPlanMatchesSQL()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set it = b.week.atRisk.%GetIterator(), p = ""
    while it.%GetNext(, .r) { if r.productId = "PART001" set p = r.coverPlan }
    do $$$AssertTrue($isobject(p), "Candy Canes have a recommendation")
    quit:'$isobject(p)
    set asof = $zdateh("2026-12-11", 3), by = asof + 7, gap = p.gap, n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT s.uid AS ref, s.supplierId AS sid, CAST(COALESCE(s.updatedEta, s.requestedTimeOfArrival, s.committedTimeOfArrival, s.estimatedTimeOfArrival) AS DATE) AS due, SUM(l.quantityShipped) AS q"
        _" FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId JOIN SC_Data.PurchaseOrderLine pl ON pl.uid = l.purchaseOrderLineId"
        _" WHERE pl.productId = 'PART001' AND %EXACT(s.status) = 'Shipped' AND s.deliveredDateTime IS NULL GROUP BY s.uid"
        _" UNION ALL SELECT po.uid, po.supplierId, CAST(COALESCE(po.committedDeliveryDate, po.requestedDeliveryDate) AS DATE), SUM(l.quantity - COALESCE((SELECT SUM(x.quantityShipped) FROM SC_Data.SupplyShipmentLine x WHERE x.purchaseOrderLineId = l.uid), 0))"
        _" FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder po ON po.uid = l.purchaseOrderId"
        _" WHERE l.productId = 'PART001' AND %EXACT(po.orderStatus) IN ('Open', 'PartialShip') AND l.quantity > COALESCE((SELECT SUM(x.quantityShipped) FROM SC_Data.SupplyShipmentLine x WHERE x.purchaseOrderLineId = l.uid), 0) GROUP BY po.uid")
    while rs.%Next() {
        continue:(rs.due = "")||(rs.due > by)
        set n = n + 1, units = $get(units) + rs.q
        if '$data(f(rs.sid)) set f(rs.sid) = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).SupplierJson(rs.sid, "2026-12-11")).forecast
        set a(n) = $lb(rs.q, rs.due, f(rs.sid).chanceLate / 100, $select(f(rs.sid).daysWhenLate < 1.5: 1, 1: (f(rs.sid).daysWhenLate + 0.5) \ 1), f(rs.sid).record.%ToJSON())
    }
    set it = p.arrivals.%GetIterator(), pn = 0, pu = 0
    while it.%GetNext(, .x) { set pn = pn + 1, pu = pu + x.quantity }
    do $$$AssertEquals(pn_"/"_pu, n_"/"_units, "arrivals by Fri 18 Dec: SQL's count and units")
    // The chance that what is in by the plan's day covers the gap: every way the arrivals can go.
    set day = $zdateh(p.inBy, 3), dist(0) = 1
    for i = 1:1:n {
        set $lb(q, due, late, days, rec) = a(i)
        if due < asof {
            set over = asof - due, all = 0, inby = 0, ri = ##class(%DynamicArray).%FromJSON(rec).%GetIterator()
            while ri.%GetNext(, .x) { if x >= over { set all = all + 1 set:(x - over)<=(day - asof) inby = inby + 1 } }
            set c = $select(all: inby / all, 1: 0)
        }
        else {
            // Not due yet: in by day d as often as the supplier's last 20 were (d - due) days late or less.
            set all = 0, inby = 0, ri = ##class(%DynamicArray).%FromJSON(rec).%GetIterator()
            while ri.%GetNext(, .x) { set all = all + 1 set:x<=(day - due) inby = inby + 1 }
            set c = $select(all: inby / all, 1: 0)
        }
        continue:'c
        kill new set got = ""
        for { set got = $order(dist(got), 1, w) quit:got=""  set new(got) = $get(new(got)) + (w * (1 - c)), to = $select(got + q > gap: gap, 1: got + q), new(to) = $get(new(to)) + (w * c) }
        kill dist merge dist = new
    }
    do $$$AssertEquals(p.chance, $get(dist(gap)) * 100 + 0.000000001 \ 1, "chance the 104 are in by "_p.inBy)
    do $$$AssertEquals(p.chance_"/"_p.inBy_"/"_p.order, "94/2026-12-12/0", "94% likely by Sat 12 Dec, no extra order")
}

/// A short pick plan names what to chase, by PO, earliest first (lots/next arrivals).
Method TestShortPickNamesThePO()
{
    set out = ##class(Packline.Test.API).Call("GET", "/lots/next?item=PART004&qty=1000", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals(out.shortfall, 767)
    do $$$AssertTrue($isobject(out.arrivals) && (out.arrivals.%Size() > 0), "arrivals to chase")
    if $isobject(out.arrivals) && out.arrivals.%Size() {
        do $$$AssertEquals(out.arrivals.%Get(0).ref, "2 Dec PO ($360) by FedEx", "the first, by its PO's day and value and its carrier (two FedEx shipments of 2 Dec POs due Fri 11 Dec, told apart by value)")
    }
}

/// Another date is a preview: that day's numbers, without SCO's KPIs (posted for today)
/// and without the status of any SCO issue.
Method TestPreviewHasNoKpisOrStatuses()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-14"))
    do $$$AssertEquals(b.asof, "2026-12-14")
    do $$$AssertEquals(b.lateSalesOrders.count, 127)
    do $$$AssertEquals(b.kpis, "")
    set it = b.actionItems.%GetIterator()
    while it.%GetNext(, .a) { do $$$AssertEquals(a.status, "", a.kind_": no SCO status in a preview") }
}

Method TestKpiLoads()
{
    set kpi = ##class(Packline.KPI.Warehouse).%New()
    do $$$AssertStatusOK(kpi.%OnLoadKPI())
    do $$$AssertEquals(kpi.%data(1, "LateStoreOrders"), 82)
}

/// The damp-air line points at the issue SCO's KPI raised for the spell (an SCO uid): its
/// status on the board is that issue's, and the plan card's severity is the issue's too, so
/// Plan and Issues show the same badge.
Method TestDampLineTakesItsScoIssue()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 1))
    set it = b.actionItems.%GetIterator(), item = ""
    while it.%GetNext(, .a) { set:a.kind="damp" item = a }
    if '$isobject(item) do $$$LogMessage("no damp spell ahead in this forecast: nothing to compare") quit
    set uid = item.uid
    &sql(SELECT status, severity INTO :status, :sev FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(SQLCODE, 0, "the damp line's uid is an SCO issue")
    do $$$AssertEquals(item.status, status, "its status is the SCO issue's")
    set it = b.cards.%GetIterator()
    while it.%GetNext(, .c) { if c.kind = "damp" do $$$AssertEquals(c.severity, sev, "the card's severity is the SCO issue's") }
    // The plan's order: High (severity 1, as in SCO) before the rest, card by card.
    set it = b.cards.%GetIterator(), last = 0, order = ""
    while it.%GetNext(, .c) { do $$$AssertTrue(c.severity >= last, "card "_c.kind_" after severity "_last) set last = c.severity, order = order_$lb(c.kind) }
    // The late store orders are past SCO's LateStoreOrders warning (82 against 50): High, and
    // first of the High cards (board.PRIORITY), then the mark-down, High at StockExpiringRate's.
    do $$$AssertEquals($lg(order, 1)_" "_$lg(order, 2), "late expiring", "the late orders and the mark-down, both High, come first")
}


/// Panel 60: the stock, order and supplier cubes count for one day. When today moves on (with
/// --today, at midnight) the hourly service builds them again (LotIssues.RefreshCubes), so SCO's
/// KPIs and the dashboard follow the Plan; on the same day it builds nothing.
Method TestCubesFollowTheDay()
{
    set was = $get(^Packline("CubesAsOf"))
    set ^Packline("CubesAsOf") = "2000-01-01"
    do $$$AssertStatusOK(##class(Packline.LotIssues).RefreshCubes(.rebuilt))
    do $$$AssertEquals(rebuilt, 1, "a new day: the cubes are built again")
    do $$$AssertEquals(^Packline("CubesAsOf"), ##class(Packline.Today).Date(), "for today")
    do $$$AssertStatusOK(##class(Packline.LotIssues).RefreshCubes(.again))
    do $$$AssertEquals(again, 0, "the same day: nothing to build")
    set:was'="" ^Packline("CubesAsOf") = was
}

}

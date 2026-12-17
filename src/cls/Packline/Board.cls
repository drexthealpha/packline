/// Sam's Monday board, computed inside IRIS with Embedded Python. The rules live in the
/// `packline` Python package (src/python/packline), the same code the tests run against
/// the contest CSV files; here it reads SC_Data instead. With sco=1 (the screens) it also
/// reads back from SCO: the OTIF counts of the SupplierOTIF KPI, the values of
/// Packline's eight Business KPIs, and the status of each line's SCO issue. SCO's KPIs,
/// issues and calls are for today (Packline.Today: the snapshot, Fri 11 Dec, or the clock's
/// date with ./setup.sh --today) only: another date is a
/// preview of that day's numbers, computed from SC_Data without SCO.
Class Packline.Board
{

ClassMethod Json(asof As %String = "2026-12-11", sco As %Boolean = 1) As %String [ Language = python ]
{
    import json
    import re
    import iris
    from packline import alerts, board, scdata, weather, zones
    from packline import issues as lines

    data = scdata.load(iris)
    today = iris.cls("Packline.Today").Date()      # the snapshot, or the clock's date (--today)
    sco = sco and board.to_date(asof).isoformat() == today
    try:
        hum = iris.cls("Packline.Humidity")
        rows = json.loads(hum.Rows())
        t = int(hum.Threshold())
        now = hum.Now()
        humidity = weather.summary(rows, t, since=now[:11] + "00:00", inside_c=float(hum.TempC()),
                                   outdoor_issue=bool(hum.OutdoorIssue()))
        humidity["state"] = alerts.state_at(rows, now, t)
        humidity["dehumidifier"] = bool(hum.Dehumidifier())   # Sam's setting: the estimate is likely high
        humidity["now"] = now
        # The spells ahead, each with the SCO issue that stands for it (found by its window).
        humidity["spells"] = weather.spells_ahead(rows, t, now)
        issues = json.loads(hum.Issues())
        whole = [i for i in issues if i.get("zoneId") in (None, zones.ESTIMATE)]
        for s in humidity["spells"]:
            s["issue"] = weather.issue_of(s, whole)
        # Which hours come from where, and the spells the zone sensors measured (each an issue
        # of SCO's KPI WarehouseHumidityHigh, as the forecast's are): Packline.Humidity.Json.
        h = json.loads(hum.Json())
        humidity["basis"], humidity["measured"] = h.get("basis"), h.get("measured") or []
        # Each measured spell's SCO issue status: a closed one no longer leads the card.
        status = {i["uid"]: i["status"] for i in issues}
        for m in humidity["measured"]:
            m["issueStatus"] = status.get(m.get("issue"))
        humidity["fit"] = h.get("fit")         # each zone's fitted inside temperature (packline.fit)
        humidity["fromReadings"] = h.get("fromReadings")   # real readings first (zones.from_readings)
        humidity["source"] = hum.Source() or None           # "nws" live, "mock" recorded
        g = iris.gref("^Packline")
        humidity["fetchedAt"] = g["WeatherFetched"] or None  # UTC, when Packline fetched it
        humidity["issuedAt"] = g["WeatherIssued"] or None    # when the weather service issued it
        # Live: the real date the forecast is for, shown beside the contest's today.
        humidity["realDay"] = (weather.real_day(g["WeatherShift"]) if humidity["source"] == "nws"
                               and not iris.cls("Packline.Today").Clock() else None)
    except Exception as exc:  # no readings yet: the board still answers
        humidity = {"error": str(exc)}
    otif, kpis, errors = None, None, []
    if sco:
        api = iris.cls("Packline.SCO")
        try:
            otif = json.loads(api.SupplierOTIF()._ToJSON())
        except Exception as exc:
            errors.append("OTIF KPI: " + str(exc))
        try:
            kpis = json.loads(api.Kpis()._ToJSON())
        except Exception as exc:
            errors.append("KPI values: " + str(exc))
        try:
            revenue = json.loads(api.KpiBreakdown("RevenueByBasket", "basket")._ToJSON())
        except Exception as exc:
            revenue = None
            errors.append("revenue KPI: " + str(exc))
    # The damp-air card: the forecast for the hours ahead; zone sensors, once connected, for
    # past and current hours, where a zone has a reading (its spells are listed on the card).
    # The plan's lines are "DO-" issues; a test's own, in its sandbox (Packline.Actions.Line).
    lines.LINE = iris.cls("Packline.Actions").Line()
    call_prefix = iris.cls("Packline.Actions").CallPrefix()    # CALL-, or a test's CALLTEST-
    b = board.monday_board(data, asof, humidity, otif=otif,
                           window=int(iris.cls("Packline.Lots").Window()),
                           basket_near_dated=bool(int(iris.cls("Packline.Lots").BasketNearDated())))
    b["kpis"] = kpis
    if sco and revenue:
        board.apply_revenue(b["revenue"], {k: v["value"] for k, v in revenue.items()}, "SCO KPI RevenueByBasket")
    if sco:
        status = json.loads(iris.cls("Packline.Actions").Statuses()._ToJSON())
        # The expiring line ("mark them down") stands for SCO's own mark-down issues: the ones
        # its StockExpiringRate KPI raised for the lots the card names, this week's (1 to 7
        # days left). Done closes those; the later weeks' lots stay open on Issues.
        lots = {l["lotId"] for l in b["expiring"]["markdown"] if l.get("week") == "1-7"}
        # One per lot: its open issue, else its first (a second one SCO raised is closed by
        # Packline.LotIssues.Dedupe).
        one = {}
        for r in iris.sql.exec("SELECT uid, impactedObjectId, status, resolutionNote FROM SC_Data.Issue"
                               " WHERE triggerType = 'KPI' AND triggerObjectId = 'StockExpiringRate' ORDER BY ID"):
            if r[1] in lots and (r[1] not in one or (one[r[1]][2] == "closed" and r[2] != "closed")):
                one[r[1]] = r
        kpi = list(one.values())
        status.update({r[0]: {"status": r[2], "note": r[3]} for r in kpi})
        for a in b["actionItems"]:
            if a["kind"] == "expiring":
                a["uids"] = [r[0] for r in kpi]
                a["uid"] = a["uids"][0] if a["uids"] else None
        # A line that points at an issue SCO raised itself (a damp spell's, from its KPI) has
        # an SCO uid Statuses() does not list: its status and note come from that issue.
        for u in {u for a in b["actionItems"] for u in a["uids"]} - set(status):
            for r in iris.sql.exec("SELECT status, resolutionNote FROM SC_Data.Issue WHERE uid = ?", u):
                status[u] = {"status": r[0], "note": r[1]}
        # A call line whose close runs in the background (Packline.Actions.DoneSoon) counts as closed.
        acts = iris.cls("Packline.Actions")
        for u in {u for a in b["actionItems"] for u in a["uids"]}:
            if u in status and acts.Closing(u):
                status[u] = dict(status[u], status="closed")
        # A line is done when every SCO issue it stands for is closed.
        for a in b["actionItems"]:
            sts = [status.get(u) or {} for u in a["uids"]]
            a["status"] = "closed" if sts and all(x.get("status") == "closed" for x in sts) else (sts[0].get("status") or None)
            a["note"] = sts[0].get("note") if sts else None
        # The answers each call has had so far (Packline.Actions.Answer): a call line stays open
        # until every order it asks about has one, so the card counts suppliers still to answer.
        counts = json.loads(iris.cls("Packline.Actions").AnswerCounts(today))
        answered = {s["supplierId"]: int(counts.get(s["supplierId"], 0)) for s in b["suppliers"]}
        b["callAnswers"] = answered
        # The supplier card counts only the calls still open (a call line closes once answered).
        board.calls_logged(b)
        # The last call logged per supplier, from the closed call lines in SCO.
        for s in b["suppliers"]:
            calls = [dict(v, uid=k) for k, v in status.items() if v.get("status") == "closed"
                     and (k.endswith("-call-" + s["supplierId"]) or k.startswith(call_prefix) and ("-" + s["supplierId"] + "-") in k)]
            calls.sort(key=lambda c: c.get("closed") or "")
            # "when" is Packline's day the call was logged on (its line's uid holds it: DO-<day>-
            # call-..., CALL-<day>-...), as every page counts days; "loggedAt", the server's clock.
            s["lastCall"] = ({"when": re.search(r"\d{4}-\d{2}-\d{2}", calls[-1]["uid"]).group(0)
                              if re.search(r"\d{4}-\d{2}-\d{2}", calls[-1]["uid"]) else today,
                              "loggedAt": calls[-1].get("closed"), "note": calls[-1].get("note")} if calls else None)
            # One rule for "who to call" on Monday and Suppliers: called today, every order it
            # asks about answered (its call line closed); a supplier with no call line, called.
            line = status.get(lines.LINE + today + "-call-" + s["supplierId"])
            s["called"] = (line.get("status") == "closed" if line
                           else any(c["uid"].startswith(call_prefix + today + "-") for c in calls))
            s["asked"] = s["openPOsDueSoon"] + s["overdueInTransit"]
            s["answered"] = answered.get(s["supplierId"], 0)
    if errors:
        b["scoErrors"] = errors
    b["today"] = today
    return json.dumps(b)
}

/// What arrives for one item, earliest first, until it covers `qty` (a pick plan's
/// shortfall): board.arrivals_for, the arrivals card 1 counts, each named by its PO.
ClassMethod ArrivalsJson(item As %String, asof As %String, qty As %Numeric) As %String [ Language = python ]
{
    import json
    import iris
    from packline import board, issues, scdata
    issues.LINE = iris.cls("Packline.Actions").Line()

    return json.dumps(board.arrivals_for(scdata.load(iris), item, asof, float(qty)))
}

/// One supplier's late deliveries, overdue shipments and open POs (the supplier sheet).
ClassMethod SupplierJson(supplierId As %String, asof As %String = "2026-12-11") As %String [ Language = python ]
{
    import json
    import iris
    from packline import board, issues, scdata
    issues.LINE = iris.cls("Packline.Actions").Line()

    d = board.supplier_detail(scdata.load(iris), supplierId, asof)
    # The answers its calls have had today (a date, or "onTime"), by full ref.
    d["answers"] = json.loads(iris.cls("Packline.Actions").Answers(supplierId)._ToJSON())
    return json.dumps(d)
}

/// A what-if for the week (packline.packweek.whatif): one arrival comes `days` late, and
/// which store orders then miss their ship date. arrival "": the arrivals that can be
/// delayed instead ({"choices": [...]}). "" for an arrival not among them.
ClassMethod WhatIfJson(asof As %String, arrival As %String = "", days As %Integer = 1) As %String [ Language = python ]
{
    import json
    import iris
    from packline import packweek, scdata

    data = scdata.load(iris)
    window = int(iris.cls("Packline.Lots").Window())
    if not arrival:
        return json.dumps({"asof": asof, "choices": packweek.whatif_choices(data, asof, window=window)})
    r = packweek.whatif(data, asof, arrival, int(days), window=window)
    return json.dumps(r) if r else ""
}

/// Where to order qty units of an item short on the shelf (packline.packweek.order_choice), as
/// JSON, or "" when no supplier has delivered it.
ClassMethod OrderChoiceJson(item As %String, asof As %String, qty As %Integer) As %String [ Language = python ]
{
    import json
    import iris
    from packline import packweek, scdata
    c = packweek.order_choice(scdata.load(iris), item, asof, int(qty))
    return json.dumps(c) if c else ""
}

}

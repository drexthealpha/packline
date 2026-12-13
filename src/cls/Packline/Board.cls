/// Sam's Monday board, computed inside IRIS with Embedded Python. The rules live in the
/// `packline` Python package (src/python/packline), the same code the tests run against
/// the contest CSV files; here it reads SC_Data instead. With sco=1 (the screens) it also
/// reads back from SCO: the on-time counts of the SupplierOnTimeRate KPI, the values of
/// Packline's seven Business KPIs, and the status of each line's SCO issue.
Class Packline.Board
{

ClassMethod Json(asof As %String = "2026-12-11", sco As %Boolean = 1) As %String [ Language = python ]
{
    import json
    import iris
    from packline import alerts, board, scdata, weather

    data = scdata.load(iris)
    try:
        hum = iris.cls("Packline.Humidity")
        rows = json.loads(hum.Rows())
        t = int(hum.Threshold())
        now = hum.Now()
        humidity = weather.summary(rows, t, since=now[:11] + "00:00", inside_c=float(hum.InsideC()),
                                   outdoor_issue=bool(hum.OutdoorIssue()))
        humidity["state"] = alerts.state_at(rows, now, t)
        humidity["now"] = now
        # The spells ahead, each with the SCO issue that stands for it (found by its window).
        humidity["spells"] = weather.spells_ahead(rows, t, now)
        issues = json.loads(hum.Issues())
        for s in humidity["spells"]:
            s["issue"] = weather.issue_of(s, issues)
        src = list(iris.sql.exec("SELECT TOP 1 source FROM Packline.HumidityReading ORDER BY readingTime DESC"))
        humidity["source"] = src[0][0] if src else None     # "nws" live, "mock" recorded
        g = iris.gref("^Packline")
        humidity["fetchedAt"] = g["WeatherFetched"] or None  # UTC, when Packline fetched it
        humidity["issuedAt"] = g["WeatherIssued"] or None    # when the weather service issued it
    except Exception as exc:  # no readings yet: the board still answers
        humidity = {"error": str(exc)}
    on_time, kpis, errors = None, None, []
    if sco:
        api = iris.cls("Packline.SCO")
        try:
            on_time = json.loads(api.SupplierOnTime()._ToJSON())
        except Exception as exc:
            errors.append("on-time KPI: " + str(exc))
        try:
            kpis = json.loads(api.Kpis()._ToJSON())
        except Exception as exc:
            errors.append("KPI values: " + str(exc))
        try:
            revenue = json.loads(api.KpiBreakdown("RevenueByBasket", "basket")._ToJSON())
        except Exception as exc:
            revenue = None
            errors.append("revenue KPI: " + str(exc))
    try:   # Packline's own dataset: a damp spell in a storage zone becomes a "Do first" line
        zone_summary = json.loads(iris.cls("Packline.Zones").Json())
    except Exception as exc:
        zone_summary = None
        errors.append("zone sensors: " + str(exc))
    b = board.monday_board(data, asof, humidity, on_time=on_time, zones=zone_summary)
    b["kpis"] = kpis
    # SCO's KPIs are posted for the data date only; the screens label them when asof differs.
    b["kpisPostedFor"] = board.SNAPSHOT if kpis is not None else None
    if sco and revenue:
        board.apply_revenue(b["revenue"], {k: v["value"] for k, v in revenue.items()}, "SCO KPI RevenueByBasket")
    if sco:
        status = json.loads(iris.cls("Packline.Actions").Statuses()._ToJSON())
        # A line is done when every SCO issue it stands for is closed.
        for a in b["actionItems"]:
            sts = [status.get(u) or {} for u in a["uids"]]
            a["status"] = "closed" if sts and all(x.get("status") == "closed" for x in sts) else (sts[0].get("status") or None)
            a["note"] = sts[0].get("note") if sts else None
        # The last call logged per supplier, from the closed call lines in SCO.
        for s in b["suppliers"]:
            calls = [dict(v, uid=k) for k, v in status.items() if v.get("status") == "closed"
                     and (k.endswith("-call-" + s["supplierId"]) or k.startswith("CALL-") and ("-" + s["supplierId"] + "-") in k)]
            calls.sort(key=lambda c: c.get("closed") or "")
            s["lastCall"] = {"when": calls[-1].get("closed"), "note": calls[-1].get("note")} if calls else None
            # One rule for "who to call" on Monday and Suppliers: a call counts for the day it
            # was logged for (its uid carries that day), as the day's Monday call line does.
            day = board.to_date(asof).isoformat()
            s["called"] = any(c["uid"].startswith(("DO-" + day + "-", "CALL-" + day + "-")) for c in calls)
    if errors:
        b["scoErrors"] = errors
    return json.dumps(b)
}

/// One supplier's late deliveries, overdue shipments and open POs (the supplier sheet).
ClassMethod SupplierJson(supplierId As %String, asof As %String = "2026-12-11") As %String [ Language = python ]
{
    import json
    import iris
    from packline import board, scdata

    return json.dumps(board.supplier_detail(scdata.load(iris), supplierId, asof))
}

}

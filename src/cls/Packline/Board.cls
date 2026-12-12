/// Sam's Monday board, computed inside IRIS with Embedded Python. The rules live in the
/// `packline` Python package (src/python/packline), the same code the tests run against
/// the contest CSV files; here it reads SC_Data instead. With sco=1 (the screens) it also
/// reads back from SCO: the on-time counts of the SupplierOnTimeRate KPI, the values of
/// Packline's three Business KPIs, and the status of each line's SCO issue.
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
        humidity = weather.summary(rows, t, since=now[:11] + "00:00", inside_c=float(hum.InsideC()))
        humidity["state"] = alerts.state_at(rows, now, t)
        humidity["now"] = now
        src = list(iris.sql.exec("SELECT TOP 1 source FROM Packline.HumidityReading ORDER BY readingTime DESC"))
        humidity["source"] = src[0][0] if src else None     # "nws" live, "mock" recorded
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
    b = board.monday_board(data, asof, humidity, on_time=on_time)
    b["kpis"] = kpis
    if sco:
        status = json.loads(iris.cls("Packline.Actions").Statuses()._ToJSON())
        for a in b["actionItems"]:
            st = status.get(a["uid"]) or {}
            a["status"] = st.get("status")
            a["note"] = st.get("note")
        # The last call logged per supplier, from the closed call lines in SCO.
        for s in b["suppliers"]:
            calls = [dict(v, uid=k) for k, v in status.items() if v.get("status") == "closed"
                     and (k.endswith("-call-" + s["supplierId"]) or k.startswith("CALL-") and ("-" + s["supplierId"] + "-") in k)]
            calls.sort(key=lambda c: c.get("closed") or "")
            s["lastCall"] = {"when": calls[-1].get("closed"), "note": calls[-1].get("note")} if calls else None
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

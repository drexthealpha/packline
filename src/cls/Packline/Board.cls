/// Sam's Monday board, computed inside IRIS with Embedded Python. The rules live in the
/// `packline` Python package (src/python/packline), the same code the tests run against
/// the contest CSV files; here it reads SC_Data instead.
Class Packline.Board
{

ClassMethod Json(asof As %String = "2026-12-11") As %String [ Language = python ]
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
        humidity = weather.summary(rows, t, since=now[:11] + "00:00")
        humidity["state"] = alerts.state_at(rows, now, t)
    except Exception as exc:  # no readings yet: the board still answers
        humidity = {"error": str(exc)}
    return json.dumps(board.monday_board(data, asof, humidity))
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

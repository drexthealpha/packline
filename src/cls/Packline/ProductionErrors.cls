/// Error stats for the namespace's production (SCO's own hosts and Packline's hourly service):
/// errors and warnings from the event log, grouped by component and kind, out of the
/// messages sent in the same days. InterSystems Ideas DPI-I-772, "Add an error stats
/// visualizer (graph, dashboard or KPI) to production interface"; the grouping is in
/// src/python/packline/errstats.py. GET /packline/production/errors: the For IT page shows the counts by kind,
/// the Weather page one plain line on whether the damp-air warning is current.
Class Packline.ProductionErrors
{

/// The component a failed forecast fetch is logged under, from the hourly service or the
/// "Check the forecast now" button alike.
Parameter SERVICE = "Packline.HumidityService";

/// Logs an error in the production's event log under the hourly service's name, as the
/// service itself does when it runs. Used by the button, which runs outside the production.
ClassMethod LogFetchError(text As %String)
{
    new %Ensemble
    set %Ensemble("ConfigName") = ..#SERVICE
    do ##class(Ens.Util.Log).LogError("Packline.Humidity", "Check", text)
}

/// A fault after the forecast came in (SCO's issues), logged as a warning of the same service:
/// not a failed weather check.
ClassMethod LogIssueWarning(text As %String)
{
    new %Ensemble
    set %Ensemble("ConfigName") = ..#SERVICE
    do ##class(Ens.Util.Log).LogWarning("Packline.Humidity", "Check", text)
}

/// The last `days` days (UTC, as the event log keeps its times), as JSON.
ClassMethod Json(days As %Integer = 7) As %String [ Language = python ]
{
    import iris, json
    from datetime import datetime, timedelta, timezone
    from packline import errstats
    days = int(days)
    since = (datetime.now(timezone.utc) - timedelta(days=days)).strftime("%Y-%m-%d %H:%M:%S")
    # Type: 2 error, 3 warning (Ens.DataType.LogType).
    entries = [{"component": r[0], "type": "error" if int(r[1]) == 2 else "warning", "text": r[2],
                "time": str(r[3])[:19]}
               for r in iris.sql.exec("SELECT ConfigName, Type, Text, TimeLogged FROM Ens_Util.Log "
                                      "WHERE Type IN (2, 3) AND TimeLogged >= ?", since)]
    n, bad = next(iter(iris.sql.exec("SELECT COUNT(*), SUM(CASE WHEN IsError = 1 THEN 1 ELSE 0 END) "
                                     "FROM Ens.MessageHeader WHERE TimeCreated >= ?", since)))
    # When a forecast last came in (UTC): failures after it mean the damp-air warning rests on an
    # older forecast, which the Weather page tells Sam in plain words (errstats.weather_check).
    fetched = iris.gref("^Packline")["WeatherFetched"] or None
    out = errstats.stats(entries, int(n or 0), int(bad or 0), days, fetched)
    out["production"] = iris.cls("Ens.Director").GetActiveProductionName()
    return json.dumps(out)
}

}

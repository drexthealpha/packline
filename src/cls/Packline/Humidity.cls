/// Task 3: ingest the hourly humidity forecast for the warehouse from the US National
/// Weather Service, and open one SCO issue per damp spell (consecutive hours at or above
/// the threshold for at least three hours).
/// Settings (globals, so Sam can change them without a deploy):
///   ^Packline("HumidityThreshold")  default 85 (% outdoor relative humidity)
///   ^Packline("WeatherBase")        another server answering the same paths (the offline mock)
Class Packline.Humidity
{

Parameter LOCATION = "LOC-WARE-001";

Parameter KPI = "WarehouseHumidityHigh";

ClassMethod Threshold() As %Integer
{
    quit +$get(^Packline("HumidityThreshold"), 85)
}

/// Fetch, store, raise. raised returns the number of new issues.
ClassMethod Check(Output raised As %Integer) As %Status
{
    set raised = 0, sc = $$$OK
    try {
        do ..Ingest()
        set raised = ..RaiseIssues()
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Fetches the forecast and upserts Packline.HumidityReading. Returns rows stored.
ClassMethod Ingest() As %Integer [ Language = python ]
{
    import iris
    from packline import weather
    base = iris.gref("^Packline")["WeatherBase"] or None
    rows = weather.readings(weather.fetch(base=base))
    loc = iris.cls("Packline.Humidity")._GetParameter("LOCATION")
    for r in rows:
        ts = r["time"].replace("T", " ") + ":00"
        iris.sql.exec("DELETE FROM Packline.HumidityReading WHERE locationId = ? AND readingTime = ?", loc, ts)
        iris.sql.exec("INSERT INTO Packline.HumidityReading (locationId, readingTime, rh, tempC, rainPct, source) "
                      "VALUES (?, ?, ?, ?, ?, ?)", loc, ts, r["rh"], r["tempC"], r["rainPct"],
                      "mock" if base else "nws")
    return len(rows)
}

/// Readings of the warehouse, oldest first, as rows the packline package reads.
ClassMethod Rows() As %String [ Language = python ]
{
    import iris, json
    loc = iris.cls("Packline.Humidity")._GetParameter("LOCATION")
    rows = [{"time": r[0], "rh": r[1], "tempC": r[2], "rainPct": r[3]} for r in iris.sql.exec(
        "SELECT TO_CHAR(readingTime,'YYYY-MM-DD\"T\"HH24:MI'), rh, tempC, rainPct "
        "FROM Packline.HumidityReading WHERE locationId = ? ORDER BY readingTime", loc)]
    return json.dumps(rows)
}

/// The current hour at the warehouse (Eastern Standard Time all through the season).
ClassMethod Now() As %String [ Language = python ]
{
    from datetime import datetime, timedelta, timezone
    return (datetime.now(timezone.utc) - timedelta(hours=5)).strftime("%Y-%m-%dT%H:00")
}

/// One issue per damp spell that has not ended yet; a spell already raised (same uid)
/// is not raised twice. Returns the number of new issues.
ClassMethod RaiseIssues() As %Integer [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    threshold = int(me.Threshold())
    rows = json.loads(me.Rows())
    raised = 0
    for s in weather.damp_spells(rows, threshold, since=me.Now()[:11] + "00:00"):
        if s["end"] < me.Now():
            continue
        uid = "HUM-" + me._GetParameter("LOCATION") + "-" + s["start"].replace(":", "")
        if me.IssueExists(uid):
            continue
        text = (f"Humidity at or above {threshold} percent from {s['start']} to {s['end']} "
                f"({s['hours']} h, peak {s['peak']} percent). Check the draftier parts of the "
                f"warehouse and cover soft goods.")
        sev = 1 if s["peak"] >= 95 else 2
        me.NewIssue(uid, text, sev, "Location", me._GetParameter("LOCATION"), me._GetParameter("KPI"))
        raised += 1
    return raised
}

ClassMethod IssueExists(uid As %String) As %Boolean
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid = :uid)
    quit (SQLCODE=0) && (n>0)
}

/// Writes an issue through SC.Data.Issue. SCO's data API refuses an issue without
/// impactedObjectType and impactedObjectId. triggerType KPI with the KPI's name puts the
/// issue under that KPI in SCO's issue views.
ClassMethod NewIssue(uid As %String, description As %String, severity As %Integer, objectType As %String, objectId As %String, kpi As %String) As %Status
{
    set issue = ##class(SC.Data.Issue).%New()
    set issue.uid = uid
    set issue.description = description
    set issue.impactedObjectType = objectType
    set issue.impactedObjectId = objectId
    set issue.triggerType = "KPI"
    set issue.triggerObjectId = kpi
    set issue.severity = severity
    quit issue.%Save()
}

/// Readings, the alert state now, and the damp spells, for the screen.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import alerts, weather
    me = iris.cls("Packline.Humidity")
    t = int(me.Threshold())
    rows = json.loads(me.Rows())
    now = me.Now()
    return json.dumps({"location": me._GetParameter("LOCATION"), "threshold": t, "now": now,
                       "state": alerts.state_at(rows, now, t), "readings": rows,
                       "spells": weather.damp_spells(rows, t, since=now[:11] + "00:00")})
}

}

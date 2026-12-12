/// Task 3: ingest the hourly forecast for the warehouse from the US National Weather
/// Service, and open one SCO issue per damp spell: three hours or more in a row in which
/// the outdoor air, once at the warehouse's own temperature, would be at the threshold
/// humidity or above (the rule is in src/python/packline/weather.py).
/// Settings (globals, so Sam can change them without a deploy):
///   ^Packline("HumidityThreshold")  default 60 (% humidity inside the warehouse)
///   ^Packline("WarehouseTempC")     default 15 (the warehouse's air temperature, C)
///   ^Packline("WeatherBase")        another server answering the same paths (the offline mock)
Class Packline.Humidity
{

Parameter LOCATION = "LOC-WARE-001";

Parameter KPI = "WarehouseHumidityHigh";

ClassMethod Threshold() As %Integer
{
    quit +$get(^Packline("HumidityThreshold"), 60)
}

ClassMethod InsideC() As %Numeric
{
    quit +$get(^Packline("WarehouseTempC"), 15)
}

/// Fetch, store, raise. raised returns the number of new issues.
ClassMethod Check(Output raised As %Integer) As %Status
{
    set raised = 0, sc = $$$OK
    try {
        do ..Ingest()
        set raised = ..RaiseIssues()
        // A few hundred rows: rebuilding is quicker to reason about than syncing.
        if ##class(%DeepSee.Utils).%CubeExists("PacklineHumidity") {
            $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube("PacklineHumidity", 0, 0))
        }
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
    me = iris.cls("Packline.Humidity")
    inside = float(me.InsideC())
    rows = weather.readings(weather.fetch(base=base), inside)
    if not rows:
        raise RuntimeError("the weather source answered with no hourly readings")
    loc = me._GetParameter("LOCATION")
    for r in rows:
        ts = r["time"].replace("T", " ") + ":00"
        # One statement per hour: a newer forecast replaces the older one on the unique
        # (locationId, readingTime) index. (A DELETE that finds no row returns SQLCODE 100,
        # which Embedded Python raises as an error.)
        iris.sql.exec("INSERT OR UPDATE INTO Packline.HumidityReading (locationId, readingTime, rh, tempC, dewC, inRH, rainPct, source) "
                      "VALUES (?, ?, ?, ?, ?, ?, ?, ?)", loc, ts, r["rh"], r["tempC"], r["dewC"], r["inRH"],
                      r["rainPct"], "mock" if base else "nws")
    return len(rows)
}

/// Readings of the warehouse, oldest first, as rows the packline package reads.
ClassMethod Rows() As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    loc = me._GetParameter("LOCATION")
    inside = float(me.InsideC())
    # TO_CHAR takes no quoted literal, so the "T" is put in here. inRH is worked out
    # again from the dew point, so a new warehouse temperature counts at once.
    rows = [{"time": r[0].replace(" ", "T"), "rh": r[1], "tempC": r[2],
             "dewC": None if r[3] is None else float(r[3]),
             "inRH": weather.inside_rh(None if r[3] is None else float(r[3]), inside), "rainPct": r[4]}
            for r in iris.sql.exec(
        "SELECT TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), rh, tempC, dewC, rainPct "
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
    # Read into locals first: a class-method call made inside the argument list of another
    # call on the same class proxy fails with "Class not found" on this release.
    loc = me._GetParameter("LOCATION")
    kpi = me._GetParameter("KPI")
    threshold = int(me.Threshold())
    inside = float(me.InsideC())
    rows = json.loads(me.Rows())
    raised = 0
    for s in weather.damp_spells(rows, threshold, since=me.Now()[:11] + "00:00"):
        if s["end"] < me.Now():
            continue
        uid = "HUM-" + loc + "-" + s["start"].replace(":", "")
        if me.IssueExists(uid):
            continue
        text = weather.issue_text(s, threshold, inside)
        sev = 1 if s["peak"] >= 80 else 2
        sc = me.NewIssue(uid, text, sev, "Location", loc, kpi, "Warehouse floor",
                         "Before " + weather.plain.at(s["start"]) + ": shut the dock doors, cover candy and cookies.")
        status = iris.cls("%SYSTEM.Status")
        if not status.IsOK(sc):
            raise RuntimeError(status.GetErrorText(sc))
        raised += 1
    return raised
}

ClassMethod IssueExists(uid As %String) As %Boolean
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid = :uid)
    quit (SQLCODE=0) && (n>0)
}

/// Raises an issue through SCO's issue API (Packline.SCO). SCO refuses an issue without
/// impactedObjectType and impactedObjectId. triggerType KPI with the KPI's name puts the
/// issue under that KPI in SCO's issue views. SCO keeps at most 128 characters of
/// description, so it is cut here. issueData carries who acts and what they do next.
ClassMethod NewIssue(uid As %String, description As %String, severity As %Integer, objectType As %String, objectId As %String, kpi As %String, owner As %String = "Sam", nextStep As %String = "") As %Status
{
    set data = {"owner":(owner), "nextStep":($extract(nextStep, 1, 400)), "raisedBy":"Packline"}
    quit ##class(Packline.SCO).CreateIssue({
        "uid":(uid), "description":($extract(description, 1, 128)), "severity":(severity),
        "impactedObjectType":(objectType), "impactedObjectId":(objectId),
        "triggerType":"KPI", "triggerObjectId":(kpi), "issueData":(data.%ToJSON())})
}

/// Readings, the alert state now, and the damp spells, for the screen.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import alerts, weather
    me = iris.cls("Packline.Humidity")
    t = int(me.Threshold())
    inside = float(me.InsideC())
    rows = json.loads(me.Rows())
    now = me.Now()
    src = iris.sql.exec("SELECT TOP 1 source FROM Packline.HumidityReading ORDER BY readingTime DESC")
    source = next(iter(src), [None])[0]
    return json.dumps({"location": me._GetParameter("LOCATION"), "threshold": t, "now": now,
                       "rule": weather.rule(t, inside), "source": source,
                       "outdoor": weather.outdoor_high(rows, now[:11] + "00:00", threshold=t),
                       "state": alerts.state_at(rows, now, t), "readings": rows,
                       "spells": weather.damp_spells(rows, t, since=now[:11] + "00:00")})
}

}

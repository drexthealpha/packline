/// Task 3: ingest the hourly forecast for the warehouse from the US National Weather
/// Service, and open one SCO issue per damp spell: three hours or more in a row in which
/// the outdoor air, once at the warehouse's own temperature, would be at the threshold
/// humidity or above (the rule is in src/python/packline/weather.py).
/// Settings (globals, so Sam can change them without a deploy):
///   ^Packline("HumidityThreshold")  default 60 (% humidity inside the warehouse)
///   ^Packline("WarehouseTempC")     default 15 (the warehouse's air temperature, C)
///   ^Packline("WeatherBase")        another server answering the same paths (the offline mock)
///   ^Packline("OutdoorIssue")       default 0: 1 also raises one low-severity watch issue per
///                                   spell of outdoor humidity at 85% or more (HUMO-...). Off by
///                                   default: that cold air is dry once inside, so Sam cannot act
Class Packline.Humidity
{

Parameter LOCATION = "LOC-WARE-001";

Parameter KPI = "WarehouseHumidityHigh";

Parameter OUTDOORKPI = "OutdoorHumidityHigh";

ClassMethod OutdoorIssue() As %Boolean
{
    quit ''$get(^Packline("OutdoorIssue"), 0)
}

ClassMethod Threshold() As %Integer
{
    quit +$get(^Packline("HumidityThreshold"), 60)
}

ClassMethod InsideC() As %Numeric
{
    quit +$get(^Packline("WarehouseTempC"), 15)
}

/// Fetch, store, raise. raised returns the number of new issues; changes also counts the
/// issues updated and closed ({"raised", "updated", "closed"}).
ClassMethod Check(Output raised As %Integer, Output changes As %DynamicObject) As %Status
{
    set raised = 0, sc = $$$OK, changes = {"raised":0, "updated":0, "closed":0}
    try {
        do ..Ingest()
        set changes = ##class(%DynamicObject).%FromJSON(..RaiseIssues()), raised = changes.raised
        // A few hundred rows: rebuilding is quicker to reason about than syncing.
        if ##class(%DeepSee.Utils).%CubeExists("PacklineHumidity") {
            $$$ThrowOnError(##class(%DeepSee.Utils).%BuildCube("PacklineHumidity", 0, 0))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Raise, update and close the issues again from the stored forecast, without fetching it:
/// a settings change (POST /settings) reaches the SCO issues at once.
ClassMethod Recheck(Output changes As %DynamicObject) As %Status
{
    set sc = $$$OK, changes = {}
    try {
        set changes = ##class(%DynamicObject).%FromJSON(..RaiseIssues())
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Fetches the forecast and upserts Packline.HumidityReading. Returns rows stored.
ClassMethod Ingest() As %Integer [ Language = python ]
{
    import iris, json
    from packline import weather
    base = iris.gref("^Packline")["WeatherBase"] or None
    me = iris.cls("Packline.Humidity")
    inside = float(me.InsideC())
    payload = weather.fetch(base=base)
    rows = weather.readings(payload, inside)
    if not rows:
        raise RuntimeError("the weather source answered with no hourly readings")
    loc = me._GetParameter("LOCATION")
    g = iris.gref("^Packline")
    if not base:
        # A live forecast follows the real clock: moved onto the contest's week, so the real
        # today is Fri 11 Dec on every page (weather.to_contest). When the shift changes (the
        # real clock passed midnight), the old hours go and the open issues keep their spells.
        from datetime import datetime, timedelta, timezone
        shift = weather.contest_shift((datetime.now(timezone.utc) - timedelta(hours=5)).date())
        rows = weather.to_contest(rows, shift)
        was = g["WeatherShift"]
        if was in (None, "") or int(was) != shift:
            try:
                iris.sql.exec("DELETE FROM Packline.HumidityReading WHERE locationId = ?", loc)
            except Exception:
                pass        # nothing stored yet (SQLCODE 100)
            if was not in (None, ""):
                me.MoveWindows(loc, shift - int(was))
        g["WeatherShift"] = shift
    else:
        g["WeatherShift"] = ""
    for r in rows:
        ts = r["time"].replace("T", " ") + ":00"
        # One statement per hour: a newer forecast replaces the older one on the unique
        # (locationId, readingTime) index. (A DELETE that finds no row returns SQLCODE 100,
        # which Embedded Python raises as an error.)
        iris.sql.exec("INSERT OR UPDATE INTO Packline.HumidityReading (locationId, readingTime, rh, tempC, dewC, inRH, rainPct, source) "
                      "VALUES (?, ?, ?, ?, ?, ?, ?, ?)", loc, ts, r["rh"], r["tempC"], r["dewC"], r["inRH"],
                      r["rainPct"], "mock" if base else "nws")
    # When it was fetched (UTC), and when the weather service issued it: the page header
    # says "live, fetched ..." or "recorded on ..." (the mock replays a recorded forecast).
    from datetime import datetime, timezone
    g["WeatherFetched"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    g["WeatherIssued"] = (payload.get("properties") or {}).get("generatedAt") or ""
    # The same hours into SCO's data model, through SCO's Data Integration (bulk upload into
    # the custom object WeatherReading). A refusal there is kept, not raised: the alert
    # rules above have their readings either way.
    sc = iris.cls("Packline.WeatherUpload").Send(json.dumps(rows), loc, "mock" if base else "nws")
    status = iris.cls("%SYSTEM.Status")
    iris.gref("^Packline")["WeatherUploadError"] = "" if status.IsOK(sc) else status.GetErrorText(sc)
    return len(rows)
}

/// Moves the window of each open damp-spell and watch issue of a location by whole days:
/// the live forecast's shift onto the contest's week changed (weather.move_window).
ClassMethod MoveWindows(loc As %String, days As %Integer) [ Language = python ]
{
    import iris, json
    from packline import weather
    api = iris.cls("Packline.SCO")
    for prefix in ("HUM-", "HUMO-"):
        for uid, raw in iris.sql.exec("SELECT uid, issueData FROM SC_Data.Issue WHERE uid %STARTSWITH ? AND status <> 'closed'",
                                      prefix + loc + "-"):
            try:
                data = json.loads(raw or "{}")
            except ValueError:
                continue
            body = {"issueData": json.dumps(weather.move_window(data, days))}
            api.UpdateIssue(uid, iris.cls("%DynamicObject")._FromJSON(json.dumps(body)))
}

/// Readings of the warehouse, oldest first, as rows the packline package reads.
ClassMethod Rows(loc As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    loc = loc or me._GetParameter("LOCATION")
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

/// The current hour at the warehouse on the contest's calendar, so every page has one today,
/// Fri 11 Dec. With the recorded weather (^Packline("WeatherBase") set, the offline mock) it
/// is Fri 11 Dec, 07:00, the hour the replay is set against; with the live forecast it is
/// Fri 11 Dec at the real hour (Eastern Standard Time), as the forecast is moved there.
ClassMethod Now() As %String [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta, timezone
    from packline import weather
    if iris.gref("^Packline")["WeatherBase"]:
        return weather.CONTEST_NOW
    return weather.contest_now(datetime.now(timezone.utc) - timedelta(hours=5))
}

/// One open issue per damp spell that has not ended yet. A forecast moves from hour to
/// hour, so a spell's issue is found by its time window (weather.plan_issues): an issue
/// whose window overlaps the spell is updated through SCO's issue API, a duplicate on the
/// same spell is closed, and an issue whose spell has passed or left the forecast is
/// closed with a note. Returns {"raised", "updated", "closed"} as JSON.
/// loc and now are for the unit test (Packline.Test.Humidity).
ClassMethod RaiseIssues(loc As %String = "", now As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    api = iris.cls("Packline.SCO")
    status = iris.cls("%SYSTEM.Status")
    # Read into locals first: a class-method call made inside the argument list of another
    # call on the same class proxy fails with "Class not found" on this release.
    loc = loc or me._GetParameter("LOCATION")
    kpi = me._GetParameter("KPI")
    threshold = int(me.Threshold())
    inside = float(me.InsideC())
    rows = json.loads(me.Rows(loc))
    now = now or me.Now()
    spells = weather.spells_ahead(rows, threshold, now)
    plan = weather.plan_issues(spells, json.loads(me.Issues(loc)), now,
                               text=lambda s: weather.issue_text(s, threshold, inside))

    def ok(sc):
        if not status.IsOK(sc):
            raise RuntimeError(status.GetErrorText(sc))

    def step(s):
        return "Before " + weather.plain.at(s["start"]) + ": shut the dock doors; while receiving, use one door and shut it between trucks; cover candy and cookies."

    def window(s):
        return {"start": s["start"], "end": s["end"], "peak": s["peak"]}

    wf = iris.cls("Packline.Workflow")
    # The SOP runs for the warehouse's issues; the unit test's location (whose issues the
    # test deletes again) gets none, so SCO's queue never meets an issue that is gone.
    sop = loc == me._GetParameter("LOCATION")
    for s in plan["create"]:
        uid = weather.issue_uid(s, loc)
        ok(me.NewIssue(uid, weather.issue_text(s, threshold, inside),
                       1 if s["peak"] >= 80 else 2, "Location", loc, kpi, "Warehouse floor", step(s), json.dumps(window(s))))
        if sop:
            ok(wf.Start(uid))      # the SOP: SCO's issue analysis runs Packline.DampAirSOP
    for u in plan["update"]:
        s = u["spell"]
        body = {"description": weather.issue_text(s, threshold, inside)[:128],
                "severity": 1 if s["peak"] >= 80 else 2,
                "issueData": json.dumps(dict(owner="Warehouse floor", nextStep=step(s), raisedBy="Packline", **window(s)))}
        if u["reopen"]:
            body.update({"status": "open", "resolutionNote": "", "resolutionType": "", "resolutionUser": "", "closeTime": ""})
        ok(api.UpdateIssue(u["uid"], iris.cls("%DynamicObject")._FromJSON(json.dumps(body))))
        if sop:
            ok(wf.Start(u["uid"]))  # the spell moved or came back: the SOP runs again
    for c in plan["close"]:
        ok(api.CloseIssue(c["uid"], c["note"]))
    for uid in plan["issueOf"].values() if sop else ():
        ok(wf.StartIfNone(uid))    # an issue raised before the SOP existed gets it too
    counts = {"raised": len(plan["create"]), "updated": len(plan["update"]), "closed": len(plan["close"])}

    # The watch issues for high outdoor humidity: the same one-issue-per-spell plan. With the
    # setting off, open ones are closed with a note saying so.
    on = bool(me.OutdoorIssue())
    okpi = me._GetParameter("OUTDOORKPI")
    ospells = weather.outdoor_spells_ahead(rows, now) if on else []
    oplan = weather.plan_issues(ospells, json.loads(me.Issues(loc, "HUMO-")), now, "spell of high outdoor humidity",
                                text=lambda s: weather.outdoor_issue_text(s, inside))
    ostep = "Watch only: check the dock area. Act when a damp-air issue is raised."

    def owindow(s):
        return {"start": s["start"], "end": s["end"], "peak": s["peak"]}

    for s in oplan["create"]:
        ok(me.NewIssue(weather.outdoor_issue_uid(s, loc), weather.outdoor_issue_text(s, inside),
                       weather.OUTDOOR_SEVERITY, "Location", loc, okpi, "Warehouse floor", ostep, json.dumps(owindow(s))))
    for u in oplan["update"]:
        s = u["spell"]
        body = {"description": weather.outdoor_issue_text(s, inside)[:128],
                "issueData": json.dumps(dict(owner="Warehouse floor", nextStep=ostep, raisedBy="Packline", **owindow(s)))}
        if u["reopen"]:
            body.update({"status": "open", "resolutionNote": "", "resolutionType": "", "resolutionUser": "", "closeTime": ""})
        ok(api.UpdateIssue(u["uid"], iris.cls("%DynamicObject")._FromJSON(json.dumps(body))))
    for c in oplan["close"]:
        note = c["note"] if on else weather.AUTO_NOTE + "the outdoor-humidity issue is switched off."
        ok(api.CloseIssue(c["uid"], note))
    counts["outdoor"] = {"raised": len(oplan["create"]), "updated": len(oplan["update"]), "closed": len(oplan["close"])}
    return json.dumps(counts)
}

/// The damp-spell issues (prefix HUM-) or the outdoor watch issues (HUMO-) of one location
/// in SCO, as weather.plan_issues reads them: [{"uid", "start", "end", "peak", "status", "note"}].
ClassMethod Issues(loc As %String = "", prefix As %String = "HUM-") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    loc = loc or iris.cls("Packline.Humidity")._GetParameter("LOCATION")
    out = []
    for uid, st, note, raw, text in iris.sql.exec(
            "SELECT uid, status, resolutionNote, issueData, description FROM SC_Data.Issue WHERE uid %STARTSWITH ?", (prefix or "HUM-") + loc + "-"):
        try:
            data = json.loads(raw or "{}")
        except ValueError:
            data = {}
        start, end = weather.issue_window(uid, data)
        out.append({"uid": uid, "start": start, "end": end, "peak": data.get("peak"), "text": text,
                    "status": "closed" if st == "closed" else "open", "note": note or ""})
    return json.dumps(out)
}

ClassMethod IssueExists(uid As %String) As %Boolean
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid = :uid)
    quit (SQLCODE=0) && (n>0)
}

/// Raises an issue through SCO's issue API (Packline.SCO). SCO refuses an issue without
/// impactedObjectType and impactedObjectId. triggerType KPI with the KPI's name puts the
/// issue under that KPI in SCO's issue views; issues no KPI stands behind pass triggerType
/// API and a Packline name as kpi. SCO keeps at most 128 characters of
/// description, so it is cut here. issueData carries who acts and what they do next, and
/// the fields of extra (JSON; a damp spell's window).
ClassMethod NewIssue(uid As %String, description As %String, severity As %Integer, objectType As %String, objectId As %String, kpi As %String, owner As %String = "Sam", nextStep As %String = "", extra As %String = "", triggerType As %String = "KPI") As %Status
{
    set data = {"owner":(owner), "nextStep":($extract(nextStep, 1, 400)), "raisedBy":"Packline"}
    if extra '= "" {
        set it = ##class(%DynamicObject).%FromJSON(extra).%GetIterator()
        while it.%GetNext(.k, .v) { do data.%Set(k, v) }
    }
    quit ##class(Packline.SCO).CreateIssue({
        "uid":(uid), "description":($extract(description, 1, 128)), "severity":(severity),
        "impactedObjectType":(objectType), "impactedObjectId":(objectId),
        "triggerType":(triggerType), "triggerObjectId":(kpi), "issueData":(data.%ToJSON())})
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
    spells = weather.spells_ahead(rows, t, now)
    issues = json.loads(me.Issues())
    for s in spells:
        s["issue"] = weather.issue_of(s, issues)
    outdoor = weather.outdoor_high(rows, now[:11] + "00:00", threshold=t, issue=bool(me.OutdoorIssue()))
    oissues = json.loads(me.Issues("", "HUMO-"))
    for s in outdoor["spells"]:
        s["issue"] = weather.issue_of(s, oissues)
    g = iris.gref("^Packline")
    return json.dumps({"location": me._GetParameter("LOCATION"), "threshold": t, "now": now,
                       "rule": weather.rule(t, inside), "source": source,
                       "fetchedAt": g["WeatherFetched"] or None, "issuedAt": g["WeatherIssued"] or None,
                       "realDay": weather.real_day(g["WeatherShift"]) if source == "nws" else None,
                       "outdoor": outdoor,
                       "state": alerts.state_at(rows, now, t), "readings": rows,
                       "spells": spells})
}

}

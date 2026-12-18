/// Task 3: ingest the hourly forecast for each warehouse from the US National Weather
/// Service into SCO's custom object WeatherReading (an SCO Data Integration pipeline, Packline.WeatherIntegration),
/// and feed SCO's issue KPI WarehouseHumidityHigh from the hours SCO holds, which raises one SCO issue per
/// damp spell: three hours or more in a row at the threshold humidity or above inside. An
/// hour counts by a storage zone's sensor reading where it has one, else by the outdoor air
/// once at the warehouse's own temperature (packline.zones.damp_keys, packline.weather).
/// The warehouses are every active location of type Warehouse in SCO's location data
/// (SC_Data.Location, see Warehouses), each with its own coordinates where the data has them.
/// Settings (globals, so Sam can change them without a deploy):
///   ^Packline("HumidityThreshold")  default 65 (% humidity inside the warehouse: the candy
///                                   limit of the Global Cold Chain Alliance's storage manual)
///   ^Packline("SetPointC")          the chocolate room set point, C: the coolest room, where
///                                   damp air settles first (Settings; default from packline.env
///                                   PACKLINE_SET_POINT_C, kept in ^Packline("SetPointEnv"), else 12)
///   The forecast, Live or Recorded, is not a global: it is the setting Forecast of the
///   pipeline's business operation in the production (Packline.WeatherIntegration.UseForecast).
///   Sam switches it in Settings.
///   ^Packline("Dehumidifier")       default 0: 1 when the chocolate room has a dehumidifier or
///                                   air conditioning (Dehumidifier)
///   ^Packline("OutdoorIssue")       default 0: 1 also raises one low-severity watch issue per
///                                   spell of outdoor humidity at 85% or more (HUMO-...). Off by
///                                   default: that cold air is dry once inside, so Sam cannot act
Class Packline.Humidity
{

/// The warehouses Packline checks, from SCO's location data: every location of type
/// Warehouse that is not inactive, by id, as JSON [{"id", "name", "lat", "lon"}], with the
/// coordinates SCO holds for it (packline.weather.warehouses). The forecast is fetched for
/// those coordinates; a warehouse without any gets no forecast, only its zone sensors.
ClassMethod Warehouses() As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    cols = ("uid", "name", "type", "status", "latitude", "longitude", "coordinates")
    rows = [dict(zip(cols, r)) for r in iris.sql.exec(
        "SELECT uid, name, type, status, latitude, longitude, coordinates FROM SC_Data.Location "
        "WHERE type = 'Warehouse' AND (status IS NULL OR status <> 'Inactive') ORDER BY uid")]
    return json.dumps(weather.warehouses(rows))
}

/// The warehouse the pages show: the first in Warehouses, or "" when SCO has none.
ClassMethod Home() As %String
{
    set list = ##class(%DynamicArray).%FromJSON(..Warehouses())
    quit $select(list.%Size(): list.%Get(0).id, 1: "")
}

Parameter KPI = "WarehouseHumidityHigh";

Parameter OUTDOORKPI = "OutdoorHumidityHigh";

ClassMethod OutdoorIssue() As %Boolean
{
    quit ''##class(Packline.Today).Setting("OutdoorIssue", 0)
}

/// Sam's setting "The chocolate room has a dehumidifier or air conditioning", default 0 (the
/// estimate assumes none). 1: a damp spell only the forecast shows is one severity lower and
/// asks for a meter reading first (packline.issues.damp_severity); measured spells keep theirs.
ClassMethod Dehumidifier() As %Boolean
{
    quit ''##class(Packline.Today).Setting("Dehumidifier", 0)
}

ClassMethod Threshold() As %Integer
{
    quit +##class(Packline.Today).Setting("HumidityThreshold", 65)
}

/// The chocolate room set point the damp-air rule warms the forecast air to (C).
ClassMethod InsideC() As %Numeric
{
    quit +##class(Packline.Today).Setting("SetPointC", $get(^Packline("SetPointEnv"), 12))
}

/// The forecast in use: "recorded" (the forecast recorded 10 Dec, replayed) or "live".
ClassMethod Forecast() As %String
{
    quit ##class(Packline.WeatherIntegration).Forecast()
}

/// Switches the forecast to "live" or "recorded" and fetches it at once (Check), so the
/// damp-air issues follow. The hours of the other forecast are dropped first. When the new
/// one cannot be fetched, the old choice is put back and fetched again, and the error says so.
ClassMethod SwitchForecast(to As %String, Output changes As %DynamicObject) As %Status
{
    set was = ..Forecast(), changes = {"raised":0, "updated":0, "closed":0}
    set to = $select(to = "live": "live", 1: "recorded")
    quit:to=was $$$OK
    // The production's setting first (the pipeline's business operation restarts with the
    // other server), then the fetch through the pipeline.
    $$$QuitOnError(##class(Packline.WeatherIntegration).UseForecast(to))
    do ..DropForecast()
    set sc = ..Check(, .changes)
    if $$$ISERR(sc) || ($get(^Packline("WeatherHours", ..Home())) = 0) {
        // The raw reason is in the production's event log (the pipeline's operation logs a
        // failed fetch; the Weather page's hourly check counts it); Sam gets one plain sentence.
        do:$$$ISOK(sc) ##class(Packline.ProductionErrors).LogFetchError("the weather source answered with no hours")
        do ##class(Packline.WeatherIntegration).UseForecast(was)
        do ..DropForecast()
        do ..Check(, .changes)
        quit $$$ERROR($$$GeneralError, $select(to = "live": "The live forecast could not be fetched: the weather site did not answer", 1: "The recorded forecast could not be read")_". Still using the "_was_" forecast.")
    }
    quit $$$OK
}

/// Forgets the stored forecast hours and the live forecast's day shift (a switch of source).
ClassMethod DropForecast() [ Language = python ]
{
    import iris
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.WeatherReading"):
        try:
            iris.sql.exec("DELETE FROM SC_Data.WeatherReading")
        except Exception:
            pass        # nothing stored (SQLCODE 100)
    g = iris.gref("^Packline")
    g.kill(["WeatherShift"])
}

/// Optional calibration (packline.fit): each storage zone's inside temperature fitted from the
/// readings a sensor sent (POST /zones/readings) against the outdoor temperature of the same
/// hour, as JSON {zoneId: fit}. A fresh install has no readings, so no fit: every hour uses
/// the chocolate room set point (InsideC). Worked out once per location and kept in ^Packline("Fit", loc); Check,
/// Recheck and a new reading (Packline.Zones.Save) work it out again.
ClassMethod Fits(loc As %String = "", again As %Boolean = 0) As %String [ Language = python ]
{
    import iris, json
    from packline import fit
    me = iris.cls("Packline.Humidity")
    loc = loc or me.Home()
    g = iris.gref("^Packline")
    if not again and g["Fit", loc]:
        return g["Fit", loc]
    sensors, outdoor = [], fit.recorded_outdoor()
    # Plain loops: iris.cls inside a comprehension can answer "Class not found" here.
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        # Real readings only: the generated sample readings (source "sample") calibrate nothing.
        rows = iris.sql.exec("SELECT zoneId, zoneName, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), temperatureC, uid "
                             "FROM SC_Data.ZoneReading WHERE locationId = ? AND temperatureC IS NOT NULL "
                             "AND (source IS NULL OR source <> 'sample')", loc)
        for r in rows:
            sensors.append({"zoneId": r[0], "zoneName": r[1], "readingTime": r[2], "temperatureC": r[3], "uid": r[4]})
    if sensors and iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.WeatherReading"):
        # The outdoor hour SCO holds for a reading's hour (the forecast in use), else the recorded one.
        for t, c in iris.sql.exec("SELECT TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), temperatureC "
                                  "FROM SC_Data.WeatherReading WHERE locationId = ?", loc):
            if c not in (None, ""):         # SQL NULL reads as ""
                outdoor[t.replace(" ", "T")] = float(c)
    out = json.dumps(fit.zone_fits(sensors, outdoor))
    g["Fit", loc] = out
    return out
}

/// What the real readings say (packline.zones.from_readings): each storage zone's last and
/// highest reading, and how far the forecast estimate runs from them over the hours both have.
/// "null" with no real reading (the generated samples never count). Every damp-air figure shows
/// these first: the plan's card, the SCO issue, the Weather page and the dashboard.
ClassMethod FromReadings(loc As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import zones
    me = iris.cls("Packline.Humidity")
    loc = loc or me.Home()
    if not iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        return "null"
    rows = []
    for r in iris.sql.exec("SELECT zoneId, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), relativeHumidity, source "
                           "FROM SC_Data.ZoneReading WHERE locationId = ? AND (source IS NULL OR source <> 'sample')", loc):
        rows.append({"zoneId": r[0], "readingTime": r[1], "relativeHumidity": r[2], "source": r[3] or "sensor"})
    if not rows:
        return "null"
    return json.dumps(zones.from_readings(rows, json.loads(me.Rows(loc))))
}

/// The inside temperature sentences name: the coolest calibrated zone's value, else the
/// chocolate room set point (packline.fit.typical_c).
ClassMethod TempC(loc As %String = "") As %Numeric [ Language = python ]
{
    import iris, json
    from packline import fit
    me = iris.cls("Packline.Humidity")
    return fit.typical_c(json.loads(me.Fits(loc)), float(me.InsideC()))
}

/// Fetch, store, raise. raised returns the number of new issues; changes also counts the
/// issues updated and closed ({"raised", "updated", "closed"}). stage says where an error
/// came from: "fetch" (the forecast could not be fetched or stored: a failed weather check),
/// "issues" (the forecast is in; raising, wording or starting the SOP of SCO's issues failed)
/// or "cube" (the humidity cube's rebuild); "" when all went well.
ClassMethod Check(Output raised As %Integer, Output changes As %DynamicObject, Output stage As %String) As %Status
{
    set raised = 0, sc = $$$OK, changes = {"raised":0, "updated":0, "closed":0}, stage = ""
    // One check at a time (the hourly service, Check the forecast now, a settings save): two at
    // once could raise the same spell twice. A test that adds readings for a moment holds it too.
    lock +^Packline("Check"):120
    if '$test { set stage = "issues" quit $$$ERROR($$$GeneralError, "another damp-air check is still running") }
    try {
        // Every warehouse in SCO's location data: its forecast into SCO (where the data has its
        // coordinates), then its damp-air issues from the hours SCO holds.
        set it = ##class(%DynamicArray).%FromJSON(..Warehouses()).%GetIterator()
        while it.%GetNext(, .w) {
            set stage = "fetch"
            do ..Fits(w.id, 1)
            do:w.lat'="" ..Ingest(w.id, w.lat, w.lon)
            set stage = "issues"
            do ..Add(changes, ##class(%DynamicObject).%FromJSON(..RaiseIssues(w.id)))
        }
        set raised = changes.raised
        // A few hundred rows: rebuilding is quicker to reason about than syncing.
        set stage = "cube"
        $$$ThrowOnError(##class(Packline.LotIssues).BuildCube("PacklineHumidity"))
        set stage = ""
    } catch ex {
        set sc = ex.AsStatus()
    }
    lock -^Packline("Check")
    quit sc
}

/// POST /humidity/check's answer from Check's counts (weather.check_reply): what changed, the
/// damp-air issues open now, and a sentence saying what the numbers mean.
ClassMethod Reply(changes As %String) As %String [ Language = python ]
{
    import json
    from packline import weather
    return json.dumps(weather.check_reply(json.loads(changes or "{}")))
}

/// Raise, update and close the issues again from the stored forecast, without fetching it:
/// a settings change (POST /settings) reaches the SCO issues at once.
ClassMethod Recheck(Output changes As %DynamicObject) As %Status
{
    set sc = $$$OK, changes = {"raised":0, "updated":0, "closed":0}
    lock +^Packline("Check"):120
    if '$test { quit $$$ERROR($$$GeneralError, "another damp-air check is still running") }
    try {
        set it = ##class(%DynamicArray).%FromJSON(..Warehouses()).%GetIterator()
        while it.%GetNext(, .w) { do ..Fits(w.id, 1), ..Add(changes, ##class(%DynamicObject).%FromJSON(..RaiseIssues(w.id))) }
        // The dashboard's humidity chart reads this cube: a meter reading just saved shows there too.
        $$$ThrowOnError(##class(Packline.LotIssues).BuildCube("PacklineHumidity"))
    } catch ex {
        set sc = ex.AsStatus()
    }
    lock -^Packline("Check")
    quit sc
}

/// Adds one warehouse's counts from RaiseIssues to the totals (outdoor: the watch issues).
ClassMethod Add(total As %DynamicObject, one As %DynamicObject)
{
    for k = "raised", "updated", "closed", "open" { do total.%Set(k, +total.%Get(k) + one.%Get(k), "number") }
    quit:'$isobject(one.outdoor)
    if '$isobject(total.outdoor) set total.outdoor = {"raised":0, "updated":0, "closed":0}
    for k = "raised", "updated", "closed" { do total.outdoor.%Set(k, +total.outdoor.%Get(k) + one.outdoor.%Get(k), "number") }
}

/// Loads one warehouse's forecast into SCO's custom object WeatherReading through SCO's Data
/// Integration pipeline Weather, which runs in the production from the HTTP fetch (its
/// business operation, Live or Recorded as its setting says) to the saved record
/// (Packline.WeatherIntegration.Load). SCO's copy is the one the rules read (Rows). A failed
/// fetch raises an error and leaves the stored hours as they were; a forecast fetched but not
/// loaded in full is an SCO issue on the warehouse (UploadIssue) and a line in setup, and the
/// rules keep the hours SCO already holds. Returns the hours fetched.
ClassMethod Ingest(loc As %String, lat As %String, lon As %String) As %Integer [ Language = python ]
{
    import iris
    from packline import weather
    me = iris.cls("Packline.Humidity")
    recorded = me.Forecast() == "recorded"
    g = iris.gref("^Packline")
    shift, replace, was = 0, False, g["WeatherShift", loc]
    if not recorded:
        # A live forecast follows the real clock: moved onto the contest's week, so the real
        # today is Fri 11 Dec on every page (weather.to_contest). When the shift changes (the
        # real clock passed midnight), the old hours go and the open issues keep their spells.
        from datetime import datetime, timedelta, timezone
        # With ./setup.sh --today the pages run on the real date: the forecast stays where it is.
        clock = iris.cls("Packline.Today").Clock()
        shift = 0 if clock else weather.contest_shift((datetime.now(timezone.utc) - timedelta(hours=5)).date())
        replace = was in (None, "") or int(was) != shift
    result = iris.ref(None)
    status = iris.cls("%SYSTEM.Status")
    sc = iris.cls("Packline.WeatherIntegration").Load(loc, lat, lon, shift, 1 if replace else 0, result)
    if not status.IsOK(sc):
        raise RuntimeError(status.GetErrorText(sc))
    out = result.value
    if out.fetchError:
        raise RuntimeError(out.fetchError)
    if not recorded:
        if replace and was not in (None, ""):
            me.MoveWindows(loc, shift - int(was))
        g["WeatherShift", loc] = shift
        g["WeatherShift"] = shift
    else:
        g["WeatherShift", loc] = ""
        g["WeatherShift"] = ""
    # When it was fetched (UTC), and when the weather service issued it: the page header
    # says "live, fetched ..." or "recorded on ..." (the mock replays a recorded forecast).
    from datetime import datetime, timezone
    g["WeatherFetched"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    g["WeatherIssued"] = out.issued or ""
    g["WeatherHours", loc] = out.hours
    err = out.loadError or ""
    g["WeatherUploadError", loc] = err
    sc = me.UploadIssue(loc, err)
    if not status.IsOK(sc):
        raise RuntimeError(status.GetErrorText(sc))
    return out.hours
}

/// The SCO issue that says a warehouse's forecast did not get into SCO (uid WXUP-<location>):
/// raised (or opened again) with SCO's own error when err is set, closed once an upload loads.
ClassMethod UploadIssue(loc As %String, err As %String) As %Status
{
    set uid = "WXUP-"_loc, st = ""
    &sql(SELECT status INTO :st FROM SC_Data.Issue WHERE uid = :uid)
    set open = (SQLCODE = 0) && (st '= "closed")
    if err = "" {
        quit:'open $$$OK
        quit ##class(Packline.SCO).CloseIssue(uid, "Closed by Packline: the next forecast loaded into SCO.")
    }
    set text = "Forecast not loaded into SCO: "_err
    set step = "Check SCO's Data Integration pipeline Weather in the production's event log. Damp-air issues use the last hours SCO holds."
    if SQLCODE = 100 quit ..NewIssue(uid, text, 2, "Location", loc, "PacklineWeatherUpload", "IT", step, , "API")
    set body = {"description":($extract(text, 1, 128))}
    if 'open set body.status = "open", body.resolutionNote = "", body.resolutionType = "", body.closeTime = ""
    quit ##class(Packline.SCO).UpdateIssue(uid, body)
}

/// Moves the window of each open outdoor watch issue of a location by whole days: the live
/// forecast's shift onto the contest's week changed (weather.move_window). (A damp-air issue
/// follows its record: Feed and SCO's KPI engine handle it.)
ClassMethod MoveWindows(loc As %String, days As %Integer) [ Language = python ]
{
    import iris, json
    from packline import weather
    api = iris.cls("Packline.SCO")
    for prefix in ("HUMO-",):
        for uid, raw in iris.sql.exec("SELECT uid, issueData FROM SC_Data.Issue WHERE uid %STARTSWITH ? AND status <> 'closed'",
                                      prefix + loc + "-"):
            try:
                data = json.loads(raw or "{}")
            except ValueError:
                continue
            body = {"issueData": json.dumps(weather.move_window(data, days))}
            api.UpdateIssue(uid, iris.cls("%DynamicObject")._FromJSON(json.dumps(body)))
}

/// A warehouse's forecast hours as SCO holds them (SC_Data.WeatherReading), oldest first, as
/// rows the packline package reads: the one source of the damp-air rules.
ClassMethod Rows(loc As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import fit, weather
    me = iris.cls("Packline.Humidity")
    loc = loc or me.Home()
    if not iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.WeatherReading"):
        return "[]"
    inside = float(me.InsideC())
    # TO_CHAR takes no quoted literal, so the "T" is put in here. The inside air (inDewC, inRH)
    # is worked out again from the dew points, hour after hour (weather.indoors), so a new
    # warehouse temperature counts at once. SQL NULL reads as "".
    def num(v):
        return None if v in (None, "") else float(v)
    rows = weather.indoors([{"time": r[0].replace(" ", "T"), "rh": r[1], "tempC": num(r[2]), "dewC": num(r[3]), "rainPct": r[4]}
                            for r in iris.sql.exec(
        "SELECT TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), relativeHumidity, temperatureC, dewPointC, rainPct "
        "FROM SC_Data.WeatherReading WHERE locationId = ? ORDER BY readingTime", loc)], inside)
    # Each hour at the chocolate room set point, or the coolest zone's calibrated temperature.
    return json.dumps(fit.apply(rows, json.loads(me.Fits(loc)), inside))
}

/// Where a warehouse's latest forecast hour in SCO came from: "nws" live, "mock" recorded.
ClassMethod Source(loc As %String = "") As %String [ Language = python ]
{
    import iris
    loc = loc or iris.cls("Packline.Humidity").Home()
    if not iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.WeatherReading"):
        return ""
    src = list(iris.sql.exec("SELECT TOP 1 source FROM SC_Data.WeatherReading WHERE locationId = ? ORDER BY readingTime DESC", loc))
    return (src[0][0] or "") if src else ""
}

/// Humidity inside for one forecast hour SCO holds, as the damp-air rules count it (Rows: the
/// outdoor air mixed into the inside air, at the inside temperature): for the cube
/// PacklineHumidity, on SCO's WeatherReading. Read from ^Packline("InRH", loc), which FeedRows
/// writes from Rows just before the cubes are built; worked out from Rows if it is not there.
ClassMethod InsideRH(loc As %String, time As %String) As %String
{
    if '$data(^Packline("InRH", loc)) do ..KeepInside(loc, ..Rows(loc))
    quit $get(^Packline("InRH", loc, $translate($extract(time, 1, 16), " ", "T")))
}

/// Whether one forecast hour counts as damp inside (1 or 0), at the threshold in use: by the
/// readings where a storage zone has one that hour, else by the estimate.
ClassMethod Damp(loc As %String, time As %String) As %Integer
{
    set rh = ..InsideRH(loc, time)
    // A real reading counts for its zone's hour (KeepInside, HourRH), the estimate elsewhere.
    set rh = $get(^Packline("HourRH", loc, $translate($extract(time, 1, 16), " ", "T")), rh)
    quit (rh '= "") && (rh >= ..Threshold())
}

/// The humidity band of one forecast hour: High at the threshold or more, else Normal.
ClassMethod Band(loc As %String, time As %String) As %String
{
    quit $select(..InsideRH(loc, time) = "": "", ..Damp(loc, time): "High", 1: "Normal")
}

/// Keeps each hour's inside humidity for the dashboard's cube (PacklineHumidity):
///   ^Packline("InRH", loc, hour)    the forecast estimate (Rows, JSON)
///   ^Packline("ReadRH", loc, hour)  the highest real reading in a storage zone that hour
///   ^Packline("HourRH", loc, hour)  what the damp-hour count reads: per storage zone its reading
///                                   where it has one, else the estimate, the highest of them
///                                   (as the damp-air issues count, packline.zones.damp_keys);
///                                   an hour with readings and no forecast counts by its readings
///   ^Packline("DampHour", loc, uid) 1 on one InsideHumidity record of each damp hour (the
///                                   estimate's, else the first storage zone's reading), for the
///                                   dashboard's damp hours by day (cube PacklineDampAir, DampHour)
ClassMethod KeepInside(loc As %String, rows As %String) [ Language = python ]
{
    import iris, json
    from packline import zones
    g = iris.gref("^Packline")
    for k in ("InRH", "ReadRH", "HourRH", "DampHour"):
        g.kill([k, loc])
    g["InRH", loc] = 1
    est = {}
    for r in json.loads(rows or "[]"):
        if r.get("inRH") is not None:
            est[r["time"][:16]] = r["inRH"]
            g["InRH", loc, r["time"][:16]] = r["inRH"]
    read = {}
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        keep = {z[0] for z in zones.STORAGE}
        for zid, t, rh in iris.sql.exec("SELECT zoneId, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), relativeHumidity "
                                        "FROM SC_Data.ZoneReading WHERE locationId = ? AND (source IS NULL OR source <> 'sample')", loc):
            if zid in keep and rh not in (None, ""):
                read.setdefault(t.replace(" ", "T")[:13] + ":00", {})[zid] = int(rh)
    for t, by in read.items():
        g["ReadRH", loc, t] = max(by.values())
    threshold = int(iris.cls("Packline.Humidity").Threshold())
    order = [z[0] for z in zones.STORAGE]
    for t in set(est) | set(read):
        by = read.get(t, {})
        if t in est:
            rh, zone = max(by.get(z, est[t]) for z in order), zones.ESTIMATE
        else:
            rh, zone = max(by.values()), next(z for z in order if z in by)
        g["HourRH", loc, t] = rh
        if rh >= threshold:
            g["DampHour", loc, zones.hour_uid(zone, t, loc)] = 1
}

/// 1 on the one InsideHumidity record that stands for a damp hour (KeepInside), else 0: the
/// cube PacklineDampAir's damp hours, so an hour with a reading and no forecast counts too.
ClassMethod DampHour(loc As %String, uid As %String) As %Integer
{
    quit +$get(^Packline("DampHour", loc, uid))
}

/// The highest real reading in a storage zone for one hour, or "" (the dashboard's measured line).
ClassMethod MeasuredRH(loc As %String, time As %String) As %String
{
    if '$data(^Packline("InRH", loc)) do ..KeepInside(loc, ..Rows(loc))
    quit $get(^Packline("ReadRH", loc, $translate($extract(time, 1, 16), " ", "T")))
}

/// The current hour at the warehouse on the contest's calendar, so every page has one today,
/// Fri 11 Dec. With the recorded weather (the pipeline's Forecast setting, the weather-mock) it
/// is Fri 11 Dec, 07:00, the hour the replay is set against; with the live forecast it is
/// Fri 11 Dec at the real hour (Eastern Standard Time), as the forecast is moved there.
ClassMethod Now() As %String [ Language = python ]
{
    import iris
    from datetime import datetime, timedelta, timezone
    from packline import weather
    real = datetime.now(timezone.utc) - timedelta(hours=5)
    if iris.cls("Packline.Today").Clock():
        # ./setup.sh --today: the real date and hour, live or recorded forecast alike.
        return real.strftime("%Y-%m-%dT%H:00")
    if iris.cls("Packline.Humidity").Forecast() == "recorded":
        return weather.CONTEST_NOW
    return weather.contest_now(real)
}

/// SCO's custom object the damp-air KPI reads: one record per hour and place, the humidity
/// inside (Feed writes it). Defined once through SCO's data model API, like ZoneReading.
Parameter OBJECT = "InsideHumidity";

ClassMethod Define() As %Status
{
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    set attr = []
    // SCO checks each description with a pattern: plain words only, no brackets.
    for spec = $lb("zoneId", "String", 1, "Storage zone or ALL for the whole warehouse"),
               $lb("zoneName", "String", 0, "Name of the zone"),
               $lb("locationId", "String", 1, "Warehouse location"),
               $lb("readingTime", "DateTime", 1, "Hour in warehouse local time"),
               $lb("relativeHumidity", "Integer", 1, "Relative humidity percent inside"),
               $lb("source", "String", 1, "sensor for a zone reading, or estimate for outdoor air warmed to the warehouse temperature") {
        set a = {"name":($list(spec)), "dataType":($list(spec, 2)), "required":($list(spec, 3)), "description":($list(spec, 4))}
        do:$list(spec, 2)="String" a.%Set("maxLength", 128)
        do attr.%Push(a)
    }
    set block = {"objectName":(..#OBJECT), "description":"Hourly humidity inside the warehouse by zone, read by the damp air KPI.", "attributes":(attr)}
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.CustomObjectApiImpl).CreateCustomDataObject(block)
    quit:##class(%Dictionary.CompiledClass).%ExistsId("SC.Data."_..#OBJECT) $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not define "_..#OBJECT_": "_$select($isobject(res):res.%ToJSON(), 1:res))
}

/// The spell mark of one InsideHumidity record, for the cube PacklineDampAir: "Open" or
/// "Passed" on the first hour of a damp spell, else "No" (set by Feed).
ClassMethod SpellState(loc As %String, uid As %String) As %String
{
    quit $get(^Packline("DampKey", loc, uid), "No")
}

/// Feeds the hours SCO's damp-air KPI reads into InsideHumidity for one location: the
/// forecast's estimate (zone ALL) and each storage zone's sensor readings. Then marks the
/// first hour of each damp spell (packline.zones.damp_keys) for the cube. Returns the spells
/// as JSON. now: the hour that splits ahead from passed (the unit test passes its own).
ClassMethod Feed(loc As %String = "", now As %String = "") As %String
{
    set:loc="" loc = ..Home()
    set:now="" now = ..Now()
    set out = ..FeedRows(loc, now)
    kill ^Packline("DampKey", loc)
    set ^Packline("DampKey", loc) = out
    set it = ##class(%DynamicArray).%FromJSON(out).%GetIterator()
    while it.%GetNext(, .s) { set ^Packline("DampKey", loc, s.key) = $select(s.state = "open": "Open", 1: "Passed") }
    quit out
}

ClassMethod FeedRows(loc As %String, now As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import weather, zones
    me = iris.cls("Packline.Humidity")
    kpi = me._GetParameter("KPI")
    threshold = int(me.Threshold())
    raw = me.Rows(loc)
    me.KeepInside(loc, raw)          # what the cube PacklineHumidity counts (InsideRH)
    estimate = json.loads(raw)
    sensors = []
    if iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.ZoneReading"):
        # The readings zone sensors sent (POST /zones/readings): a storage zone's counts for its hour.
        # Not the generated sample readings (source "sample"): they never count for an hour.
        sensors = [{"zoneId": r[0], "zoneName": r[1], "readingTime": r[2], "relativeHumidity": r[3]}
                   for r in iris.sql.exec("SELECT zoneId, zoneName, TO_CHAR(readingTime,'YYYY-MM-DD HH24:MI'), relativeHumidity, uid "
                                          "FROM SC_Data.ZoneReading WHERE locationId = ? "
                                          "AND (source IS NULL OR source <> 'sample')", loc)]
    recs = zones.inside_rows(estimate, sensors, loc)
    have = {r[0]: (r[1], r[2]) for r in iris.sql.exec(
        "SELECT uid, relativeHumidity, source FROM SC_Data.InsideHumidity WHERE locationId = ?", loc)}
    keep = {r["uid"] for r in recs}
    for uid in set(have) - keep:      # hours that left the forecast (a live forecast moved)
        iris.sql.exec("DELETE FROM SC_Data.InsideHumidity WHERE uid = ?", uid)
    for r in recs:
        if have.get(r["uid"]) == (r["relativeHumidity"], r["source"]):
            continue
        iris.sql.exec("INSERT OR UPDATE INTO SC_Data.InsideHumidity (uid, zoneId, zoneName, locationId, readingTime, "
                      "relativeHumidity, source) VALUES (?, ?, ?, ?, ?, ?, ?)", r["uid"], r["zoneId"], r["zoneName"],
                      r["locationId"], r["readingTime"], r["relativeHumidity"], r["source"])
    open_keys = {}
    for obj, raw in iris.sql.exec("SELECT impactedObjectId, issueData FROM SC_Data.Issue WHERE triggerType = 'KPI' "
                                  "AND triggerObjectId = ? AND status <> 'closed'", kpi):
        try:
            d = json.loads(raw or "{}")
        except ValueError:
            d = {}
        open_keys[obj] = (d.get("start"), weather.data_end(d))
    return json.dumps(zones.damp_keys(recs, now, threshold, open_keys=open_keys))
}

/// Builds the cube the damp-air KPI reads, then runs SCO's KPI task: SCO's engine raises an
/// issue for each spell's first hour that the KPI picks, and closes the issue of a spell that
/// is over (Packline.LotIssues.RunKpiTask; SCO's own schedule runs it every minute too).
ClassMethod RunKpi() As %Status
{
    // Under the KPI task's lock (LotIssues.BuildCube): never rebuilt while a run reads it.
    $$$QuitOnError(##class(Packline.LotIssues).BuildCube("PacklineDampAir"))
    quit ##class(Packline.LotIssues).RunKpiTask()
}

/// Words each open issue SCO's damp-air KPI raised for one location's spells (SCO gives it
/// only the KPI's description): when, how damp, where, who acts and the next step, through
/// SCO's issue API (packline.zones.spell_issue). The SOP (Packline.DampAirSOP) runs on each
/// new issue, and again when its spell moved. Returns {"raised", "updated"} as JSON: issues
/// worded the first time, and issues worded again.
ClassMethod WordIssues(loc As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import weather, zones
    me = iris.cls("Packline.Humidity")
    api = iris.cls("Packline.SCO")
    status = iris.cls("%SYSTEM.Status")
    loc = loc or me.Home()
    kpi = me._GetParameter("KPI")
    threshold = int(me.Threshold())
    inside = float(me.TempC(loc))
    dehumidifier = bool(me.Dehumidifier())
    spells = {s["key"]: s for s in json.loads(iris.gref("^Packline")["DampKey", loc] or "[]")}
    readings = json.loads(me.FromReadings(loc))      # real readings lead the forecast issue's words
    wf = iris.cls("Packline.Workflow")
    # The SOP runs for the warehouses' issues; the unit test's location (whose issues the
    # test deletes again) gets none, so SCO's queue never meets an issue that is gone.
    sop = loc in {w["id"] for w in json.loads(me.Warehouses())}
    raised = updated = 0
    q = ("SELECT uid, impactedObjectId, issueData, description, severity FROM SC_Data.Issue "
         "WHERE triggerType = 'KPI' AND triggerObjectId = ? AND status <> 'closed'")
    for uid, obj, data, desc, sev in list(iris.sql.exec(q, kpi)):
        s = spells.get(obj)
        if s is None:
            continue
        w = zones.spell_issue(s, inside, threshold, dehumidifier, readings)
        try:
            old = json.loads(data or "{}")
        except ValueError:
            old = {}
        new = "wordedBy" not in old
        moved = (old.get("start"), weather.data_end(old)) != (s["start"], s["end"])
        if new or w["description"] != desc or w["severity"] != sev or json.loads(w["issueData"]) != old:
            sc = api.UpdateIssue(uid, iris.cls("%DynamicObject")._FromJSON(json.dumps(w)))
            if not status.IsOK(sc):
                raise RuntimeError(status.GetErrorText(sc))
            raised, updated = raised + new, updated + (not new)
            if sop and not new and not moved:
                # Readings changed when to act: the waiting SOP's recommendation follows.
                sc = wf.Recommend(uid)
                if not status.IsOK(sc):
                    raise RuntimeError(status.GetErrorText(sc))
        if sop:
            sc = wf.Start(uid) if new or moved else wf.StartIfNone(uid)
            if not status.IsOK(sc):
                raise RuntimeError(status.GetErrorText(sc))
    return json.dumps({"raised": raised, "updated": updated})
}

/// The damp-air issues: Packline feeds the hours, SCO's KPI engine raises and closes one
/// issue per spell, Packline words them (Feed, RunKpi, WordIssues). Then the outdoor watch
/// issues, off by default, which Packline raises itself (one per spell of outdoor humidity at
/// 85% or more). Returns {"raised", "updated", "closed", "outdoor"} as JSON.
/// loc and now are for the unit test (Packline.Test.Humidity).
ClassMethod RaiseIssues(loc As %String = "", now As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    api = iris.cls("Packline.SCO")
    status = iris.cls("%SYSTEM.Status")
    loc = loc or me.Home()
    inside = float(me.TempC(loc))
    now = now or me.Now()

    def ok(sc):
        if not status.IsOK(sc):
            raise RuntimeError(status.GetErrorText(sc))

    def open_uids():
        return {i["uid"] for i in json.loads(me.Issues(loc)) if i["status"] == "open"}

    before = open_uids()
    spells = json.loads(me.Feed(loc, now))
    ok(me.RunKpi())
    # A spell whose issue SCO's KPI task closed as no longer valid (a setting took it under the
    # line) and that is over the line again: SCO does not raise a second issue for the same
    # record, so that issue opens again and is worded as new.
    back = {s["key"] for s in spells if s.get("state") == "open"}
    for uid, obj in iris.sql.exec("SELECT uid, impactedObjectId FROM SC_Data.Issue WHERE triggerType = 'KPI' "
                                  "AND triggerObjectId = ? AND status = 'closed' AND resolutionType = 'noLongerValid'",
                                  me._GetParameter("KPI")):
        if obj in back:
            ok(api.ReopenIssue(uid))
    counts = json.loads(me.WordIssues(loc))
    counts["closed"] = len(before - open_uids())

    rows = json.loads(me.Rows(loc))
    on = bool(me.OutdoorIssue())
    okpi = me._GetParameter("OUTDOORKPI")
    ospells = weather.outdoor_spells_ahead(rows, now) if on else []
    oplan = weather.plan_issues(ospells, json.loads(me.Issues(loc, "HUMO-")), now, "spell of high outdoor humidity",
                                text=lambda s: weather.outdoor_issue_text(s, inside))
    ostep = "Watch only: check the dock area. Act when a damp-air issue is raised."

    def owindow(s):
        return dict(weather.window_data(s), peak=s["peak"])

    for s in oplan["create"]:
        ok(me.NewIssue(weather.outdoor_issue_uid(s, loc), weather.outdoor_issue_text(s, inside),
                       weather.OUTDOOR_SEVERITY, "Location", loc, okpi, "Warehouse floor", ostep, json.dumps(owindow(s)), "API"))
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
    # The damp-air issues open now, raised by this run or earlier (POST /humidity/check says so).
    counts["open"] = len(open_uids())
    return json.dumps(counts)
}

/// The damp-air issues SCO's KPI raised for one location (prefix "HUM-", the default), or
/// Packline's outdoor watch issues (prefix "HUMO-"), as weather.plan_issues and the pages read
/// them: [{"uid", "start", "end", "peak", "status", "note", "zoneId", "source", "key"}]. A
/// damp-air issue's window is in its issueData once Packline has worded it; before that, its
/// record's hour stands in.
ClassMethod Issues(loc As %String = "", prefix As %String = "HUM-") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    me = iris.cls("Packline.Humidity")
    loc = loc or me.Home()
    out = []
    if (prefix or "HUM-") == "HUM-":
        if not iris.cls("%Dictionary.CompiledClass")._ExistsId("SC.Data.InsideHumidity"):
            return "[]"
        rs = iris.sql.exec(
            "SELECT i.uid, i.status, i.resolutionNote, i.issueData, i.description, i.impactedObjectId, "
            "TO_CHAR(h.readingTime,'YYYY-MM-DD HH24:MI'), h.zoneId FROM SC_Data.Issue i "
            "JOIN SC_Data.InsideHumidity h ON h.uid = i.impactedObjectId "
            "WHERE i.triggerType = 'KPI' AND i.triggerObjectId = ? AND h.locationId = ?", me._GetParameter("KPI"), loc)
        for uid, st, note, raw, text, key, hour, zone in rs:
            try:
                data = json.loads(raw or "{}")
            except ValueError:
                data = {}
            start = data.get("start") or (hour or "").replace(" ", "T") or None
            out.append({"uid": uid, "start": start, "end": weather.data_end(data) or start, "peak": data.get("peak"),
                        "text": text, "status": "closed" if st == "closed" else "open", "note": note or "",
                        "zoneId": data.get("zoneId") or zone, "source": data.get("source"), "key": key})
        return json.dumps(out)
    for uid, st, note, raw, text in iris.sql.exec(
            "SELECT uid, status, resolutionNote, issueData, description FROM SC_Data.Issue WHERE uid %STARTSWITH ?", prefix + loc + "-"):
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

/// Readings, the alert state now, and the damp spells, for the screen: the spells ahead
/// (from the forecast, each with its SCO issue) and the spells the zone sensors measured
/// ("measured", each with its SCO issue), and the line that says which hours come from where.
ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import alerts, fit, weather, zones
    me = iris.cls("Packline.Humidity")
    t = int(me.Threshold())
    loc = me.Home()
    fits = json.loads(me.Fits(loc))
    fitted = fit.any_fitted(fits)
    inside = float(me.TempC(loc))
    rows = json.loads(me.Rows(loc))
    now = me.Now()
    source = me.Source(loc) or None
    spells = weather.spells_ahead(rows, t, now)
    issues = json.loads(me.Issues())
    whole = [i for i in issues if i.get("zoneId") in (None, zones.ESTIMATE)]
    for s in spells:
        s["issue"] = weather.issue_of(s, whole)
    by_key = {}
    for i in sorted(issues, key=lambda i: i["status"] == "open"):
        by_key[i["key"]] = i["uid"]
    marks = json.loads(iris.gref("^Packline")["DampKey", loc] or "[]")
    measured = [dict(m, issue=by_key.get(m["key"])) for m in marks if m["zoneId"] != zones.ESTIMATE]
    outdoor = weather.outdoor_high(rows, now[:11] + "00:00", threshold=t, issue=bool(me.OutdoorIssue()))
    oissues = json.loads(me.Issues("", "HUMO-"))
    for s in outdoor["spells"]:
        s["issue"] = weather.issue_of(s, oissues)
    g = iris.gref("^Packline")
    # Whether a zone sensor has sent readings: the basis line says so.
    feed = json.loads(iris.cls("Packline.Zones").Json()).get("feed", {}).get("state", "none")
    # Real readings lead (zones.from_readings); the spells keep the forecast's own estimate.
    readings = json.loads(me.FromReadings(loc))
    return json.dumps({"location": loc, "threshold": t, "now": now,
                       "uploadError": g["WeatherUploadError", loc] or None,
                       "rule": weather.rule(t, inside), "source": source, "basis": weather.basis_line(inside, fitted, feed),
                       "fit": {"zones": fits, "fitted": fitted, "settingC": float(me.InsideC()),
                               "lines": fit.lines(fits, float(me.InsideC()))},
                       "fetchedAt": g["WeatherFetched"] or None, "issuedAt": g["WeatherIssued"] or None,
                       "realDay": weather.real_day(g["WeatherShift"]) if source == "nws" else None,
                       "outdoor": outdoor,
                       "state": alerts.state_at(rows, now, t), "readings": rows,
                       "spells": spells, "measured": measured, "fromReadings": readings,
                       # A zone reading damp now: act now, not before the spell (zones.act_now).
                       "actNow": zones.act_now(readings, t),
                       # How the first spell's estimate is worked out, in one line (the Weather page).
                       "method": weather.method_line(spells[0].get("dewC"), spells[0].get("inC", inside), spells[0].get("peak"), fitted) if spells else None,
                       # What the worst-case estimate assumes, and that a reading replaces it (Weather, beside the spell).
                       "worstCase": weather.estimate_line() if spells else None,
                       # The action that moves the number (the damp card's): the room warmed to 18 °C.
                       "step": (weather.warm_step(spells[0], t, inside) or weather.DAMP_STEP) if spells else None})
}

}

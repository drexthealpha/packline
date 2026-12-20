/// Packline REST API, web application /packline (namespace SC).
///   GET  /                                   the screens (src/web/index.html, built from src/ui)
///   GET  /suppliers, /lots/PART004, ...      from a browser: sent on to /#/suppliers, the page (ToPage)
///   GET  /assets/<file>                      their script and style files (src/web/assets)
///   POST /signin {"user", "password"}        sign the browser's session in (the page's own form); POST /signout
///   GET  /me                                 who is signed in ("" when nobody)
///   GET  /info                               routes, snapshot date and today (Packline.Today)
///   GET  /lots/next?item=PART004[&asof=2026-12-11][&minDays=21][&qty=150]   task 2 (minDays: the ship rule in Settings)
///   GET  /board[?asof=2026-12-11]            everything on the screen, as JSON
///   GET  /week/whatif[?arrival=<uid>&days=2] one shipment or PO comes days late: which store orders of the week then
///                                            miss their ship date (no arrival: the arrivals to choose from)
///   GET  /humidity                           readings, current alert state, damp spells (task 3)
///   POST /humidity/check                     fetch the forecast now and raise issues (?forecast=keep: from the stored forecast)
///   GET  /zones                              zone sensor readings (none until a sensor sends some), damp spells per zone
///   POST /zones/readings {"zone", "time", "humidity", "temperatureC"} or a list of them
///                                            a real sensor's readings into SC_Data.ZoneReading; the same zone and hour replaces the earlier one
///   GET  /production/errors[?days=7]         the production's errors and warnings by component and kind (Ideas DPI-I-772)
///   GET  /suppliers/SUP-0005[?asof=...]      one supplier: late deliveries, open POs
///   GET  /issues                             the SCO issues Packline raised, with status, owner, next step
///   POST /issues/<uid>/done  {"note", "option"}  close it in SCO; when its SOP waits for Sam's choice, that
///                                            choice (option, default the recommended one) goes to SCO's completeissueworkflow
///   POST /issues/<uid>/undo                  open it again in SCO
///   POST /issues/<uid>/ready                 an issue for a later day stays open; SCO notes the precaution is in hand
///   POST /suppliers/SUP-0005/call {"note", "ref", "date"} or {"note", "answers": [...], "rest": "onTime"}
///                                            log a call and its answers: the "Call" line closes once every order it asks about has one
///                                            in SCO; ref and date: a new date for that PO or shipment, saved in SCO
///                                            and read back from it (savedInSco: object, full uid, field, value)
///   POST /dates/<changeId>/undo              put back the date a call wrote into SCO (savedInSco.changeId); the
///                                            change stays in Packline_Data.DateChange, marked undone (who, when)
///   POST /orders {"item", "qty"}             order the rest of a short pick: a real purchase order in SCO (201, what SCO keeps)
///   DELETE /orders/<uid>                     cancel a purchase order Packline placed
///   GET  /check                              "Check everything": one pass or fail per contest task, with what it found
///   GET  /kpis                               Packline's eight Business KPIs, as SCO reports them
///   GET  /bi                                 the IRIS BI dashboard's "Warehouse today" tiles (KPI Packline/Warehouse)
///   GET  /bi/tables                          the IRIS BI dashboard's four tables and charts as rows (its pivots), for the phone page
///   GET  /settings                           the settings: damp air (warehouse air, threshold, outdoor watch issues) and the ship rule
///   POST /settings {"setPointC", "humidityThreshold", "dehumidifier", "outdoorIssue", "day21Ships", "basketNearDated", "forecast"}   change them (400 on a bad value)
/// Errors are JSON {"error": "..."}: 400 a bad argument or body (nothing is changed), 404 an
/// unknown supplier, issue, item or route (a known item with no shippable lot is a 200 with
/// "lot": null and the skipped lots), 405 a method the route does not take, 502 the
/// weather source did not answer.
Class Packline.API Extends %CSP.REST
{

Parameter CHARSET = "utf-8";

Parameter CONTENTTYPE = "application/json";

Parameter HandleCorsRequest = 1;

Parameter SNAPSHOT = "2026-12-11";

/// A CSP session per browser: after POST /signin the session keeps the user, so the pages
/// send no password with each request (and the browser shows no login box of its own).
Parameter UseSession As Integer = 1;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/" Method="GET" Call="Screen"/>
<Route Url="/signin" Method="POST" Call="SignIn"/>
<Route Url="/signout" Method="POST" Call="SignOut"/>
<Route Url="/me" Method="GET" Call="Me"/>
<Route Url="/assets/:file" Method="GET" Call="Asset"/>
<Route Url="/info" Method="GET" Call="Info"/>
<Route Url="/lots/next" Method="GET" Call="NextLot"/>
<Route Url="/board" Method="GET" Call="Board"/>
<Route Url="/week/whatif" Method="GET" Call="WhatIf"/>
<Route Url="/humidity" Method="GET" Call="Humidity"/>
<Route Url="/humidity/check" Method="POST" Call="HumidityCheck"/>
<Route Url="/zones" Method="GET" Call="Zones"/>
<Route Url="/zones/readings" Method="POST" Call="ZoneReadings"/>
<Route Url="/production/errors" Method="GET" Call="ProductionErrors"/>
<Route Url="/suppliers/:id" Method="GET" Call="Supplier"/>
<Route Url="/issues" Method="GET" Call="Issues"/>
<Route Url="/issues/:uid/done" Method="POST" Call="IssueDone"/>
<Route Url="/issues/:uid/undo" Method="POST" Call="IssueUndo"/>
<Route Url="/issues/:uid/ready" Method="POST" Call="IssueReady"/>
<Route Url="/suppliers/:id/call" Method="POST" Call="SupplierCall"/>
<Route Url="/dates/:id/undo" Method="POST" Call="DateUndo"/>
<Route Url="/check" Method="GET" Call="Check"/>
<Route Url="/orders" Method="POST" Call="PlaceOrder"/>
<Route Url="/orders/:uid" Method="DELETE" Call="CancelOrder"/>
<Route Url="/kpis" Method="GET" Call="Kpis"/>
<Route Url="/bi" Method="GET" Call="BiTiles"/>
<Route Url="/bi/tables" Method="GET" Call="BiTables"/>
<Route Url="/settings" Method="GET" Call="Settings"/>
<Route Url="/settings" Method="POST" Call="SaveSettings"/>
</Routes>
}

/// The web application accepts a password or no login at all, so that a browser gets
/// here. Without a login only the page itself, its files and POST /signin are served: the
/// page shows its own sign-in form. Every other route answers 401 in JSON, with no Basic
/// challenge, so the browser shows no login box. A script still signs in per request
/// with Basic auth (curl -u); such a request's session ends with it.
ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
    if ..ToPage(pUrl, pMethod) {
        set pContinue = 0
    } elseif ..NoRoute(pUrl, pMethod) {
        set pContinue = 0
    } elseif ($username = "UnknownUser") && '((pUrl = "/") || ($extract(pUrl, 1, 8) = "/assets/") || (pUrl = "/signin") || (pUrl = "/me")) {
        set pContinue = 0
        do ..Fail(..#HTTP401UNAUTHORIZED, "Sign in first.")
    }
    if $get(%request.CgiEnvs("HTTP_AUTHORIZATION")) '= "", $isobject($get(%session)) set %session.EndSession = 1
    quit $$$OK
}

/// {"user", "password"}: signs the browser's session in as that IRIS user, with IRIS's own
/// password check; 401 when it fails. The password is not kept.
ClassMethod SignIn() As %Status
{
    set text = ""
    if $isobject(%request.Content) { do %request.Content.Rewind() while '%request.Content.AtEnd { set text = text_%request.Content.Read(32000) } }
    try { set obj = ##class(%DynamicObject).%FromJSON(text) } catch { set obj = "" }
    if '$isobject(obj) || (obj.user = "") {
        do ..Fail(..#HTTP400BADREQUEST, "send JSON like {""user"": ""sam"", ""password"": ""packline-demo""}")
        quit $$$OK
    }
    set sc = %session.Login(obj.user, obj.password)
    if $$$ISERR(sc) || ($username = "UnknownUser") {
        do ..Fail(..#HTTP401UNAUTHORIZED, "Wrong user name or password.")
        quit $$$OK
    }
    write {"user":($username)}.%ToJSON()
    quit $$$OK
}

/// Ends the browser's session: the next request needs a sign-in again.
ClassMethod SignOut() As %Status
{
    if $isobject($get(%session)) do %session.Logout(1) set %session.EndSession = 1
    write {"user":""}.%ToJSON()
    quit $$$OK
}

/// Who is signed in: {"user": ""} when nobody, so the page asks this first and shows its
/// sign-in form without a 401 in the browser's console.
ClassMethod Me() As %Status
{
    write {"user":($select($username = "UnknownUser": "", 1: $username))}.%ToJSON()
    quit $$$OK
}

/// Not called Page: that name is the REST base class entry point for every request.
/// The screens are one page with hash routes (#/suppliers, #/lots/PART004, ...), so this
/// one file and its assets are all IRIS serves: no rewrite rules (a typed page address is
/// sent on to its hash route: ToPage).
ClassMethod Screen() As %Status
{
    do %response.SetHeader("Cache-Control", "no-cache")
    quit ..SendFile("index.html", "text/html")
}

/// A page address typed or bookmarked in a browser, such as /packline/suppliers or
/// /packline/lots/PART004: the browser is sent on to /packline/#/suppliers, where the
/// screens answer it. Only for a GET that asks for HTML (a browser opening an address, not
/// the page's own fetches or curl), on a page's path or a path with no route; any other
/// path keeps its JSON answer, and an unknown one is still a JSON 404.
ClassMethod ToPage(url As %String, method As %String) As %Boolean
{
    quit:((method '= "GET") || (url = "/") || ($extract(url, 1, 8) = "/assets/")) 0
    quit:($get(%request.CgiEnvs("HTTP_ACCEPT")) '[ "text/html") 0
    set path = $zstrip(url, ">", "/")
    if '$listfind($listbuild("suppliers", "lots", "weather", "orders", "issues", "settings"), $piece(path, "/", 2)) {
        quit:(..DispatchMap(url, method, .verbs, .args) '= "") 0
    }
    set %response.Status = "302 Found"
    do %response.SetHeader("Location", %request.Application_"#"_path)
    quit 1
}

/// Built file names carry a content hash, so they can be cached for good.
ClassMethod Asset(file As %String) As %Status
{
    set ext = $zconvert($piece(file, ".", *), "L")
    set type = $case(ext, "js":"text/javascript", "css":"text/css", "svg":"image/svg+xml", "json":"application/json", :"")
    if (type = "") || (file [ "..") || (file '? 1.(1AN,1"-",1"_",1".")) {
        set %response.Status = ..#HTTP404NOTFOUND
        quit $$$OK
    }
    do %response.SetHeader("Cache-Control", "public, max-age=31536000, immutable")
    // The answer depends on Accept-Encoding: caches must keep the two versions apart.
    do %response.SetHeader("Vary", "Accept-Encoding")
    // Compressed when the browser accepts it: about a third of the bytes on a phone network.
    if $zconvert($get(%request.CgiEnvs("HTTP_ACCEPT_ENCODING")), "L") [ "gzip" set %response.GzipOutput = 1
    quit ..SendFile("assets/"_file, type)
}

ClassMethod SendFile(path As %String, type As %String) As %Status
{
    set full = $get(^Packline("WebDir"))_path
    if '##class(%File).Exists(full) {
        set %response.Status = ..#HTTP404NOTFOUND
        quit $$$OK
    }
    set %response.ContentType = type
    set file = ##class(%Stream.FileCharacter).%New()
    set file.TranslateTable = "UTF8"
    $$$QuitOnError(file.LinkToFile(full))
    quit file.OutputToDevice()
}

ClassMethod Info() As %Status
{
    write {"app":"packline","snapshot":(..#SNAPSHOT),"today":(##class(Packline.Today).Date()),
           "routes":["/lots/next?item=PART004","/lots/next?item=PART004&qty=150","/board","/humidity","POST /humidity/check","/zones","POST /zones/readings","/production/errors?days=7",
                     "/suppliers/SUP-0005","/issues","POST /issues/<uid>/done","POST /issues/<uid>/undo",
                     "POST /suppliers/SUP-0005/call","POST /dates/<changeId>/undo","/week/whatif","POST /orders","DELETE /orders/<uid>","/check","/kpis","/bi","/bi/tables","/settings","POST /settings","POST /signin","POST /signout","/me"]}.%ToJSON()
    quit $$$OK
}

ClassMethod NextLot() As %Status
{
    set item = $get(%request.Data("item", 1))
    if item = "" {
        set %response.Status = ..#HTTP400BADREQUEST
        write {"error":"item is required, e.g. /lots/next?item=PART004"}.%ToJSON()
        quit $$$OK
    }
    set asof = $get(%request.Data("asof", 1), ##class(Packline.Today).Date())
    if '$zdateh(asof, 3, , , , , , , "") {
        set %response.Status = ..#HTTP400BADREQUEST
        write {"error":"asof must be a date like 2026-12-11"}.%ToJSON()
        quit $$$OK
    }
    // qty and minDays: whole numbers above 0, or a 400 that says which one is wrong.
    set err = ##class(Packline.Lots).WholeArg("minDays", $get(%request.Data("minDays", 1)), ##class(Packline.Lots).Window(), .minDays)
    if err = "" set err = ##class(Packline.Lots).WholeArg("qty", $get(%request.Data("qty", 1)), 0, .qty)
    if err '= "" {
        set %response.Status = ..#HTTP400BADREQUEST
        write {"error":(err_", e.g. /lots/next?item=PART004&qty=150&minDays=21")}.%ToJSON()
        quit $$$OK
    }
    set id = ##class(Packline.Lots).ItemId(item)
    if id = "" {
        set %response.Status = ..#HTTP404NOTFOUND
        write {"error":("no item "_item_" in SC_Data.Product"), "item":(item)}.%ToJSON()
        quit $$$OK
    }
    // From here on the stored id: "part004" answers as PART004 does.
    set item = id
    set res = ##class(Packline.Lots).Next(item, asof, minDays, qty)
    // Short: the arrivals to chase, by PO (Embedded Python, card 1's rule); without Python
    // the plan still answers, without them.
    if +res.shortfall > 0 {
        try { set res.arrivals = ##class(%DynamicArray).%FromJSON(##class(Packline.Board).ArrivalsJson(item, asof, res.shortfall)) } catch { }
    }
    // A known item with no lot that can still ship is a valid answer: 200 with "lot": null and
    // the lots it skipped, each with its reason (only an unknown item is a 404, above).
    if res.lot = "" do res.%Set("lot", "", "null")
    write res.%ToJSON()
    quit $$$OK
}

ClassMethod Board() As %Status
{
    quit:'..AsOf(.asof) $$$OK
    write ##class(Packline.Board).Json(asof)
    quit $$$OK
}

/// The what-if lever (Packline.Board.WhatIfJson): 400 a bad days, 404 an unknown arrival.
ClassMethod WhatIf() As %Status
{
    quit:'..AsOf(.asof) $$$OK
    set arrival = $get(%request.Data("arrival", 1))
    set err = ##class(Packline.Lots).WholeArg("days", $get(%request.Data("days", 1)), 1, .days)
    if (err = "") && (days > 14) set err = "days must be 14 or fewer"
    if err '= "" do ..Fail(..#HTTP400BADREQUEST, err_", e.g. /week/whatif?arrival=<uid>&days=2") quit $$$OK
    set out = ##class(Packline.Board).WhatIfJson(asof, arrival, days)
    if out = "" do ..Fail(..#HTTP404NOTFOUND, "no shipment or PO "_arrival_" due this week; GET /packline/week/whatif lists them") quit $$$OK
    write out
    quit $$$OK
}

ClassMethod Humidity() As %Status
{
    write ##class(Packline.Humidity).Json()
    quit $$$OK
}

ClassMethod Zones() As %Status
{
    write ##class(Packline.Zones).Json()
    quit $$$OK
}

/// A real sensor's readings (Packline.Zones.Save): 201 with what was saved, or 400 and why.
ClassMethod ZoneReadings() As %Status
{
    set type = %request.ContentType
    set:type="" type = $get(%request.CgiEnvs("CONTENT_TYPE"))
    if $zconvert($zstrip($piece(type, ";"), "<>W"), "L") '= "application/json" {
        do ..Fail(..#HTTP400BADREQUEST, "the body must be JSON (Content-Type: application/json), e.g. "_##class(Packline.Zones).Example())
        quit $$$OK
    }
    set text = "", body = %request.Content
    if $isobject(body) { do body.Rewind() while 'body.AtEnd { set text = text_body.Read(32000) } }
    set out = ##class(%DynamicObject).%FromJSON(##class(Packline.Zones).Save(text))
    if out.error '= "" do ..Fail(..#HTTP400BADREQUEST, out.error) quit $$$OK
    set %response.Status = "201 Created"
    write out.%ToJSON()
    quit $$$OK
}

ClassMethod ProductionErrors() As %Status
{
    set err = ##class(Packline.Lots).WholeArg("days", $get(%request.Data("days", 1)), 7, .days)
    if (err = "") && (days > 90) set err = "days must be 90 or fewer"
    if err '= "" do ..Fail(..#HTTP400BADREQUEST, err_", e.g. /production/errors?days=7") quit $$$OK
    write ##class(Packline.ProductionErrors).Json(days)
    quit $$$OK
}

ClassMethod HumidityCheck() As %Status
{
    quit:'..ReadBody(.body) $$$OK
    // ?forecast=keep (the Weather page, right after a meter reading): the issues are raised again
    // from the forecast already stored, without fetching it, so saving a reading takes no wait.
    if $get(%request.Data("forecast", 1)) = "keep" {
        set sc = ##class(Packline.Humidity).Recheck(.changes)
        if $$$ISERR(sc) do ..Fail(..#HTTP500INTERNALSERVERERROR, "SCO's damp-air issues could not be updated: "_$system.Status.GetErrorText(sc)) quit $$$OK
        write ##class(Packline.Humidity).Reply(changes.%ToJSON())
        quit $$$OK
    }
    set sc = ##class(Packline.Humidity).Check(.raised, .changes, .stage)
    // A forecast that could not be fetched is counted with the hourly service's own failures
    // (GET /production/errors): a 502 in a plain sentence, the raw error in the event log.
    // A fault after the forecast came in (SCO's issues, the cube) is no weather failure: a 500
    // that says what failed, logged as a warning.
    if $$$ISERR(sc) && (stage = "fetch") {
        do ##class(Packline.ProductionErrors).LogFetchError($system.Status.GetErrorText(sc))
        do ..Fail("502 Bad Gateway", "The weather source did not answer, so the last forecast is kept. Try again later.")
        quit $$$OK
    }
    if $$$ISERR(sc) {
        set what = $select(stage = "cube": "the humidity chart's data", 1: "SCO's damp-air issues")
        do ##class(Packline.ProductionErrors).LogIssueWarning("The forecast is in, but "_what_" could not be updated: "_$system.Status.GetErrorText(sc))
        do ..Fail(..#HTTP500INTERNALSERVERERROR, "The forecast is in, but "_what_" could not be updated: "_$zstrip($piece($system.Status.GetErrorText(sc), "ERROR #5001: ", *), ">", ".")_".")
        quit $$$OK
    }
    // The counts, the damp-air issues open now and one sentence: zeros right after setup
    // read as "already raised", not as "nothing found".
    write ##class(Packline.Humidity).Reply(changes.%ToJSON())
    quit $$$OK
}

ClassMethod Supplier(id As %String) As %Status
{
    quit:'..AsOf(.asof) $$$OK
    quit:'..KnownSupplier(id) $$$OK
    write ##class(Packline.Board).SupplierJson(id, asof)
    quit $$$OK
}

/// The issues Packline raised in SCO, newest first: WXUP-... a forecast SCO's Data Integration
/// pipeline did not load (Packline.Humidity.UploadIssue), HUMO-... one low-severity watch issue
/// per spell of outdoor humidity at 85% or more, DO-... one per "Do first" line, CALL-... a
/// call logged; and the issues SCO itself raises from its issue KPIs (StockExpiringRate, one
/// per lot too late for stores, kind "kpi"; StockPackFirst, one per lot to pick first, kind
/// "packFirst"; WarehouseHumidityHigh, one per damp spell, kind "damp"; SCO closes each when
/// its record leaves the KPI).
/// Each with its SCO status, resolution note, owner and next step (from issueData).
ClassMethod Issues() As %Status
{
    set out = []
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT uid, description, severity, impactedObjectType, impactedObjectId, triggerObjectId, status, resolutionNote,"
        _" CASE WHEN status = 'closed' THEN COALESCE(closeTime, lastUpdatedTime) END AS closeTime, issueData FROM SC_Data.Issue"
        _" WHERE uid %STARTSWITH 'HUM-' OR uid %STARTSWITH 'HUMO-' OR uid %STARTSWITH ? OR uid %STARTSWITH ? OR uid %STARTSWITH 'WXUP-'"
        _" OR (triggerType = 'KPI' AND triggerObjectId IN ('StockExpiringRate', 'StockPackFirst', 'WarehouseHumidityHigh')) ORDER BY ID DESC", ##class(Packline.Actions).Line(), ##class(Packline.Actions).CallPrefix())
    if rs.%SQLCODE < 0 quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    while rs.%Next() {
        set kind = $case($piece(rs.uid, "-"), "HUM":"damp", "HUMO":"outdoor", "CALL":"call", "CALLTEST":"call", "DO":"doFirst", "DOTEST":"doFirst", "WXUP":"upload", :"")
        if kind = "" set kind = $case(rs.triggerObjectId, "StockPackFirst":"packFirst", "WarehouseHumidityHigh":"damp", :"kpi")
        set row = {"uid":(rs.uid), "kind":(kind), "description":(rs.description), "severity":(+rs.severity),
                   "objectType":(rs.impactedObjectType), "objectId":(rs.impactedObjectId),
                   "trigger":(rs.triggerObjectId), "status":($select(rs.status = "closed": "closed", 1: "open")), "scoStatus":(rs.status), "note":(rs.resolutionNote),
                   "closed":(rs.closeTime), "owner":"", "nextStep":""}
        // A call line SCO is closing in the background (Packline.Actions.DoneSoon): closed now.
        if (row.status = "open") && ##class(Packline.Actions).Closing(rs.uid) set row.status = "closed", row.closed = $zdatetime($horolog, 3)
        try {
            set data = ##class(%DynamicObject).%FromJSON(rs.issueData)
            set row.owner = data.owner, row.nextStep = data.nextStep
            // SCO's description holds whole sentences that fit its 128 characters; the full
            // line, when longer, is kept in issueData.
            if data.text '= "" set row.description = data.text
            // A lot issue: its lot, as Packline.LotIssues wrote it, for the page's grouping.
            if data.productId '= "" set row.productId = data.productId, row.quantity = +data.quantity, row.expirationDate = data.expirationDate
        } catch { }
        // The SOP: the analysis SCO keeps on the issue (Packline.DampAirSOP, ExpiringLotSOP,
        // LateSupplierSOP), for the kinds that get one.
        if (kind = "damp") || (kind = "kpi") || (kind = "packFirst") || ((kind = "doFirst") && (##class(Packline.Workflow).ProcessFor(rs.uid) '= "")) set row.workflow = ##class(Packline.Workflow).Latest(rs.uid)
        if ((kind = "kpi") || (kind = "packFirst")) && (row.productId = "") {
            // Not worded yet (SCO raised it after the last hourly run): the lot from SC_Data.
            set lot = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, quantity, TO_CHAR(expirationDate,'YYYY-MM-DD') AS exp FROM SC_Data.ProductInventory WHERE uid = ?", rs.impactedObjectId)
            if lot.%Next() set row.productId = lot.productId, row.quantity = +lot.quantity, row.expirationDate = lot.exp
        }
        do out.%Push(row)
    }
    write {"count":(out.%Size()), "issues":(out)}.%ToJSON()
    quit $$$OK
}

ClassMethod IssueDone(uid As %String) As %Status
{
    quit:'..ReadBody(.body) $$$OK
    quit:'..KnownIssue(uid, 1) $$$OK
    set sc = ##class(Packline.Actions).Done(uid, body.note, body.option)
    if $$$ISERR(sc) && ($system.Status.GetErrorText(sc) [ " is not one of ") { do ..Fail(..#HTTP400BADREQUEST, $piece($system.Status.GetErrorText(sc), ": ", 2, *)) quit $$$OK }
    if $$$ISERR(sc) && ($system.Status.GetErrorText(sc) [ "has no SOP waiting") { do ..Fail("409 Conflict", $piece($system.Status.GetErrorText(sc), ": ", 2, *)) quit $$$OK }
    quit ..Reply(sc, uid, "closed")
}

ClassMethod IssueReady(uid As %String) As %Status
{
    quit:'..ReadBody(.body) $$$OK
    quit:'..KnownIssue(uid, 0) $$$OK
    quit ..Reply(##class(Packline.Actions).Ready(uid), uid, "open")
}

ClassMethod IssueUndo(uid As %String) As %Status
{
    quit:'..ReadBody(.body) $$$OK
    quit:'..KnownIssue(uid, 0) $$$OK
    quit ..Reply(##class(Packline.Actions).Undo(uid), uid, "open")
}

/// A call and what the supplier answered: body "ref" and "date" (one order), or "answers"
/// ([{"ref", "date"} or {"ref", "onTime": true}], several at once), and "rest": "onTime" (every
/// order the call asks about with no answer yet is on time as planned). Each new date goes into
/// SCO's PO or shipment first (Packline.SCO.Redate); a bad one is a 400 and no call is logged.
/// The call's line closes only once every order the card asked about has an answer
/// (Packline.Actions.LogCall); the reply says how many are answered and which are left.
ClassMethod SupplierCall(id As %String) As %Status
{
    quit:'..ReadBody(.body) $$$OK
    quit:'..KnownSupplier(id) $$$OK
    set note = body.note, given = []
    if body.ref '= "" do given.%Push({"ref":(body.ref), "value":(body.date)})
    if $isobject(body.answers) { set it = body.answers.%GetIterator() while it.%GetNext(, .a) { do given.%Push(a) } }
    set asks = "[]"
    if given.%Size() || (body.rest '= "") set asks = ##class(Packline.Actions).Asks(id)
    // Check every answer before anything is written.
    set it = given.%GetIterator()
    while it.%GetNext(, .a) {
        if a.value = "onTime" {
            set a.ref = ##class(Packline.Actions).Resolve(asks, a.ref)
            if a.ref = "" { do ..Fail(..#HTTP400BADREQUEST, "on time answers only an order this call asks about: a PO due by the week's end or a shipment past its PO date") return $$$OK }
            continue
        }
        set d = $zdateh(a.value, 3, , , , , , , "")
        set today = ##class(Packline.Today).Date()
        if (a.value '? 4N1"-"2N1"-"2N) || (d = "") || (d < $zdateh(today, 3)) || (d > ($zdateh(today, 3) + 90)) {
            do ..Fail(..#HTTP400BADREQUEST, "date must be a day from "_today_" to 90 days later, like "_$zdate($zdateh(today, 3) + 4, 3))
            return $$$OK
        }
    }
    if body.rest = "onTime" {
        set done = ##class(Packline.Actions).Answers(id), mine = {}
        set it = given.%GetIterator()
        while it.%GetNext(, .a) { set full = ##class(Packline.Actions).Resolve(asks, a.ref) do:full'="" mine.%Set(full, 1) }
        set it = ##class(%DynamicArray).%FromJSON(asks).%GetIterator()
        while it.%GetNext(, .k) { do:(done.%Get(k.ref) = "")&&'mine.%Get(k.ref) given.%Push({"ref":(k.ref), "value":"onTime"}) }
    }
    set first = "", failed = 0, ids = [], it = given.%GetIterator()
    while it.%GetNext(, .a) {
        continue:a.value="onTime"
        // An order the call asks about, by its full uid (a shipment by its PO, as its label reads).
        set full = ##class(Packline.Actions).Resolve(asks, a.ref)
        set:full'="" a.ref = full
        set sc = ##class(Packline.SCO).Redate(id, a.ref, a.value, .what, .saved)
        if $$$ISERR(sc) {
            set text = $system.Status.GetErrorText(sc)
            if text [ "no open PO" { do ..Fail(..#HTTP400BADREQUEST, $piece(text, ": ", 2, *)) } else { do ..Fail(..#HTTP500INTERNALSERVERERROR, "SCO did not take the new date: "_$piece(text, ": ", 2, *)_". No call was logged.") }
            set failed = 1
            quit
        }
        set a.ref = saved.uid
        set:'$isobject(first) first = saved
        do:saved.changeId'="" ids.%Push(+saved.changeId)
    }
    quit:failed $$$OK
    // Every date this call wrote, for the page's Undo (POST /dates/<id>/undo each).
    set:$isobject(first) first.changeIds = ids
    set it = given.%GetIterator()
    while it.%GetNext(, .a) { do ##class(Packline.Actions).Answer(id, a.ref, a.value) }
    set said = ##class(Packline.Actions).Note(given.%ToJSON(), asks)
    set:(note '= "")&&(said '= "")&&(".!?" '[ $extract(note, *)) note = note_"."
    set note = $zstrip(note_$select((note = "") || (said = ""): "", 1: " ")_said, "<>W")
    // Always for today: today's Monday call line.
    set sc = ##class(Packline.Actions).LogCall(id, note, .uid, .progress)
    // savedInSco: the first new date as SCO's data API now returns it, with the record's full uid.
    quit ..Reply(sc, $get(uid), $select('$isobject($get(progress)): "closed", progress.left.%Size(): "open", 1: "closed"), first, $get(progress))
}

/// Puts back the date a supplier call wrote into SCO (Packline.SCO.UndoDate): 200 with what
/// SCO now keeps, 404 an unknown change, 409 one already put back or followed by a later date.
ClassMethod DateUndo(id As %String) As %Status
{
    quit:'..ReadBody(.body) $$$OK
    if (id '? 1.N) || '##class(Packline.Data.DateChange).%ExistsId(id) do ..Fail(..#HTTP404NOTFOUND, "no date change "_id) quit $$$OK
    set sc = ##class(Packline.SCO).UndoDate(id, .done)
    if $$$ISERR(sc) {
        set text = $piece($system.Status.GetErrorText(sc), ": ", 2, *)
        if (text [ "already") || (text [ "later date") { do ..Fail("409 Conflict", text) } else { do ..Fail(..#HTTP500INTERNALSERVERERROR, "SCO did not take the earlier date back: "_text) }
        quit $$$OK
    }
    write done.%ToJSON()
    quit $$$OK
}

/// "Order the rest" (Packline.SCO.CreatePO): 201 with the purchase order SCO now keeps, 400 a
/// bad item or quantity.
ClassMethod PlaceOrder() As %Status
{
    set text = ""
    if $isobject(%request.Content) { do %request.Content.Rewind() while '%request.Content.AtEnd { set text = text_%request.Content.Read(32000) } }
    try { set obj = ##class(%DynamicObject).%FromJSON(text) } catch { set obj = "" }
    set item = $select($isobject(obj): ##class(Packline.Lots).ItemId(obj.item), 1: "")
    if item = "" do ..Fail(..#HTTP400BADREQUEST, "send JSON like {""item"": ""PART004"", ""qty"": 350} for a known item") quit $$$OK
    set qty = obj.qty
    if (qty '? 1.6N) || (+qty <= 0) do ..Fail(..#HTTP400BADREQUEST, "qty must be a whole number from 1 to 999999") quit $$$OK
    set sc = ##class(Packline.SCO).CreatePO(item, +qty, .saved)
    if $$$ISERR(sc) do ..Fail(..#HTTP500INTERNALSERVERERROR, "SCO did not take the order: "_$piece($system.Status.GetErrorText(sc), ": ", 2, *)) quit $$$OK
    set %response.Status = "201 Created"
    write saved.%ToJSON()
    quit $$$OK
}

ClassMethod CancelOrder(uid As %String) As %Status
{
    set sc = ##class(Packline.SCO).CancelPO(uid)
    if $$$ISERR(sc) {
        set t = $piece($system.Status.GetErrorText(sc), ": ", 2, *)
        do ..Fail($select(t [ "no purchase order": ..#HTTP404NOTFOUND, t [ "not placed in Packline": "409 Conflict", 1: ..#HTTP500INTERNALSERVERERROR), t)
        quit $$$OK
    }
    write {"uid":(uid), "cancelled":true}.%ToJSON()
    quit $$$OK
}

ClassMethod Check() As %Status
{
    write ##class(Packline.Check).Json()
    quit $$$OK
}

ClassMethod Kpis() As %Status
{
    write {"kpis":(##class(Packline.SCO).Kpis())}.%ToJSON()
    quit $$$OK
}

/// The IRIS BI dashboard's "Warehouse today" tiles, read through IRIS BI from the same KPI
/// (Packline/Warehouse, Packline.KPI.Warehouse): caption, format and value of each, so the
/// plan page shows them without the dashboard's own sign-in.
ClassMethod BiTiles() As %Status
{
    set cls = ##class(%DeepSee.Utils).%GetKPIClass("Packline/Warehouse", .sc)
    $$$QuitOnError(sc)
    set kpi = $classmethod(cls, "%New")
    $$$QuitOnError(kpi.%OnLoadKPI())
    do kpi.%GetKPIPropertyInfo(.list)
    set out = []
    for i = 1:1:$order(list(""), -1) {
        set name = list(i)
        // The worst supplier's name goes with its OTIF tile ("who"), not as a tile of its own;
        // whom to call first is on the plan's supplier card.
        continue:(name="WorstSupplier")||(name="CallFirst")
        set row = {"name":(name), "label":($get(list(i, "caption"), name)), "format":($get(list(i, "format")))}
        do row.%Set("value", $get(kpi.%data(1, name)), "number")
        if name = "WorstOTIF" do row.%Set("who", $get(kpi.%data(1, "WorstSupplier")))
        do out.%Push(row)
    }
    write {"kpi":"Packline/Warehouse", "caption":(kpi.%GetKPICaption()), "tiles":(out)}.%ToJSON()
    quit $$$OK
}

/// The IRIS BI dashboard's late orders by store, revenue by basket, peak humidity by day and damp
/// hours by day, read by running the dashboard's own pivots through IRIS BI, so the phone page
/// (#/warehouse) shows the same rows as the laptop dashboard. An empty cell is null.
ClassMethod BiTables() As %Status
{
    set out = []
    for i = 1:1:4 {
        set name = $listget($listbuild("LateOrdersByStore", "RevenueByBasket", "HumidityByDay", "DampHoursByDay"), i)
        set title = $listget($listbuild("Late store orders: the 5 stores with the most", "Revenue booked by basket", "Peak humidity inside by day", "Damp hours by day"), i)
        set mdx = ##class(%DeepSee.Utils).%GetMDXFromPivot("Packline/"_name_".pivot", .sc)
        $$$QuitOnError(sc)
        set rs = ##class(%DeepSee.ResultSet).%New()
        $$$QuitOnError(rs.%PrepareMDX(mdx))
        $$$QuitOnError(rs.%Execute())
        set cols = [], rows = []
        for c = 1:1:rs.%GetColumnCount() {
            kill l
            do rs.%GetOrdinalLabel(.l, 1, c)
            do cols.%Push($get(l(1)))
        }
        for r = 1:1:rs.%GetRowCount() {
            kill l
            do rs.%GetOrdinalLabel(.l, 2, r)
            set vals = []
            for c = 1:1:cols.%Size() {
                set v = rs.%GetOrdinalValue(c, r)
                if v = "" { do vals.%Push("", "null") } else { do vals.%Push(+v, "number") }
            }
            do rows.%Push({"label":($get(l(1))), "values":(vals)})
        }
        do out.%Push({"name":(name), "title":(title), "columns":(cols), "rows":(rows)})
    }
    write {"tables":(out)}.%ToJSON()
    quit $$$OK
}

/// The settings the damp-air rule reads (Packline.Humidity) and the ship rule (Packline.Lots), as the page shows them.
ClassMethod Settings() As %Status
{
    write ..SettingsNow().%ToJSON()
    quit $$$OK
}

ClassMethod SettingsNow() As %DynamicObject
{
    set out = {"setPointC":(##class(Packline.Humidity).InsideC()), "humidityThreshold":(##class(Packline.Humidity).Threshold()), "forecast":(##class(Packline.Humidity).Forecast())}
    do out.%Set("dehumidifier", ##class(Packline.Humidity).Dehumidifier(), "boolean")
    do out.%Set("outdoorIssue", ##class(Packline.Humidity).OutdoorIssue(), "boolean")
    do out.%Set("day21Ships", ##class(Packline.Lots).Window() = 20, "boolean")
    do out.%Set("basketNearDated", ##class(Packline.Lots).BasketNearDated(), "boolean")
    quit out
}

/// Sets the ones in the body; a bad value is a 400 and nothing is changed. Then the damp-air
/// check runs again on the stored forecast (Packline.Humidity.Recheck), so the SCO issues
/// change at once, as the pages do; "issues" counts what changed, or says why it could not.
/// A changed ship rule rebuilds the stock cube and lets SCO's KPI task bring its lot issues
/// in line (Packline.Lots.ApplyRule); "lots" says if that failed.
ClassMethod SaveSettings() As %Status
{
    set type = %request.ContentType
    set:type="" type = $get(%request.CgiEnvs("CONTENT_TYPE"))
    set err = ..CheckSettings(%request.Content, type, .vals)
    if err '= "" do ..Fail(..#HTTP400BADREQUEST, err) quit $$$OK
    set rule = $data(vals("Day21Ships")) && (+vals("Day21Ships") '= +$get(^Packline("Day21Ships")))
    set basket = $data(vals("BasketNearDated")) && (+vals("BasketNearDated") '= +$get(^Packline("BasketNearDated")))
    // The forecast choice is not a plain global: switching it fetches the other forecast.
    set forecast = $get(vals("Forecast")), switch = (forecast '= "") && (forecast '= ##class(Packline.Humidity).Forecast())
    kill vals("Forecast")
    set point = ($data(vals("SetPointC")) && (+vals("SetPointC") '= +##class(Packline.Humidity).InsideC()))
    set:($data(vals("Dehumidifier"))&&(+vals("Dehumidifier")'=+##class(Packline.Humidity).Dehumidifier())) point = 1
    set key = ""
    for {
        set key = $order(vals(key), 1, v)
        quit:key=""
        set ^Packline(key) = v
    }
    // A new set point or dehumidifier setting: the generated sample readings are made again with
    // it, so they and the estimate keep one set of assumptions.
    do:point ##class(Packline.Zones).LoadSamples()
    if switch {
        set sc = ##class(Packline.Humidity).SwitchForecast(forecast, .changes)
        set:$$$ISERR(sc) weather = $system.Status.GetErrorText(sc)
    } else {
        set sc = ##class(Packline.Humidity).Recheck(.changes)
    }
    set out = ..SettingsNow()
    if $data(weather) {
        // The switch failed and the old forecast is back: said in plain words.
        set out.weather = {"error":($piece(weather, ": ", 2, *))}
        set sc = $$$OK
    }
    set out.issues = $select($$$ISOK(sc):changes, 1:{"error":($system.Status.GetErrorText(sc))})
    if rule {
        set sc = ##class(Packline.Lots).ApplyRule()
        set out.lots = $select($$$ISOK(sc):{"applied":true}, 1:{"error":($system.Status.GetErrorText(sc))})
    } elseif basket {
        // Only the plan's mark-down line changes: its "Do first" issue is written again.
        set sc = ##class(Packline.Actions).Reconcile()
        set:$$$ISOK(sc) sc = ##class(Packline.Actions).Raise()
        set out.lots = $select($$$ISOK(sc):{"applied":true}, 1:{"error":($system.Status.GetErrorText(sc))})
    }
    write out.%ToJSON()
    quit $$$OK
}

/// "" and the values to set (vals(global name) = value), or what is wrong. Testable without
/// a request: content is the raw body, type the Content-Type.
ClassMethod CheckSettings(content, type As %String, Output vals) As %String
{
    kill vals
    set text = ""
    if $isobject(content) {
        do content.Rewind()
        while 'content.AtEnd { set text = text_content.Read(32000) }
    } else {
        set text = $get(content)
    }
    set example = "; send JSON like {""setPointC"": 12, ""humidityThreshold"": 65, ""outdoorIssue"": true, ""day21Ships"": false, ""forecast"": ""recorded""}"
    quit:$zconvert($zstrip($piece(type, ";"), "<>W"), "L")'="application/json" "the body must be JSON (Content-Type: application/json)"_example
    try {
        set obj = ##class(%DynamicAbstractObject).%FromJSON(text)
    } catch {
        return "the body is not valid JSON"_example
    }
    quit:'obj.%IsA("%DynamicObject") "the body must be a JSON object"_example
    set it = obj.%GetIterator(), n = 0
    while it.%GetNext(.key, .v) {
        set n = n + 1, t = obj.%GetTypeOf(key)
        if key = "setPointC" {
            return:(t'="number")||(v<0)||(v>30) "setPointC must be a number from 0 to 30 (degrees C)"
            set vals("SetPointC") = $normalize(+v, 1)   // shown with one decimal everywhere
        } elseif key = "forecast" {
            return:(t'="string")||'$listfind($lb("live", "recorded"), v) "forecast must be ""live"" or ""recorded"""
            set vals("Forecast") = v
        } elseif key = "humidityThreshold" {
            return:(t'="number")||(v'=(v\1))||(v<40)||(v>95) "humidityThreshold must be a whole number from 40 to 95 (%)"
            set vals("HumidityThreshold") = +v
        } elseif key = "dehumidifier" {
            return:t'="boolean" "dehumidifier must be true or false"
            set vals("Dehumidifier") = +v
        } elseif key = "outdoorIssue" {
            return:t'="boolean" "outdoorIssue must be true or false"
            set vals("OutdoorIssue") = +v
        } elseif key = "day21Ships" {
            return:t'="boolean" "day21Ships must be true or false"
            set vals("Day21Ships") = +v
        } elseif key = "basketNearDated" {
            return:t'="boolean" "basketNearDated must be true or false"
            set vals("BasketNearDated") = +v
        } else {
            return "unknown setting "_key_example
        }
    }
    quit:'n "no setting given"_example
    quit ""
}

/// Reads the request body: none, or a JSON object whose optional "note" is text (kept to
/// 400 characters), sent as application/json. Anything else is answered 400 here, and the
/// caller changes nothing. (IRIS reads a form body, such as curl -d sends, into
/// %request.Data and leaves %request.Content empty: without the type check such a note
/// would be dropped without a word.)
ClassMethod ReadBody(Output body As %DynamicObject) As %Boolean
{
    set type = %request.ContentType
    set:type="" type = $get(%request.CgiEnvs("CONTENT_TYPE"))
    set err = ..ParseBody(%request.Content, .body, type, $get(%request.CgiEnvs("CONTENT_LENGTH")))
    if err = "" quit 1
    quit ..Fail(..#HTTP400BADREQUEST, err_"; send nothing, or JSON like {""note"": ""Ships Tuesday""} with Content-Type: application/json")
}

/// "" and the body, or what is wrong with it. Testable without a request: content is the
/// raw body (text or stream), type the Content-Type, length the Content-Length.
ClassMethod ParseBody(content, Output body As %DynamicObject, type As %String = "", length As %String = "") As %String
{
    set body = {"note":""}
    set text = ""
    if $isobject(content) {
        do content.Rewind()
        while 'content.AtEnd { set text = text_content.Read(32000) }
    } else {
        set text = $get(content)
    }
    set empty = ($zstrip(text, "<>WC") = "") && (+length = 0)
    set mime = $zconvert($zstrip($piece(type, ";"), "<>W"), "L")
    quit:'empty&&(mime'="")&&(mime'="application/json") "the body is "_mime_", not JSON"
    quit:$zstrip(text, "<>WC")="" ""
    try {
        set obj = ##class(%DynamicAbstractObject).%FromJSON(text)
    } catch {
        return "the body is not valid JSON"
    }
    quit:'obj.%IsA("%DynamicObject") "the body must be a JSON object"
    set type = obj.%GetTypeOf("note")
    quit:'$listfind($listbuild("unassigned", "null", "string", "number"), type) "note must be text"
    set body.note = $extract($zstrip(obj.%Get("note"), "<>WC"), 1, 400)
    // Sam's choice on an issue whose SOP waits for one: an option number (IssueDone).
    set t = obj.%GetTypeOf("option")
    quit:'$listfind($listbuild("unassigned", "null", "string", "number"), t) "option must be an option number, like ""1"""
    set:(t = "string")||(t = "number") body.option = $zstrip(obj.%Get("option"), "<>WC")
    // A call's new date: which PO or shipment, and the day (checked by SupplierCall).
    for key = "ref", "date" {
        quit:'$listfind($listbuild("unassigned", "null", "string"), obj.%GetTypeOf(key))
        do body.%Set(key, $zstrip(obj.%Get(key), "<>WC"))
    }
    quit:'$listfind($listbuild("unassigned", "null", "string"), obj.%GetTypeOf("ref")) "ref must be text"
    quit:'$listfind($listbuild("unassigned", "null", "string"), obj.%GetTypeOf("date")) "date must be text"
    // Several answers in one call: [{"ref", "date"} or {"ref", "onTime": true}], and "rest":
    // "onTime" for every order the call asks about that has no answer yet.
    set t = obj.%GetTypeOf("answers")
    quit:'$listfind($listbuild("unassigned", "null", "array"), t) "answers must be a list like [{""ref"": ""9c2e279b"", ""date"": ""2026-12-17""}, {""ref"": ""26af9348"", ""onTime"": true}]"
    if t = "array" {
        set it = obj.answers.%GetIterator(), list = []
        while it.%GetNext(, .a) {
            if '$isobject(a) || 'a.%IsA("%DynamicObject") return "each answer must be an object with ref, and date or onTime"
            if a.%GetTypeOf("ref") '= "string" return "each answer needs ref, the PO or shipment, as text"
            set ontime = (a.%GetTypeOf("onTime") = "boolean") && a.onTime
            if 'ontime && (a.%GetTypeOf("date") '= "string") return "answer "_a.ref_" needs a date like 2026-12-17, or onTime: true"
            do list.%Push({"ref":($zstrip(a.ref, "<>WC")), "value":($select(ontime: "onTime", 1: $zstrip(a.date, "<>WC")))})
        }
        set body.answers = list
    }
    set t = obj.%GetTypeOf("rest")
    quit:'$listfind($listbuild("unassigned", "null", "string"), t) "rest must be ""onTime"""
    if t = "string" {
        quit:obj.rest'="onTime" "rest must be ""onTime"""
        set body.rest = "onTime"
    }
    quit ""
}

/// ?asof=, a date like 2026-12-11 (default Packline's today: the snapshot, or the clock's date
/// with ./setup.sh --today), or a 400.
ClassMethod AsOf(Output asof As %String) As %Boolean
{
    set asof = $get(%request.Data("asof", 1), ##class(Packline.Today).Date())
    quit:asof?4N1"-"2N1"-"2N&&$zdateh(asof, 3, , , , , , , "") 1
    quit ..Fail(..#HTTP400BADREQUEST, "asof must be a date like 2026-12-11")
}

/// A supplier in SC_Data.Supplier, or a 404.
ClassMethod KnownSupplier(id As %String) As %Boolean
{
    quit:..SupplierExists(id) 1
    quit ..Fail(..#HTTP404NOTFOUND, "no supplier "_id_" in SC_Data.Supplier")
}

ClassMethod SupplierExists(id As %String) As %Boolean
{
    quit:id="" 0
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Supplier WHERE uid = :id)
    quit (SQLCODE = 0) && (n > 0)
}

/// A Packline issue in SCO, or (canRaise) a "Do first" line of the board not filed yet; else a 404.
ClassMethod KnownIssue(uid As %String, canRaise As %Boolean) As %Boolean
{
    quit:..IssueExists(uid, canRaise) 1
    quit ..Fail(..#HTTP404NOTFOUND, "no Packline issue "_uid_"; GET /packline/issues lists them")
}

ClassMethod IssueExists(uid As %String, canRaise As %Boolean = 0) As %Boolean
{
    quit:uid="" 0
    quit:##class(Packline.Humidity).IssueExists(uid) 1
    quit:'canRaise||($extract(uid, 1, $length(##class(Packline.Actions).Line()))'=##class(Packline.Actions).Line()) 0
    quit $isobject(##class(Packline.Actions).Item(uid))
}

/// Sets the status and writes {"error": text}. Returns 0, so a check reads quit:'..Check() $$$OK.
ClassMethod Fail(status As %String, text As %String) As %Boolean
{
    set %response.Status = status
    write {"error":(text)}.%ToJSON()
    quit 0
}

/// An unknown path or a method the path does not take, answered in JSON (404 or 405 with
/// an Allow header), not with the REST base class's empty page.
ClassMethod NoRoute(url As %String, method As %String) As %Boolean
{
    quit:method="OPTIONS" 0
    set match = ..DispatchMap(url, method, .verbs, .args)
    quit:match'="" 0
    set verbs = $zstrip($replace($replace(verbs, ",OPTIONS", ""), "OPTIONS", ""), "<>", ",")
    if verbs = "" {
        do ..Fail(..#HTTP404NOTFOUND, "no route "_url_"; GET /packline/info lists them")
    } else {
        do %response.SetHeader("Allow", verbs)
        do ..Fail(..#HTTP405METHODNOTALLOWED, method_" is not allowed on "_url_"; use "_verbs)
    }
    quit 1
}

/// The issue as SCO now has it, or the error SCO gave (the request itself was checked
/// already, so that is a 500).
ClassMethod Reply(sc As %Status, uid As %String, want As %String, saved As %DynamicObject = "", progress As %DynamicObject = "") As %Status [ Private ]
{
    // What SCO now keeps for the issue, any kind (the mark-down lot issues SCO's KPI raises too),
    // read back after the change, so the answer says what was saved even when a step failed.
    set status = "", note = ""
    &sql(SELECT status, resolutionNote INTO :status, :note FROM SC_Data.Issue WHERE uid = :uid)
    if SQLCODE set status = "", note = ""
    if $$$ISERR(sc) {
        set why = $zstrip($piece($system.Status.GetErrorText(sc), ": ", 2, *), ">", ".")
        set now = $select(status = "": "is not in SCO", 1: "is "_status_" in SCO")
        if $isobject(saved) {
            set text = "The new date "_saved.value_" was saved in SCO, but the call was not logged: "_why_". The call issue "_now_"."
        } else {
            set text = "SCO did not take the change: "_why_". The issue "_now_"."
        }
        set %response.Status = ..#HTTP500INTERNALSERVERERROR
        set out = {"error":(text), "uid":(uid), "status":(status)}
        if $isobject(saved) set out.savedInSco = saved
        write out.%ToJSON()
        quit $$$OK
    }
    if status = "" set status = want
    // A call line SCO is closing in the background (Packline.Actions.DoneSoon): closed, with its note.
    if (status '= "closed") && ##class(Packline.Actions).Closing(uid) set status = "closed", note = ##class(Packline.Actions).ClosingNote(uid)
    set out = {"uid":(uid), "status":(status), "note":(note)}
    if $isobject(saved) set out.savedInSco = saved
    // A call: how many of the orders it asks about have an answer, and which are left.
    if $isobject(progress) {
        set out.asked = progress.asked, out.answered = progress.answered, out.left = progress.left
        // The line stays open: the note is the call's own (its CALL- issue).
        if (note = "") && (progress.callUid '= "") {
            set call = progress.callUid
            &sql(SELECT resolutionNote INTO :cn FROM SC_Data.Issue WHERE uid = :call)
            if SQLCODE = 0 set out.note = cn, out.call = call
        }
    }
    write out.%ToJSON()
    quit $$$OK
}

}

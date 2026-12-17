/// The REST API's answers to bad requests, through the real dispatcher (Packline.API's
/// UrlMap) with a request built in the process: 400 for a bad body or argument, and then
/// nothing is changed in SCO; 404 for an unknown supplier, issue, item or route; 405 for a
/// method the route does not take. Run with scripts/test-iris.sh.
Class Packline.Test.API Extends Packline.Test.Case
{

/// A malformed body is a 400 and logs no call; a body that is not an object, or a note
/// that is not text, too.
Method TestBadBodyChangesNothing()
{
    set before = ..Calls("SUP-0001")
    for body = "{not json", "[1,2]", """note""", "{""note"":{""a"":1}}", "{""note"":[1]}" {
        set out = ..Call("POST", "/suppliers/SUP-0001/call", body, .status)
        do $$$AssertEquals(status, 400, "call with body "_body_" is 400")
        do $$$AssertTrue($isobject(out) && (out.error '= ""), "with an error message")
        set out = ..Call("POST", "/issues/DO-2026-12-11-pull/done", body, .status)
        do $$$AssertEquals(status, 400, "done with body "_body_" is 400")
        set out = ..Call("POST", "/issues/DO-2026-12-11-pull/undo", body, .status)
        do $$$AssertEquals(status, 400, "undo with body "_body_" is 400")
        set out = ..Call("POST", "/humidity/check", body, .status)
        do $$$AssertEquals(status, 400, "forecast check with body "_body_" is 400")
    }
    do $$$AssertEquals(..Calls("SUP-0001"), before, "no call was logged")
    // The body rules on their own.
    do $$$AssertEquals(##class(Packline.API).ParseBody("", .b), "", "no body is fine")
    do $$$AssertEquals(b.note, "")
    do $$$AssertEquals(##class(Packline.API).ParseBody("{""note"":"" Ships Tuesday ""}", .b), "")
    do $$$AssertEquals(b.note, "Ships Tuesday", "note read and trimmed")
    do $$$AssertEquals(##class(Packline.API).ParseBody("{}", .b), "", "an empty object is fine")
    do $$$AssertNotEquals(##class(Packline.API).ParseBody("{not json", .b), "", "malformed JSON is refused")
    do $$$AssertEquals(##class(Packline.API).ParseBody("{""note"":""x""}", .b, "application/json; charset=utf-8", 12), "", "JSON with a charset is fine")
    do $$$AssertNotEquals(##class(Packline.API).ParseBody("", .b, "application/x-www-form-urlencoded", 8), "", "a form body is refused (IRIS leaves Content empty)")
    do $$$AssertNotEquals(##class(Packline.API).ParseBody("{""note"":""x""}", .b, "text/plain", 12), "", "JSON sent as text/plain is refused")
    do $$$AssertEquals(##class(Packline.API).ParseBody("", .b, "application/x-www-form-urlencoded", 0), "", "an empty form body is no body")
}

/// A note sent as a form body (curl -d's default) is a 400 and logs no call, on every POST
/// route; the same note as JSON is taken.
Method TestFormBodyIsRefused()
{
    set before = ..Calls("SUP-0001")
    for url = "/suppliers/SUP-0001/call", "/issues/DO-2026-12-11-pull/done", "/issues/DO-2026-12-11-pull/undo", "/humidity/check" {
        set out = ..Call("POST", url, "note=Ships+Tuesday", .status, , "application/x-www-form-urlencoded")
        do $$$AssertEquals(status, 400, "form body on "_url_" is 400")
        do $$$AssertTrue($isobject(out) && (out.error [ "JSON"), "the message asks for JSON")
        set out = ..Call("POST", url, "{""note"":""Ships Tuesday""}", .status, , "text/plain")
        do $$$AssertEquals(status, 400, "text/plain body on "_url_" is 400")
    }
    do $$$AssertEquals(..Calls("SUP-0001"), before, "no call was logged")
}

/// Packline's own sign-in, over HTTP through the web gateway as a browser does it: without a
/// login only the page is served, and the API answers 401 in JSON with no Basic challenge
/// (no browser login box); POST /signin with a wrong password is 401, with the right one the
/// session is signed in and the API answers; POST /signout ends it. A user made for the
/// test, and removed after it.
Method TestSignInPage()
{
    set user = "packlinetest", pw = "T"_$random(1E9)_"x!"
    new $namespace
    set $namespace = "%SYS"
    do ##class(Security.Users).Delete(user)
    do $$$AssertStatusOK(##class(Security.Users).Create(user, "%All", pw), "test user made")
    set $namespace = "SC"
    try {
        set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80)
        do http.Get("/packline/")
        do $$$AssertEquals(http.HttpResponse.StatusCode, 200, "the page itself needs no login")
        do http.Get("/packline/me")
        do $$$AssertEquals(http.HttpResponse.Data.Read(), "{""user"":""""}", "nor does /me, which says nobody is signed in")
        do http.Get("/packline/board")
        do $$$AssertEquals(http.HttpResponse.StatusCode, 401, "the API needs one")
        do $$$AssertEquals(http.HttpResponse.GetHeader("WWW-Authenticate"), "", "and asks the browser for nothing")
        for try = "wrong", pw {
            set http.ContentType = "application/json"
            do http.EntityBody.Clear(), http.EntityBody.Write({"user":(user), "password":(try)}.%ToJSON())
            do http.Post("/packline/signin")
            do $$$AssertEquals(http.HttpResponse.StatusCode, $select(try = pw: 200, 1: 401), "sign in with "_$select(try = pw: "the right", 1: "a wrong")_" password")
        }
        do http.Get("/packline/me")
        do $$$AssertTrue(http.HttpResponse.Data.Read() [ user, "the session is signed in")
        do http.Get("/packline/kpis")
        do $$$AssertEquals(http.HttpResponse.StatusCode, 200, "and the API answers without a password")
        do http.EntityBody.Clear()
        do http.Post("/packline/signout")
        do http.Get("/packline/me")
        do $$$AssertEquals(http.HttpResponse.Data.Read(), "{""user"":""""}", "signed out: /me says nobody (200, no 401)")
        do http.Get("/packline/kpis")
        do $$$AssertEquals(http.HttpResponse.StatusCode, 401, "and the API needs a sign-in again")
        do ..EndSession(http, "/packline/me")
    } catch ex {
        do $$$AssertTrue(0, ex.DisplayString())
    }
    set $namespace = "%SYS"
    do $$$AssertStatusOK(##class(Security.Users).Delete(user), "test user removed")
}

/// A page address typed in a browser, through the web gateway: /packline/suppliers and
/// /packline/lots/PART004 (and /packline/issues, also an API route) send the browser on to
/// the page's hash route, before any sign-in. The same paths from a script, and an API
/// route or an unknown path asked for as JSON, keep their JSON answers (404 for the unknown).
Method TestTypedPageAddress()
{
    for path = "/suppliers", "/lots/PART004", "/issues", "/weather/", "/nothere" {
        set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80)
        set http.FollowRedirect = 0
        do http.SetHeader("Accept", "text/html,application/xhtml+xml,*/*;q=0.8")
        do http.Get("/packline"_path)
        do $$$AssertEquals(http.HttpResponse.StatusCode, 302, "a browser opening /packline"_path_" is sent on")
        do $$$AssertEquals(http.HttpResponse.GetHeader("Location"), "/packline/#"_$zstrip(path, ">", "/"), "to the page's hash route")
        do ..EndSession(http, "/packline/me")
    }
    set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80)
    set http.FollowRedirect = 0
    do http.SetHeader("Accept", "text/html")
    do http.Get("/packline/info")
    do $$$AssertEquals(http.HttpResponse.StatusCode, 401, "an API route that is no page keeps its answer, even in a browser")
    do ..EndSession(http, "/packline/me")
    for path = "/suppliers", "/nothere" {
        set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80)
        set http.FollowRedirect = 0
        do http.Get("/packline"_path)
        do $$$AssertEquals(http.HttpResponse.StatusCode, 404, "from a script /packline"_path_" is still a JSON 404")
        do $$$AssertTrue(http.HttpResponse.ContentType [ "application/json", "in JSON")
        do ..EndSession(http, "/packline/me")
    }
}

/// Unknown ids are 404 with a message; known ones are 200.
Method TestUnknownIdsAre404()
{
    set out = ..Call("GET", "/suppliers/NOPE", "", .status)
    do $$$AssertEquals(status, 404, "unknown supplier")
    do $$$AssertTrue(out.error [ "NOPE", "the message names it")
    set out = ..Call("GET", "/suppliers/SUP-0001", "", .status)
    do $$$AssertEquals(status, 200, "known supplier")
    do $$$AssertEquals(out.name, "North Pole Confections")
    set out = ..Call("POST", "/suppliers/NOPE/call", "{""note"":""x""}", .status)
    do $$$AssertEquals(status, 404, "call to an unknown supplier")
    for uid = "NOPE", "DO-2026-12-11-nothing", "HUM-nothing" {
        set out = ..Call("POST", "/issues/"_uid_"/done", "{}", .status)
        do $$$AssertEquals(status, 404, "done on unknown issue "_uid)
        set out = ..Call("POST", "/issues/"_uid_"/undo", "", .status)
        do $$$AssertEquals(status, 404, "undo on unknown issue "_uid)
    }
    set out = ..Call("GET", "/lots/next?item=NOPE", "", .status)
    do $$$AssertEquals(status, 404, "unknown item")
    // A known item with no shippable lot is an answer, not an error: 200, lot null, the skips
    // and, always, why.
    set out = ..Call("GET", "/lots/next?item=PROD001", "", .status)
    do $$$AssertEquals(status, 200, "known item, no shippable lot: 200")
    do $$$AssertTrue($isobject(out) && (out.%GetTypeOf("lot") = "null") && (out.%GetTypeOf("skipped") = "array"), "lot null, with the skipped lots")
    do $$$AssertTrue($isobject(out) && (out.reason '= ""), "a null lot says why: "_$select($isobject(out): out.reason, 1: ""))
    // The item as typed in any case answers as the stored id does: same lot, same skips.
    set upper = ..Call("GET", "/lots/next?item=PART004", "", .status)
    set lower = ..Call("GET", "/lots/next?item=part004", "", .status2)
    do $$$AssertEquals(status2, 200, "part004: 200")
    do $$$AssertEquals(lower.item, "PART004", "part004 answers as PART004")
    do $$$AssertEquals(lower.lot.lotId, upper.lot.lotId, "part004: the same next lot")
    do $$$AssertEquals(lower.skipped.%Size(), upper.skipped.%Size(), "part004: the same skipped lots")
    set out = ..Call("GET", "/nothere", "", .status)
    do $$$AssertEquals(status, 404, "unknown route")
    do $$$AssertTrue($isobject(out) && (out.error [ "/info"), "unknown route points at /info")
}

/// The weather source down: POST /humidity/check is a 502 with a plain sentence in
/// {"error"}, not IRIS's error format, and the failed fetch is logged for the error stats.
Method TestWeatherDownIs502()
{
    // The pipeline's operation pointed at a server that does not answer, through the
    // production's settings, then put back as it was.
    // Changing a setting restarts the operation's job: at Community Edition's connection limit
    // no job can start, so the check is skipped then (Packline.Test.Case CanStartJob).
    if '..CanStartJob() {
        if ..AllConnectionsInUse() { do $$$AssertSkipped("all 8 connections Community Edition allows are in use, so the operation's job cannot restart") }
        else { do $$$AssertFailure("no background job could start, with connections free") }
        quit
    }
    set wasForecast = ##class(Packline.WeatherIntegration).Explicit("Forecast")
    set wasUrl = ##class(Packline.WeatherIntegration).Explicit("RecordedURL")
    // The failed fetch is logged in the production's event log (the Weather page's Hourly
    // checks); the rows this test adds come after lastId and are deleted by ID below.
    &sql(SELECT MAX(ID) INTO :lastId FROM Ens_Util.Log)
    &sql(SELECT COUNT(*) INTO :before FROM Ens_Util.Log WHERE Type = 2)
    set lastId = +$get(lastId), before = +$get(before)
    // The failed fetch also leaves failed messages in the production's message trace (For IT
    // counts them): the messages this test makes come after lastMsg and go below.
    &sql(SELECT MAX(ID) INTO :lastMsg FROM Ens.MessageHeader)
    set lastMsg = +$get(lastMsg)
    do $$$AssertStatusOK(##class(Packline.WeatherIntegration).SetSettings("Forecast", "Recorded", "RecordedURL", "http://127.0.0.1:1"))
    try {
        set out = ..Call("POST", "/humidity/check", "", .status)
    } catch ex {
        set out = "", status = 0
    }
    do $$$AssertStatusOK(##class(Packline.WeatherIntegration).SetSettings("Forecast", wasForecast, "RecordedURL", wasUrl))
    do $$$AssertEquals(##class(Packline.WeatherIntegration).Explicit("RecordedURL"), wasUrl, "the setting is back")
    do $$$AssertEquals(status, 502, "weather source down is 502")
    do $$$AssertTrue($isobject(out) && (out.error [ "weather source did not answer"), "with a plain sentence")
    do $$$AssertTrue($isobject(out) && (out.error '[ "<") && (out.error '[ "&lt;") && (out.%Get("errors") = ""), "no IRIS error text or format")
    &sql(SELECT COUNT(*) INTO :opErr FROM Ens_Util.Log WHERE ID > :lastId AND ConfigName = 'Packline.Integration.BO.WeatherOperation' AND Type = 2)
    do $$$AssertTrue(opErr >= 1, "the operation logged the failed fetch")
    &sql(DELETE FROM Ens_Util.Log WHERE ID > :lastId AND ConfigName IN ('Packline.HumidityService', 'Packline.Integration.BO.WeatherOperation', 'Packline.Integration.BS.WeatherService', 'Packline.Integration.BS.WeatherFileService'))
    &sql(SELECT COUNT(*) INTO :after FROM Ens_Util.Log WHERE Type = 2)
    do $$$AssertEquals(after, before, "the test leaves no error in the Hourly checks")
    do ..DeleteFailedWeatherSessions(lastMsg)
    &sql(SELECT COUNT(*) INTO :failed FROM Ens.MessageHeader WHERE ID > :lastMsg AND IsError = 1)
    do $$$AssertEquals(+$get(failed), 0, "the test leaves no failed message in the production")
}

/// Deletes the message sessions after lastMsg in which a message of Packline's weather
/// pipeline failed (the test's dead-address fetch): each header and its message body.
ClassMethod DeleteFailedWeatherSessions(lastMsg As %Integer)
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT SessionId FROM Ens.MessageHeader WHERE ID > ? AND IsError = 1 AND (SourceConfigName %STARTSWITH 'Packline.Integration.' OR TargetConfigName %STARTSWITH 'Packline.Integration.')", lastMsg)
    while rs.%Next() {
        set m = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, MessageBodyClassName AS cls, MessageBodyId AS body FROM Ens.MessageHeader WHERE ID > ? AND SessionId = ?", lastMsg, rs.SessionId)
        while m.%Next() {
            if (m.cls '= "") && (m.body '= "") && ##class(%Dictionary.CompiledClass).%ExistsId(m.cls) { do $classmethod(m.cls, "%DeleteId", m.body) }
            do ##class(Ens.MessageHeader).%DeleteId(m.ID)
        }
    }
}

/// GET /settings shows the damp-air settings; POST /settings changes them, and a bad value
/// is a 400 that changes nothing.
Method TestSettings()
{
    for g = "SetPointC", "HumidityThreshold", "OutdoorIssue" set was(g) = $get(^Packline(g), "<none>")
    &sql(SELECT MAX(ID) INTO :lastAnalysis FROM SC_Core_Data_Internal.IssueAnalysis)
    set lastAnalysis = +$get(lastAnalysis)
    try {
        set out = ..Call("GET", "/settings", "", .status)
        do $$$AssertEquals(status, 200, "GET /settings")
        do $$$AssertEquals(out.humidityThreshold, ##class(Packline.Humidity).Threshold())
        do $$$AssertEquals(out.setPointC, ##class(Packline.Humidity).InsideC(), "the chocolate room set point")
        do $$$AssertEquals(out.forecast, ##class(Packline.Humidity).Forecast(), "the forecast in use")
        // Choosing the forecast already in use changes nothing and fetches nothing.
        set before = ^Packline("WeatherFetched")
        set out = ..Call("POST", "/settings", "{""forecast"":"""_##class(Packline.Humidity).Forecast()_"""}", .status, , "application/json")
        do $$$AssertEquals(status, 200, "the same forecast again")
        do $$$AssertEquals(^Packline("WeatherFetched"), before, "no fetch for the same choice")
        for body = "{""humidityThreshold"":101}", "{""humidityThreshold"":55.5}", "{""humidityThreshold"":""60""}", "{""setPointC"":-3}", "{""outdoorIssue"":1}", "{""dehumidifier"":""yes""}", "{""forecast"":""cloudy""}", "{""forecast"":1}", "{""warehouseTempC"":12}", "{""colour"":""red""}", "{}", "[1]", "{not json" {
            set out = ..Call("POST", "/settings", body, .status, , "application/json")
            do $$$AssertEquals(status, 400, "settings "_body_" is 400")
            do $$$AssertTrue($isobject(out) && (out.error '= ""), "with an error message")
        }
        set out = ..Call("POST", "/settings", "{""humidityThreshold"":60}", .status, , "text/plain")
        do $$$AssertEquals(status, 400, "settings as text/plain is 400")
        // A bad value next to a good one: nothing is set.
        set before = $get(^Packline("HumidityThreshold"))
        do ..Call("POST", "/settings", "{""humidityThreshold"":58,""setPointC"":99}", .status, , "application/json")
        do $$$AssertEquals($get(^Packline("HumidityThreshold")), before, "nothing set when one value is bad")
        // New values are read as given (stored by SaveSettings as CheckSettings returns them);
        // 15.55 is kept as 15.6, as every page shows it.
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""humidityThreshold"":58,""setPointC"":12.5,""outdoorIssue"":false,""dehumidifier"":true}", "application/json", .v), "")
        do $$$AssertEquals(v("HumidityThreshold")_"/"_v("SetPointC")_"/"_v("OutdoorIssue")_"/"_v("Dehumidifier"), "58/12.5/0/1")
        do $$$AssertEquals(##class(Packline.API).CheckSettings("{""setPointC"":15.55}", "application/json", .v), "")
        do $$$AssertEquals(v("SetPointC"), 15.6)
        // Saving re-runs the damp-air check on the warehouse's issues at once. Saved here with
        // the values in use, so the reviewer's issues stay as they are: nothing changes in SCO.
        // (Packline.Test.Humidity checks a new set point reaches an issue's words, on a
        // location of its own.)
        set th = ##class(Packline.Humidity).Threshold(), sp = ##class(Packline.Humidity).InsideC(), oi = ##class(Packline.Humidity).OutdoorIssue()
        set body = {"humidityThreshold":(+th), "setPointC":(+sp)}
        do body.%Set("outdoorIssue", oi, "boolean")
        set out = ..Call("POST", "/settings", body.%ToJSON(), .status, , "application/json")
        do $$$AssertEquals(status, 200, "good settings")
        do $$$AssertEquals(out.setPointC_"/"_out.humidityThreshold, sp_"/"_th, "the answer shows them")
        do $$$AssertTrue($isobject(out.issues) && (out.issues.error = ""), "the check ran again on save")
        do $$$AssertEquals(out.issues.raised + out.issues.updated + out.issues.closed, 0, "same values: no issue changed")
    } catch ex {
        do $$$AssertTrue(0, "error: "_ex.DisplayString())
    }
    for g = "SetPointC", "HumidityThreshold", "OutdoorIssue" {
        if was(g) = "<none>" { kill ^Packline(g) } else { set ^Packline(g) = was(g) }
    }
    &sql(SELECT COUNT(*) INTO :runs FROM SC_Core_Data_Internal.IssueAnalysis WHERE ID > :lastAnalysis)
    do $$$AssertEquals(runs, 0, "no SOP run set off on the warehouse's issues")
}

/// Bad arguments are 400; a method the route does not take is 405 with an Allow header.
Method TestBadArgumentsAndMethods()
{
    for url = "/board?asof=yesterday", "/suppliers/SUP-0001?asof=2026-13-45", "/lots/next", "/lots/next?item=PART004&qty=abc", "/lots/next?item=PART004&minDays=-1" {
        set out = ..Call("GET", url, "", .status)
        do $$$AssertEquals(status, 400, url)
    }
    for pair = $lb("GET", "/humidity/check"), $lb("DELETE", "/issues"), $lb("PUT", "/kpis"), $lb("GET", "/suppliers/SUP-0001/call"), $lb("POST", "/board") {
        set out = ..Call($list(pair), $list(pair, 2), "", .status, .allow)
        do $$$AssertEquals(status, 405, $list(pair)_" "_$list(pair, 2))
        do $$$AssertTrue(allow '= "", "Allow: "_allow)
    }
}

/// How many calls to this supplier SCO holds (open line closed, or its own CALL- issue).
ClassMethod Calls(supplierId As %String) As %Integer
{
    set prefix = ##class(Packline.Actions).CallPrefix()
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE impactedObjectId = :supplierId AND (uid %STARTSWITH :prefix OR ((uid %STARTSWITH 'DO-' OR uid %STARTSWITH 'DOTEST-') AND status = 'closed')))
    quit +$get(n)
}

/// Sends one request through Packline.API's dispatcher, as the current user; returns the
/// JSON answer (or ""), the HTTP status code and the Allow header.
ClassMethod Call(method As %String, url As %String, body As %String, Output status As %Integer, Output allow As %String, type As %String = "") As %DynamicAbstractObject
{
    new %request, %response, %session
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set %request.Method = method
    set path = $piece(url, "?"), query = $piece(url, "?", 2)
    for i = 1:1:$length(query, "&") {
        set kv = $piece(query, "&", i)
        continue:kv=""
        set %request.Data($piece(kv, "="), 1) = $piece(kv, "=", 2, *)
    }
    if type = "application/x-www-form-urlencoded" {
        // As IRIS does with a form: the fields go into %request.Data, Content stays empty.
        for i = 1:1:$length(body, "&") {
            set kv = $piece(body, "&", i)
            set:kv'="" %request.Data($zconvert($piece(kv, "="), "I", "URL"), 1) = $zconvert($piece(kv, "=", 2, *), "I", "URL")
        }
    } elseif body '= "" {
        set %request.Content = ##class(%Stream.TmpCharacter).%New()
        do %request.Content.Write(body)
    }
    set:type'="" %request.CgiEnvs("CONTENT_TYPE") = type
    set:body'="" %request.CgiEnvs("CONTENT_LENGTH") = $length(body)
    set file = ##class(%File).TempFilename("json"), io = $io
    open file:"WNS":2
    use file
    try {
        do ##class(Packline.API).DispatchRequest(path, method)
    } catch ex {
        use io
        close file
        throw ex
    }
    use io
    close file
    set stream = ##class(%Stream.FileCharacter).%New()
    do stream.LinkToFile(file)
    set text = stream.Read(3000000)
    kill stream
    do ##class(%File).Delete(file)
    set status = +%response.Status, allow = %response.GetHeader("Allow")
    try {
        set out = ##class(%DynamicAbstractObject).%FromJSON(text)
    } catch {
        set out = ""
    }
    quit out
}

}

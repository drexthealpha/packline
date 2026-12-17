/// Packline's own sign-in user (packline.env, made by Packline.Setup.Users): it is not a
/// superuser, its role holds only what Packline needs, and through the web gateway it can
/// use Packline's pages and API and view the IRIS BI dashboard, but not the rest of IRIS.
/// The image's default admin password (SYS) no longer works.
/// Run with scripts/test-iris.sh.
Class Packline.Test.SignIn Extends Packline.Test.Case
{

/// The user and its role, as setup made them from packline.env.
Method TestUserHasOnlyPacklineRole()
{
    do ..Env(.user, .pw)
    new $namespace
    set $namespace = "%SYS"
    do $$$AssertTrue(##class(Security.Users).Exists(user), user_" exists")
    do ##class(Security.Users).Get(user, .u)
    do $$$AssertEquals(u("Roles"), "PacklineUser", "its one role")
    do ##class(Security.Roles).Get("PacklineUser", .r)
    for bad = "%All", "%Admin", "%Development", "%Ens_Portal", "%DB_IRISSYS", "SC_Data_API", "SC_BI_API", "SC_Data_Model_API" {
        do $$$AssertNotTrue((","_r("Resources")_",") [ (","_bad_":"), "PacklineUser has no "_bad)
    }
    do $$$AssertNotTrue(("," _ r("GrantedRoles") _ ",") [ ",%All,", "and is not granted %All")
    do ##class(Security.Applications).Get("/packline", .a)
    do $$$AssertEquals(a("MatchRoles"), ":PacklineSignIn,PacklineUser:PacklineApp", "the page grants the sign-in role, and Packline's SQL rights only to PacklineUser")
    // Outside Packline's web applications (an SQL client on port 1972) the user has no SQL rights on SCO's tables.
    set $namespace = "SC"
    for t = "SC_Data.PurchaseOrder", "SC_Data.Issue" {
        for act = "s", "u" {
            do $$$AssertEquals($SYSTEM.SQL.Security.CheckPrivilege(user, 1, t, act, "SC"), 0, user_" has no SQL "_act_" on "_t_" of its own")
        }
    }
}

/// Through the web gateway, as a browser or curl would: the user from packline.env gets
/// the plan and the KPIs; no sign-in gets 401; a wrong password 401; the code is closed to
/// it; the image's default admin password is refused.
Method TestUserThroughTheGateway()
{
    do ..Env(.user, .pw)
    do $$$AssertEquals(..Get("/packline/board", user, pw), 200, user_" gets the plan")
    do $$$AssertEquals(..Get("/packline/kpis", user, pw), 200, user_" gets the KPIs")
    do $$$AssertEquals(..Get("/packline/board"), 401, "no sign-in: 401")
    do $$$AssertEquals(..Get("/packline/board", user, pw_"x"), 401, "wrong password: 401")
    // Nothing else in IRIS: not the code (the development API superuser can open).
    do $$$AssertNotEquals(..Get("/api/atelier/v1/SC/docnames/CLS", user, pw), 200, "no access to the code for "_user)
    do $$$AssertEquals(..Get("/api/atelier/v1/SC/docnames/CLS", "superuser", "SYS"), 401, "the image's default admin password no longer works")
    // Nor SCO's own REST APIs: Packline calls SCO in-process for its user.
    do $$$AssertEquals(..Get("/api/SC/scdata/v1/products", user, pw), 403, "no SCO data API for "_user)
    do $$$AssertEquals(..Get("/api/SC/scbi/v1/kpi/definitions/StockExpiringRate", user, pw), 403, "no SCO KPI API for "_user)
    do $$$AssertEquals(..Get("/api/SC/scdata/v1/products", "superuser", "SYS"), 401, "nor for SCO's data API")
}

/// The same user opens the IRIS BI dashboard (its own web application, which asks for
/// %DeepSee_Portal:U), view only; SCO's Interoperability pages (/csp/sc) stay closed to it.
Method TestUserOpensTheBIDashboard()
{
    do ..Env(.user, .pw)
    set path = "/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard"
    set title = ..Page("/csp/packline-bi"_path, user, pw, .code)
    // A dashboard page is a web session of its own: at Community Edition's connection limit
    // IRIS answers 503, and the check is skipped (Packline.Test.Case AllConnectionsInUse).
    if (code = 503) && ..AllConnectionsInUse() {
        do $$$AssertSkipped("all 8 connections Community Edition allows are in use, so no dashboard session can open")
        quit
    }
    do $$$AssertEquals(title, "Dashboard Viewer", user_" opens the dashboard")
    do $$$AssertEquals(..Page("/csp/packline-bi"_path), "Login IRIS", "no sign-in: the login page")
    do $$$AssertEquals(..Page("/csp/sc"_path, user, pw), "Login IRIS", "SCO's own pages are not "_user_"'s")
    new $namespace
    set $namespace = "%SYS"
    do ##class(Security.Roles).Get("PacklineUser", .r)
    do $$$AssertTrue((","_r("Resources")_",") [ ",%DeepSee_Portal:U,", "PacklineUser views dashboards")
    do $$$AssertNotTrue((","_r("Resources")_",") [ ",%DeepSee_PortalEdit:", "and does not edit them")
}

/// One sign-in for both: in a browser session signed in on Packline's page, the IRIS BI
/// dashboard opens with no second login (the two web applications share a Group By ID);
/// after Packline's sign-out it asks again.
Method TestOneSignInOpensTheBIDashboard()
{
    do ..Env(.user, .pw)
    set timeout = ##class(Packline.Setup).#SESSIONTIMEOUT
    new $namespace
    set $namespace = "%SYS"
    do ##class(Security.Applications).Get("/packline", .a), ##class(Security.Applications).Get("/csp/packline-bi", .b)
    do $$$AssertTrue((a("GroupById") '= "") && (a("GroupById") = b("GroupById")), "the two web applications share a group")
    do $$$AssertEquals(a("CookiePath")_" "_b("CookiePath"), "/ /", "and one session cookie: a browser holds 1 web connection, not 2")
    do $$$AssertEquals(a("Timeout")_" "_b("Timeout"), timeout_" "_timeout, "and a closed browser lets its connection go within 3 minutes")
    set $namespace = "SC"
    set dash = "/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard"
    set http = ##class(%Net.HttpRequest).%New(), http.Server = $get(^Packline("SCOHost"), "webgateway"), http.Port = $get(^Packline("SCOPort"), 80), http.Timeout = 30
    do http.Get("/packline/")
    set http.ContentType = "application/json"
    do http.EntityBody.Write({"user":(user), "password":(pw)}.%ToJSON())
    do http.Post("/packline/signin")
    do $$$AssertEquals(http.HttpResponse.StatusCode, 200, user_" signs in on Packline's page")
    do http.EntityBody.Clear()
    set http.ContentType = ""
    // The page's next request, as the browser makes it after a sign-in: IRIS shares the
    // login with the group from the session's next request on.
    do http.Get("/packline/me")
    // As a browser: IRIS's viewer draws its chart frames only for one.
    set http.UserAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    set t0 = $zh do http.Get(dash) set took = $zh - t0
    if (http.HttpResponse.StatusCode = 503) && ..AllConnectionsInUse() {
        do http.Post("/packline/signout"), ..EndSession(http, "/packline/me")
        do $$$AssertSkipped("all 8 connections Community Edition allows are in use, so no dashboard session can open")
        quit
    }
    set title = ..Title(http)
    do $$$AssertEquals(title, "Dashboard Viewer", "the BI dashboard opens with no second sign-in (got """_title_""", HTTP "_http.HttpResponse.StatusCode_", "_$fnumber(took, "", 1)_" s)")
    // Its charts draw through Packline.BI.SVGPage: IRIS's chart page without the empty unload
    // handler Chrome refuses (one console error per chart before).
    set chart = $zconvert($piece($piece(..Body(http), "data=""Packline.BI.SVGPage.cls?", 2), """"), "I", "HTML")
    do $$$AssertTrue(chart '= "", "the dashboard's charts open Packline.BI.SVGPage")
    do http.Get("/csp/packline-bi/Packline.BI.SVGPage.cls?"_chart)
    set svg = ..Body(http)
    do $$$AssertTrue((svg [ "<svg") && (svg '[ "onunload="), "a chart page draws its svg with no unload handler (HTTP "_http.HttpResponse.StatusCode_")")
    do http.Post("/packline/signout")
    do http.Get(dash)
    do $$$AssertEquals(..Title(http), "Login IRIS", "after sign-out it asks again")
    // Nothing left open: the dashboard's session ends too (Packline.Test.Case EndSession).
    do ..EndSession(http, dash)
}

/// The title of the page a request just got.
/// The last answer's whole body.
ClassMethod Body(http As %Net.HttpRequest) As %String
{
    set text = "", d = http.HttpResponse.Data
    if $isobject(d) { do d.Rewind() while 'd.AtEnd { set text = text_d.Read(32000) } } else { set text = d }
    quit text
}

ClassMethod Title(http As %Net.HttpRequest) As %String
{
    set text = "", d = http.HttpResponse.Data
    if $isobject(d) { while 'd.AtEnd { set text = text_d.Read(32000) } } else { set text = d }
    quit $zstrip($piece($piece(text, "<title>", 2), "</title>"), "<>W")
}

/// The title of a page through the web gateway, with Basic auth when user is given; the
/// request's session ends after it (EndSession), as in Get and Post.
ClassMethod Page(path As %String, user As %String = "", pw As %String = "", Output code As %Integer) As %String
{
    set req = ##class(%Net.HttpRequest).%New(), code = 0
    set req.Server = $get(^Packline("SCOHost"), "webgateway"), req.Port = $get(^Packline("SCOPort"), 80), req.Timeout = 30
    if user '= "" set req.Username = user, req.Password = pw
    quit:$$$ISERR(req.Get(path)) ""
    set code = req.HttpResponse.StatusCode, title = ..Title(req)
    do ..EndSession(req, path)
    quit title
}

/// Both write actions over curl with Basic auth as the user from packline.env, as the
/// README shows them: the user has no SCO API rights, so Packline makes the call in-process
/// for it, and SCO keeps the result. Done closes an issue (SCO's closeissue); a call with a
/// new date writes the PO's committed date and is kept as a closed call issue. Each answer is
/// 200 and says what SCO now keeps. The requests go through the web gateway, outside the
/// test's sandbox, so the test acts only on records of its own: an issue it files for the
/// Done, and a supplier with no call line on the plan (Sweet Valley, SUP-0006) for the call;
/// it deletes the issues and the answer again, and the base class puts the PO's date back.
Method TestWritesWithBasicAuth()
{
    do ..Env(.user, .pw)
    set uid = "DOTEST-2026-12-11-pull-http-"_$job
    set data = {"owner":"Warehouse floor", "nextStep":"test", "raisedBy":"Packline"}
    set body = {"uid":(uid), "description":"Pull expired stock: unit test over HTTP", "severity":2,
        "impactedObjectType":"Location", "impactedObjectId":"LOC-WARE-001", "triggerType":"API", "triggerObjectId":"PacklineDoFirst",
        "issueData":(data.%ToJSON())}
    do $$$AssertStatusOK(##class(Packline.SCO).CreateIssue(body))
    kill ^Packline("SCOVia")
    set out = ..Post("/packline/issues/"_uid_"/done", {}, user, pw, .code)
    do $$$AssertEquals(code, 200, "Done as "_user_" with Basic auth: "_$select($isobject(out): out.%ToJSON(), 1: out))
    do $$$AssertEquals($extract($get(^Packline("SCOVia")), 1, 10), "in-process", "SCO's API refuses "_user_", so in-process")
    &sql(SELECT status, resolutionNote INTO :status, :note FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(status, "closed", "SCO closed "_uid)
    do $$$AssertEquals(note, "Done in Packline by "_user, "with the note")
    do $$$AssertEquals($select($isobject(out): out.status, 1: ""), "closed", "the answer says closed")
    do ##class(Packline.Test.Workflow).DeleteIssue(uid)
    // A call with a new date for one PO, as README step 4 does it: SCO keeps the date and
    // the call.
    set sup = "SUP-0006", today = ##class(Packline.Today).Date()
    &sql(SELECT MAX(ID) INTO :last FROM SC_Data.Issue)
    kill was merge was = ^Packline("Answers", today, sup)
    set out = ..Post("/packline/suppliers/"_sup_"/call", {"ref":"a36c54a0", "date":"2026-12-18", "note":"test"}, user, pw, .code)
    do $$$AssertEquals(code, 200, "call as "_user_" with Basic auth: "_$select($isobject(out): out.%ToJSON(), 1: out))
    &sql(SELECT TO_CHAR(committedDeliveryDate, 'YYYY-MM-DD') INTO :d FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH 'a36c54a0')
    do $$$AssertEquals(d, "2026-12-18", "SC_Data: the PO's new committed date")
    if $isobject(out) {
        do $$$AssertEquals(out.savedInSco.value, "2026-12-18", "the answer says what SCO kept")
        do $$$AssertEquals($extract(out.uid, 1, 5), "CALL-", "the call is its own issue (no call line for "_sup_")")
        &sql(SELECT status INTO :status FROM SC_Data.Issue WHERE uid = :out.uid)
        do $$$AssertEquals(status, "closed", "SCO keeps the call, closed")
    }
    // The test's call and its answer go again.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.Issue WHERE ID > ? AND uid %STARTSWITH 'CALL-' AND impactedObjectId = ?", +last, sup)
    while rs.%Next() { do ##class(Packline.Test.Workflow).DeleteIssue(rs.uid) }
    kill ^Packline("Answers", today, sup) merge ^Packline("Answers", today, sup) = was
}

/// A POST with a JSON body through the web gateway with Basic auth: the parsed answer (or its
/// text) and the HTTP status in code.
ClassMethod Post(path As %String, body As %DynamicObject, user As %String, pw As %String, Output code As %Integer)
{
    set req = ##class(%Net.HttpRequest).%New(), code = 0
    set req.Server = $get(^Packline("SCOHost"), "webgateway"), req.Port = $get(^Packline("SCOPort"), 80), req.Timeout = 60
    set req.Username = user, req.Password = pw, req.ContentType = "application/json"
    do req.EntityBody.Write(body.%ToJSON())
    quit:$$$ISERR(req.Post(path)) ""
    set code = req.HttpResponse.StatusCode, text = ""
    if $isobject(req.HttpResponse.Data) { while 'req.HttpResponse.Data.AtEnd { set text = text_req.HttpResponse.Data.Read(32000) } }
    else { set text = req.HttpResponse.Data }
    try { set out = ##class(%DynamicObject).%FromJSON(text) } catch { set out = text }
    do ..EndSession(req, path)
    quit out
}

/// PACKLINE_USER and PACKLINE_PASSWORD from packline.env (defaults sam, packline-demo).
ClassMethod Env(Output user As %String, Output pw As %String)
{
    set user = "sam", pw = "packline-demo", f = ##class(%Stream.FileCharacter).%New()
    quit:$$$ISERR(f.LinkToFile("/opt/packline/packline.env"))
    while 'f.AtEnd {
        set line = $zstrip(f.ReadLine(), "<>W")
        if $piece(line, "=") = "PACKLINE_USER" set user = $piece(line, "=", 2, *)
        if $piece(line, "=") = "PACKLINE_PASSWORD" set pw = $piece(line, "=", 2, *)
    }
}

/// HTTP status of a GET through the web gateway, with Basic auth when user is given.
ClassMethod Get(path As %String, user As %String = "", pw As %String = "") As %Integer
{
    set req = ##class(%Net.HttpRequest).%New()
    set req.Server = $get(^Packline("SCOHost"), "webgateway"), req.Port = $get(^Packline("SCOPort"), 80), req.Timeout = 30
    if user '= "" set req.Username = user, req.Password = pw
    quit:$$$ISERR(req.Get(path)) 0
    set code = req.HttpResponse.StatusCode
    do ..EndSession(req, path)
    quit code
}

}

/// Packline's own sign-in user (packline.env, made by Packline.Setup.Users): it is not a
/// superuser, its role holds only what Packline needs, and through the web gateway it can
/// use Packline's pages and API and view the IRIS BI dashboard, but not the rest of IRIS.
/// superuser still works.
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
    do $$$AssertEquals(a("MatchRoles"), ":PacklineSignIn", "the page grants only the sign-in role")
}

/// Through the web gateway, as a browser or curl would: the user from packline.env gets
/// the plan and the KPIs; no sign-in gets 401; a wrong password 401; the code is closed to
/// it; superuser still gets the plan.
Method TestUserThroughTheGateway()
{
    do ..Env(.user, .pw)
    do $$$AssertEquals(..Get("/packline/board", user, pw), 200, user_" gets the plan")
    do $$$AssertEquals(..Get("/packline/kpis", user, pw), 200, user_" gets the KPIs")
    do $$$AssertEquals(..Get("/packline/board"), 401, "no sign-in: 401")
    do $$$AssertEquals(..Get("/packline/board", user, pw_"x"), 401, "wrong password: 401")
    // Nothing else in IRIS: not the code (the development API superuser can open).
    do $$$AssertNotEquals(..Get("/api/atelier/v1/SC/docnames/CLS", user, pw), 200, "no access to the code for "_user)
    do $$$AssertEquals(..Get("/api/atelier/v1/SC/docnames/CLS", "superuser", "SYS"), 200, "which superuser has")
    // Nor SCO's own REST APIs: Packline calls SCO in-process for its user.
    do $$$AssertEquals(..Get("/api/SC/scdata/v1/products", user, pw), 403, "no SCO data API for "_user)
    do $$$AssertEquals(..Get("/api/SC/scbi/v1/kpi/definitions/StockExpiringRate", user, pw), 403, "no SCO KPI API for "_user)
    do $$$AssertEquals(..Get("/api/SC/scdata/v1/products", "superuser", "SYS"), 200, "which superuser has")
    do $$$AssertEquals(..Get("/packline/board", "superuser", "SYS"), 200, "superuser still works")
}

/// The same user opens the IRIS BI dashboard (its own web application, which asks for
/// %DeepSee_Portal:U), view only; SCO's Interoperability pages (/csp/sc) stay closed to it.
Method TestUserOpensTheBIDashboard()
{
    do ..Env(.user, .pw)
    set path = "/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard"
    do $$$AssertEquals(..Page("/csp/packline-bi"_path, user, pw), "Dashboard Viewer", user_" opens the dashboard")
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
    new $namespace
    set $namespace = "%SYS"
    do ##class(Security.Applications).Get("/packline", .a), ##class(Security.Applications).Get("/csp/packline-bi", .b)
    do $$$AssertTrue((a("GroupById") '= "") && (a("GroupById") = b("GroupById")), "the two web applications share a group")
    set $namespace = "SC"
    set dash = "/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard"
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
    set t0 = $zh do http.Get(dash) set took = $zh - t0
    set title = ..Title(http)
    do $$$AssertEquals(title, "Dashboard Viewer", "the BI dashboard opens with no second sign-in (got """_title_""", HTTP "_http.HttpResponse.StatusCode_", "_$fnumber(took, "", 1)_" s)")
    do http.Post("/packline/signout")
    do http.Get(dash)
    do $$$AssertEquals(..Title(http), "Login IRIS", "after sign-out it asks again")
}

/// The title of the page a request just got.
ClassMethod Title(http As %Net.HttpRequest) As %String
{
    set text = "", d = http.HttpResponse.Data
    if $isobject(d) { while 'd.AtEnd { set text = text_d.Read(32000) } } else { set text = d }
    quit $zstrip($piece($piece(text, "<title>", 2), "</title>"), "<>W")
}

/// The title of a page through the web gateway, with Basic auth when user is given.
ClassMethod Page(path As %String, user As %String = "", pw As %String = "") As %String
{
    set req = ##class(%Net.HttpRequest).%New()
    set req.Server = $get(^Packline("SCOHost"), "webgateway"), req.Port = $get(^Packline("SCOPort"), 80), req.Timeout = 30
    if user '= "" set req.Username = user, req.Password = pw
    quit:$$$ISERR(req.Get(path)) ""
    set text = ""
    if $isobject(req.HttpResponse.Data) { while 'req.HttpResponse.Data.AtEnd { set text = text_req.HttpResponse.Data.Read(32000) } }
    else { set text = req.HttpResponse.Data }
    quit $zstrip($piece($piece(text, "<title>", 2), "</title>"), "<>W")
}

/// Both write actions over curl with Basic auth as the user from packline.env, as the
/// README shows them: the user has no SCO API rights, so Packline makes the call in-process
/// for it, and SCO keeps the result. Done closes the line's issue (SCO's closeissue); a call with a new date and the rest
/// on time writes the PO's committed date and closes the supplier's call line. Each answer is 200 and says what
/// SCO now keeps. (The base class puts the issues and the date back.)
Method TestWritesWithBasicAuth()
{
    do ..Env(.user, .pw)
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set uid = ""
    for i = 0:1:b.actionItems.%Size() - 1 { set a = b.actionItems.%Get(i) if a.kind = "pull" set uid = a.uid }
    do $$$AssertTrue(uid '= "", "the plan has the pull card")
    quit:uid=""
    do ##class(Packline.Actions).Undo(uid)
    kill ^Packline("SCOVia")
    set out = ..Post("/packline/issues/"_uid_"/done", {}, user, pw, .code)
    do $$$AssertEquals(code, 200, "Done as "_user_" with Basic auth: "_$select($isobject(out): out.%ToJSON(), 1: out))
    do $$$AssertEquals($extract($get(^Packline("SCOVia")), 1, 10), "in-process", "SCO's API refuses "_user_", so in-process")
    &sql(SELECT status, resolutionNote INTO :status, :note FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals(status, "closed", "SCO closed "_uid)
    do $$$AssertEquals(note, "Done in Packline by "_user, "with the note")
    do $$$AssertEquals($select($isobject(out): out.status, 1: ""), "closed", "the answer says closed")
    // A call with a new date for PO 9c2e279b (Prairie Crunch, SUP-0005) and the rest on time
    // as planned, as README step 4: every order the call asks about answered, so it closes.
    do ##class(Packline.Actions).Undo("DO-2026-12-11-call-SUP-0005")
    kill ^Packline("Answers", "2026-12-11", "SUP-0005")    // put back by Packline.Test.Case
    set out = ..Post("/packline/suppliers/SUP-0005/call", {"ref":"9c2e279b", "date":"2026-12-18", "note":"test", "rest":"onTime"}, user, pw, .code)
    do $$$AssertEquals(code, 200, "call as "_user_" with Basic auth: "_$select($isobject(out): out.%ToJSON(), 1: out))
    &sql(SELECT TO_CHAR(committedDeliveryDate, 'YYYY-MM-DD') INTO :d FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH '9c2e279b')
    do $$$AssertEquals(d, "2026-12-18", "SC_Data: the PO's new committed date")
    &sql(SELECT status INTO :status FROM SC_Data.Issue WHERE uid = 'DO-2026-12-11-call-SUP-0005')
    do $$$AssertEquals(status, "closed", "SCO closed the call line")
    if $isobject(out) {
        do $$$AssertEquals(out.status, "closed", "the answer says the call is logged")
        do $$$AssertEquals(out.savedInSco.value, "2026-12-18", "and what SCO kept")
    }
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
    quit req.HttpResponse.StatusCode
}

}

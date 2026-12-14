/// Packline's own sign-in user (packline.env, made by Packline.Setup.Users): it is not a
/// superuser, its role holds only what Packline needs, and through the web gateway it can
/// use Packline's pages and API but not the rest of IRIS. superuser still works.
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
    for bad = "%All", "%Admin", "%Development", "%Ens_Portal", "%DB_IRISSYS" {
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
    do $$$AssertEquals(..Get("/packline/board", "superuser", "SYS"), 200, "superuser still works")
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

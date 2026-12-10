/// Packline REST API, web application /packline (namespace SC).
///   GET  /                                   the Monday screen (src/web/board.html)
///   GET  /info                               routes and snapshot date
///   GET  /lots/next?item=PART004[&asof=2026-12-11][&minDays=21][&qty=150]   task 2
///   GET  /board[?asof=2026-12-11]            everything on the screen, as JSON
///   GET  /humidity                           readings, current alert state, damp spells (task 3)
///   POST /humidity/check                     fetch the forecast now and raise issues
Class Packline.API Extends %CSP.REST
{

Parameter CHARSET = "utf-8";

Parameter CONTENTTYPE = "application/json";

Parameter HandleCorsRequest = 1;

Parameter SNAPSHOT = "2026-12-11";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
<Route Url="/" Method="GET" Call="Screen"/>
<Route Url="/info" Method="GET" Call="Info"/>
<Route Url="/lots/next" Method="GET" Call="NextLot"/>
<Route Url="/board" Method="GET" Call="Board"/>
<Route Url="/humidity" Method="GET" Call="Humidity"/>
<Route Url="/humidity/check" Method="POST" Call="HumidityCheck"/>
</Routes>
}

/// The web application accepts a password or no login at all, so that a browser gets
/// here; an anonymous request is then answered with a Basic challenge, which makes the
/// browser ask for the user and password. (IRIS's own 401 has no such header, and the
/// browser would just show an empty page.) Nothing is served without a login.
ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
    if $username = "UnknownUser" {
        set %response.Status = ..#HTTP401UNAUTHORIZED
        do %response.SetHeader("WWW-Authenticate", "Basic realm=""Packline""")
        set pContinue = 0
    }
    quit $$$OK
}

/// Not called Page: that name is the REST base class entry point for every request.
ClassMethod Screen() As %Status
{
    set %response.ContentType = "text/html"
    set file = ##class(%Stream.FileCharacter).%New()
    set file.TranslateTable = "UTF8"
    $$$QuitOnError(file.LinkToFile($get(^Packline("WebDir"))_"board.html"))
    quit file.OutputToDevice()
}

ClassMethod Info() As %Status
{
    write {"app":"packline","snapshot":(..#SNAPSHOT),
           "routes":["/lots/next?item=PART004","/lots/next?item=PART004&qty=150","/board","/humidity","POST /humidity/check"]}.%ToJSON()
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
    set asof = $get(%request.Data("asof", 1), ..#SNAPSHOT)
    if '$zdateh(asof, 3, , , , , , , "") {
        set %response.Status = ..#HTTP400BADREQUEST
        write {"error":"asof must be a date like 2026-12-11"}.%ToJSON()
        quit $$$OK
    }
    set res = ##class(Packline.Lots).Next(item, asof, +$get(%request.Data("minDays", 1), 21),
                                         +$get(%request.Data("qty", 1), 0))
    if res.lot = "" set %response.Status = ..#HTTP404NOTFOUND
    write res.%ToJSON()
    quit $$$OK
}

ClassMethod Board() As %Status
{
    write ##class(Packline.Board).Json($get(%request.Data("asof", 1), ..#SNAPSHOT))
    quit $$$OK
}

ClassMethod Humidity() As %Status
{
    write ##class(Packline.Humidity).Json()
    quit $$$OK
}

ClassMethod HumidityCheck() As %Status
{
    set sc = ##class(Packline.Humidity).Check(.raised)
    if $$$ISERR(sc) quit sc
    write {"issuesRaised":(+$get(raised))}.%ToJSON()
    quit $$$OK
}

}

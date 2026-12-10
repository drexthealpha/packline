/// Packline REST API, web application /packline (namespace SC).
///   GET  /                                   the screens (src/web/index.html, built from src/ui)
///   GET  /assets/<file>                      their script and style files (src/web/assets)
///   GET  /info                               routes and snapshot date
///   GET  /lots/next?item=PART004[&asof=2026-12-11][&minDays=21][&qty=150]   task 2
///   GET  /board[?asof=2026-12-11]            everything on the screen, as JSON
///   GET  /humidity                           readings, current alert state, damp spells (task 3)
///   POST /humidity/check                     fetch the forecast now and raise issues
///   GET  /suppliers/SUP-0005[?asof=...]      one supplier: late deliveries, open POs
///   GET  /issues                             the SCO issues Packline raised (damp spells, pack first)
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
<Route Url="/assets/:file" Method="GET" Call="Asset"/>
<Route Url="/info" Method="GET" Call="Info"/>
<Route Url="/lots/next" Method="GET" Call="NextLot"/>
<Route Url="/board" Method="GET" Call="Board"/>
<Route Url="/humidity" Method="GET" Call="Humidity"/>
<Route Url="/humidity/check" Method="POST" Call="HumidityCheck"/>
<Route Url="/suppliers/:id" Method="GET" Call="Supplier"/>
<Route Url="/issues" Method="GET" Call="Issues"/>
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
/// The screens are one page with hash routes (#/suppliers, #/lots/PART004, ...), so this
/// one file and its assets are all IRIS serves: no rewrite rules.
ClassMethod Screen() As %Status
{
    do %response.SetHeader("Cache-Control", "no-cache")
    quit ..SendFile("index.html", "text/html")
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
    write {"app":"packline","snapshot":(..#SNAPSHOT),
           "routes":["/lots/next?item=PART004","/lots/next?item=PART004&qty=150","/board","/humidity","POST /humidity/check",
                     "/suppliers/SUP-0005","/issues"]}.%ToJSON()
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

ClassMethod Supplier(id As %String) As %Status
{
    write ##class(Packline.Board).SupplierJson(id, $get(%request.Data("asof", 1), ..#SNAPSHOT))
    quit $$$OK
}

/// The issues Packline raised in SCO: HUM-... one per damp spell, EXP-... one per lot to
/// pack first. Newest first.
ClassMethod Issues() As %Status
{
    set out = []
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT uid, description, severity, impactedObjectType, impactedObjectId, triggerObjectId"
        _" FROM SC_Data.Issue WHERE uid %STARTSWITH 'HUM-' OR uid %STARTSWITH 'EXP-' ORDER BY ID DESC")
    if rs.%SQLCODE < 0 quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    while rs.%Next() {
        do out.%Push({"uid":(rs.uid), "kind":($select($extract(rs.uid, 1, 4) = "HUM-": "damp", 1: "packFirst")),
                      "description":(rs.description), "severity":(+rs.severity),
                      "objectType":(rs.impactedObjectType), "objectId":(rs.impactedObjectId),
                      "trigger":(rs.triggerObjectId)})
    }
    write {"count":(out.%Size()), "issues":(out)}.%ToJSON()
    quit $$$OK
}

}

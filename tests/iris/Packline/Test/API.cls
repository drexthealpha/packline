/// The REST API's answers to bad requests, through the real dispatcher (Packline.API's
/// UrlMap) with a request built in the process: 400 for a bad body or argument, and then
/// nothing is changed in SCO; 404 for an unknown supplier, issue, item or route; 405 for a
/// method the route does not take. Run with scripts/test-iris.sh.
Class Packline.Test.API Extends %UnitTest.TestCase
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
    set out = ..Call("GET", "/nothere", "", .status)
    do $$$AssertEquals(status, 404, "unknown route")
    do $$$AssertTrue($isobject(out) && (out.error [ "/info"), "unknown route points at /info")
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
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE impactedObjectId = :supplierId AND (uid %STARTSWITH 'CALL-' OR (uid %STARTSWITH 'DO-' AND status = 'closed')))
    quit +$get(n)
}

/// Sends one request through Packline.API's dispatcher, as the current user; returns the
/// JSON answer (or ""), the HTTP status code and the Allow header.
ClassMethod Call(method As %String, url As %String, body As %String, Output status As %Integer, Output allow As %String) As %DynamicAbstractObject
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
    if body '= "" {
        set %request.Content = ##class(%Stream.TmpCharacter).%New()
        do %request.Content.Write(body)
    }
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

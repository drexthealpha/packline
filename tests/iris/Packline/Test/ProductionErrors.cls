/// The production's error stats (Packline.ProductionErrors, InterSystems Ideas DPI-I-772),
/// through the REST API. Run with scripts/test-iris.sh.
Class Packline.Test.ProductionErrors Extends Packline.Test.Case
{

/// A failed forecast fetch from the button is logged under the hourly service and counted
/// by kind; days is checked.
Method TestProductionErrors()
{
    set before = ##class(Packline.Test.API).Call("GET", "/production/errors?days=1", "", .status)
    do $$$AssertEquals(status, 200)
    do ##class(Packline.ProductionErrors).LogFetchError("unit test: weather source http://nowhere:1 refused")
    do ##class(Packline.ProductionErrors).LogFetchError("unit test: weather source http://elsewhere:2 refused")
    set out = ##class(Packline.Test.API).Call("GET", "/production/errors?days=1", "", .status)
    do $$$AssertEquals(out.errors, before.errors + 2, "both counted")
    set found = 0, it = out.groups.%GetIterator()
    while it.%GetNext(, .g) {
        if g.kind = "unit test: weather source <url> refused" set found = g
    }
    do $$$AssertTrue($isobject(found), "one kind for the two texts")
    if $isobject(found) {
        do $$$AssertEquals(found.count, 2)
        do $$$AssertEquals(found.component, "Packline.HumidityService")
    }
    // Two fetches failed since the last forecast came in: Sam's line says the warning is not current.
    do $$$AssertEquals(out.weatherCheck.state, "failing", "the warning rests on an older forecast")
    do $$$AssertTrue(out.weatherCheck.text [ "tell IT", out.weatherCheck.text)
    &sql(DELETE FROM Ens_Util.Log WHERE Text %STARTSWITH 'unit test: weather source')
    set after = ##class(Packline.Test.API).Call("GET", "/production/errors?days=1", "", .status)
    do $$$AssertTrue(after.weatherCheck.state '= "", "Sam's line is there")
    for q = "days=0", "days=91", "days=x" {
        do ##class(Packline.Test.API).Call("GET", "/production/errors?"_q, "", .status)
        do $$$AssertEquals(status, 400, q_" is a 400")
    }
}

}

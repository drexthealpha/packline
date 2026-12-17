/// Data Integration: polls the weather source every hour (CallInterval) and raises humidity
/// issues; once a day it also raises one issue per "Do first" line. Every hour it closes the
/// "Do first" issues whose problem has cleared (Packline.Actions.Reconcile), and words any
/// lot issue SCO's KPI task raised since (Packline.LotIssues).
/// Setup adds it to the namespace's running production instead of starting a second
/// production, which would stop SCO's own hosts.
Class Packline.HumidityService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    set sc = ##class(Packline.Humidity).Check(.raised, .changes, .stage)
    // Only a forecast that could not be fetched is a failed weather check (an error, counted on
    // Weather and For IT); a fault after it, in SCO's issues, is a warning that names it.
    if $$$ISERR(sc) && (stage '= "fetch") {
        $$$LOGWARNING("The forecast is in, but "_$select(stage = "cube": "the humidity cube", 1: "SCO's damp-air issues")_" could not be updated: "_$system.Status.GetErrorText(sc))
        set sc = $$$OK
    }
    if $$$ISOK(sc), raised + changes.updated + changes.closed $$$LOGINFO("damp-spell issues raised: "_raised_", updated: "_changes.updated_", closed: "_changes.closed)
    if $$$ISOK(sc), $isobject(changes.outdoor), changes.outdoor.raised + changes.outdoor.updated + changes.outdoor.closed $$$LOGINFO("outdoor-humidity watch issues raised: "_changes.outdoor.raised_", updated: "_changes.outdoor.updated_", closed: "_changes.outdoor.closed)
    // A new day (--today): the stock, order and supplier cubes count for it, before SCO's KPIs
    // and issues are read again below.
    set scC = ##class(Packline.LotIssues).RefreshCubes(.rebuilt)
    if $$$ISERR(scC) $$$LOGWARNING("Cubes for the new day: "_$system.Status.GetErrorText(scC))
    if $get(rebuilt) $$$LOGINFO("Cubes counted again for "_##class(Packline.Today).Date())
    set sc4 = ##class(Packline.Actions).Reconcile(, .cleared)
    if $$$ISERR(sc4) $$$LOGWARNING("Do-first re-check: "_$system.Status.GetErrorText(sc4))
    if +$get(cleared) $$$LOGINFO("Do-first issues closed, problem cleared: "_cleared)
    set sc2 = ##class(Packline.LotIssues).Describe(, .worded)
    if $$$ISERR(sc2) $$$LOGWARNING("Lot issue words: "_$system.Status.GetErrorText(sc2))
    if +$get(worded) $$$LOGINFO("Lot issues SCO's KPIs raised, given their words: "_worded)
    if $get(^Packline("LotsCheckedOn")) '= +$horolog {
        set sc3 = ##class(Packline.Actions).Raise(, .lines)
        if $$$ISOK(sc3) set ^Packline("LotsCheckedOn") = +$horolog
        if $$$ISOK(sc3), lines $$$LOGINFO("Do-first issues raised: "_lines)
    }
    quit sc
}

}

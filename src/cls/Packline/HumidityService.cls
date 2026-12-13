/// Data Integration: polls the weather source every hour (CallInterval) and raises humidity
/// issues; once a day it also raises "pack first" issues for lots reaching their alert date
/// and one issue per "Do first" line.
/// Setup adds it to the namespace's running production instead of starting a second
/// production, which would stop SCO's own hosts.
Class Packline.HumidityService Extends Ens.BusinessService
{

Parameter ADAPTER = "Ens.InboundAdapter";

Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    set sc = ##class(Packline.Humidity).Check(.raised, .changes)
    if $$$ISOK(sc), raised + changes.updated + changes.closed $$$LOGINFO("damp-spell issues raised: "_raised_", updated: "_changes.updated_", closed: "_changes.closed)
    if $$$ISOK(sc), $isobject(changes.outdoor), changes.outdoor.raised + changes.outdoor.updated + changes.outdoor.closed $$$LOGINFO("outdoor-humidity watch issues raised: "_changes.outdoor.raised_", updated: "_changes.outdoor.updated_", closed: "_changes.outdoor.closed)
    if $get(^Packline("LotsCheckedOn")) '= +$horolog {
        set sc2 = ##class(Packline.Lots).RaiseAlertIssues(, .lots)
        if $$$ISOK(sc2) set ^Packline("LotsCheckedOn") = +$horolog
        if lots $$$LOGINFO("pack-first issues raised: "_lots)
        set sc3 = ##class(Packline.Actions).Raise(, .lines)
        if $$$ISOK(sc3), lines $$$LOGINFO("Do-first issues raised: "_lines)
    }
    quit sc
}

}

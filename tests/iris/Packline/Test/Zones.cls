/// Packline's own dataset in SCO's data model (Packline.Zones, docs/DATASET.md), through
/// the REST API. Run with scripts/test-iris.sh.
Class Packline.Test.Zones Extends Packline.Test.Case
{

/// Setup defined the custom object and loaded the 672 readings; a second load adds none.
Method TestReadingsLoaded()
{
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.ZoneReading"), "ZoneReading is in SCO's data model")
    do $$$AssertEquals(##class(Packline.Loader).Count("ZoneReading"), 672, "4 zones x 168 hours")
    do $$$AssertStatusOK(##class(Packline.Zones).Load($system.Util.ManagerDirectory()_"packline-test-zones"))
    do $$$AssertEquals(##class(Packline.Loader).Count("ZoneReading"), 672, "loading again adds nothing")
}

/// The candy aisle's damp spell is one "Do first" line on the board, and Raise files it as
/// one SCO issue through SCO's issue API (Packline.SCO), as it does the other lines.
Method TestZoneLineRaisesIssue()
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json("2026-12-11", 0))
    set line = "", it = b.actionItems.%GetIterator()
    while it.%GetNext(, .a) { if a.kind = "zone" set line = a }
    do $$$AssertTrue($isobject(line), "a zone line on the board")
    quit:'$isobject(line)
    do $$$AssertEquals(line.uid, "DO-2026-12-11-zone-CANDY")
    do $$$AssertStatusOK(##class(Packline.Actions).Raise("2026-12-11"))
    do $$$AssertTrue(##class(Packline.Humidity).IssueExists(line.uid), "its SCO issue")
}

/// GET /zones: the candy aisle's damp spell on Wed 9 Dec, the dock's receiving hours.
Method TestZonesRoute()
{
    set out = ##class(Packline.Test.API).Call("GET", "/zones", "", .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertEquals(out.zones.%Size(), 4)
    do $$$AssertEquals(out.zones.%Get(1).zoneId, "CANDY")
    do $$$AssertEquals(out.zones.%Get(1).spells.%Size(), 1, "one damp spell in the candy aisle")
    do $$$AssertEquals(out.zones.%Get(1).spells.%Get(0).start, "2026-12-09T10:00")
    do $$$AssertEquals(out.zones.%Get(0).spells.%Size(), 5, "the dock: five weekdays of receiving")
}

}

/// Packline's own dataset in SCO's data model (Packline.Zones, docs/DATASET.md), through
/// the REST API. Run with scripts/test-iris.sh.
Class Packline.Test.Zones Extends %UnitTest.TestCase
{

/// Setup defined the custom object and loaded the 672 readings; a second load adds none.
Method TestReadingsLoaded()
{
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.ZoneReading"), "ZoneReading is in SCO's data model")
    do $$$AssertEquals(##class(Packline.Loader).Count("ZoneReading"), 672, "4 zones x 168 hours")
    do $$$AssertStatusOK(##class(Packline.Zones).Load($system.Util.ManagerDirectory()_"packline-test-zones"))
    do $$$AssertEquals(##class(Packline.Loader).Count("ZoneReading"), 672, "loading again adds nothing")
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

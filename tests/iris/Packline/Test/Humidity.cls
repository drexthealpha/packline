/// One damp spell is one open SCO issue, also when the forecast moves by an hour between two
/// checks (Packline.Humidity.RaiseIssues, the rule in packline.weather.plan_issues). Runs on a
/// location of its own, so the warehouse's readings and issues are not touched.
/// Run with scripts/test-iris.sh.
Class Packline.Test.Humidity Extends Packline.Test.Case
{

Parameter LOC = "LOC-TEST-HUM";

/// Eight hourly readings from start ("2030-01-07 10:00:00"): dry, then four damp hours
/// (dew point 12 C: about 82% inside at 15 C), then dry again.
Method Forecast(start As %String)
{
    set loc = ..#LOC
    &sql(DELETE FROM Packline.HumidityReading WHERE locationId = :loc)
    for i = 0:1:7 {
        set dew = $select((i >= 2) && (i <= 5): 12, 1: -5)
        set t = $system.SQL.Functions.DATEADD("hh", i, start)
        &sql(INSERT INTO Packline.HumidityReading (locationId, readingTime, rh, dewC, inRH, tempC, rainPct, source)
             VALUES (:loc, :t, 95, :dew, 0, 13, 50, 'test'))
        do $$$AssertEquals(SQLCODE, 0, "reading "_t)
    }
}

Method OpenIssues() As %Integer
{
    set like = "HUM-"_..#LOC_"-"
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid %STARTSWITH :like AND status <> 'closed')
    quit +$get(n)
}

Method TestForecastAnHourLaterKeepsOneIssue()
{
    do ..Forecast("2030-01-07 10:00:00")
    set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T06:00"))
    do $$$AssertEquals(r.raised, 1, "first check: one spell, one issue")
    do $$$AssertEquals(..OpenIssues(), 1)

    // An hour later the same front comes an hour later.
    do ..Forecast("2030-01-07 11:00:00")
    set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T07:00"))
    do $$$AssertEquals(r.raised, 0, "an hour later: no second issue")
    do $$$AssertEquals(r.updated, 1, "the spell's issue is updated to the new hours")
    do $$$AssertEquals(..OpenIssues(), 1, "one open issue for the one spell")
    set uid = "HUM-"_..#LOC_"-2030-01-07T1200"
    &sql(SELECT issueData INTO :data FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertEquals({}.%FromJSON(data).start, "2030-01-07T13:00", "window moved with the forecast")

    // Pressed again in the same hour: nothing changes.
    set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T07:00"))
    do $$$AssertEquals(r.raised + r.updated + r.closed, 0, "same forecast again: no change")

    // The front leaves the forecast: its issue is closed with a note.
    set loc = ..#LOC
    &sql(UPDATE Packline.HumidityReading SET dewC = -5 WHERE locationId = :loc)
    set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T08:00"))
    do $$$AssertEquals(r.closed, 1, "spell gone: issue closed")
    do $$$AssertEquals(..OpenIssues(), 0)
    &sql(SELECT resolutionNote INTO :note FROM SC_Data.Issue WHERE uid = :uid)
    do $$$AssertTrue(note [ "no longer in the forecast", note)
}

/// Outdoor humidity at 85% or more (all eight test hours are at 95%). By default it raises no
/// issue: cold air that damp outdoors is dry once inside, and Sam cannot act on it. The real
/// alert, damp air inside, is raised all the same. With the setting on: one low-severity watch
/// issue per spell, kept one per spell as the forecast moves, closed when the setting is off.
Method TestOutdoorWatchIssuePerSpell()
{
    set loc = ..#LOC, like = "HUMO-"_loc_"-", likeh = "HUM-"_loc_"-"
    &sql(DELETE FROM SC_Data.Issue WHERE uid %STARTSWITH :like OR uid %STARTSWITH :likeh)
    try {
        kill ^Packline("OutdoorIssue")      // the default: off
        do $$$AssertNotTrue(##class(Packline.Humidity).OutdoorIssue(), "watch issues are off by default")
        do ..Forecast("2030-01-07 10:00:00")
        set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T06:00"))
        do $$$AssertEquals(r.outdoor.raised, 0, "default: no watch issue for outdoor humidity")
        do $$$AssertEquals(r.raised, 1, "default: the damp-air issue is still raised")
        &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE uid %STARTSWITH :like)
        do $$$AssertEquals(n, 0, "no HUMO- issue in SCO")

        set ^Packline("OutdoorIssue") = 1
        set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T06:00"))
        do $$$AssertEquals(r.outdoor.raised, 1, "setting on: one outdoor spell, one watch issue")
        set uid = like_"2030-01-07T1000"
        &sql(SELECT severity, triggerObjectId INTO :sev, :kpi FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(sev, 3, "low severity")
        do $$$AssertEquals(kpi, "OutdoorHumidityHigh", "under the outdoor KPI")

        do ..Forecast("2030-01-07 11:00:00")
        set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T07:00"))
        do $$$AssertEquals(r.outdoor.raised, 0, "an hour later: no second watch issue")
        do $$$AssertEquals(r.outdoor.updated, 1, "the watch issue moves with its spell")

        set ^Packline("OutdoorIssue") = 0
        set r = {}.%FromJSON(##class(Packline.Humidity).RaiseIssues(..#LOC, "2030-01-07T07:00"))
        do $$$AssertEquals(r.outdoor.closed, 1, "setting off: the watch issue is closed")
        &sql(SELECT status, resolutionNote INTO :st, :note FROM SC_Data.Issue WHERE uid = :uid)
        do $$$AssertEquals(st, "closed")
        do $$$AssertTrue(note [ "switched off", note)
        do $$$AssertEquals(..OpenIssues(), 1, "the damp-air issue stays open")
    } catch ex {
        do $$$AssertStatusOK(ex.AsStatus(), "outdoor watch issue")
    }
    &sql(DELETE FROM SC_Data.Issue WHERE uid %STARTSWITH :like OR uid %STARTSWITH :likeh)
}

Method OnAfterAllTests() As %Status
{
    set loc = ..#LOC, like = "HUM-"_loc_"-", likeo = "HUMO-"_loc_"-"
    &sql(DELETE FROM Packline.HumidityReading WHERE locationId = :loc)
    &sql(DELETE FROM SC_Data.Issue WHERE uid %STARTSWITH :like)
    &sql(DELETE FROM SC_Data.Issue WHERE uid %STARTSWITH :likeo)
    &sql(DELETE FROM SC_Data.Location WHERE uid = :loc)
    quit $$$OK
}

/// SCO raises an issue only on an object it knows: a test location.
Method OnBeforeAllTests() As %Status
{
    do ..OnAfterAllTests()
    set loc = ..#LOC
    &sql(INSERT INTO SC_Data.Location (uid, name) VALUES (:loc, 'Packline unit test'))
    quit $select(SQLCODE = 0: $$$OK, 1: $$$ERROR($$$SQLError, SQLCODE, $get(%msg)))
}

}

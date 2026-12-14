/// The SOP attached to each damp-air issue: SCO's issue analysis runs the business process
/// Packline.DampAirSOP for it, which writes the root cause, the impact, a recommendation and
/// three options into the issue's analysis in SCO.
Class Packline.Workflow
{

Parameter PROCESS = "Packline.DampAirSOP";

/// Asks SCO to run the SOP for one issue (SCO's runissueanalysis). SCO's queue service picks
/// it up within seconds. A run still in progress is left to finish.
ClassMethod Start(uid As %String) As %Status
{
    set body = {"processName":(..#PROCESS)}
    if ##class(Packline.SCO).Rest("POST", "scbi/v1/runissueanalysis/"_$zconvert(uid, "O", "URL"), body, .code, .res) {
        quit:code<300 $$$OK
        quit:$isobject(res)&&(res.Message["still running") $$$OK
        quit $$$ERROR($$$GeneralError, "SCO did not start the SOP for "_uid_": "_$select($isobject(res):res.%ToJSON(), 1:res))
    }
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.KPI.IssueApiImpl).RunIssueAnalysis(uid, body, .code)
    quit:$get(code)<400 $$$OK
    quit:$isobject(res)&&(res.Message["still running") $$$OK
    quit $$$ERROR($$$GeneralError, "SCO did not start the SOP for "_uid_": "_$select($isobject(res):res.%ToJSON(), 1:$get(code)))
}

/// Marks the issue's analyses that have not finished as terminated (SCO's status for a run
/// that is replaced), so that SCO lets the issue close. Returns how many it marked.
ClassMethod Stop(uid As %String) As %Integer
{
    &sql(SELECT ID INTO :issueId FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE 0
    set n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = ? AND status IN ('created', 'in progress', 'running custom bp')", issueId)
    while rs.%Next() {
        set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(rs.ID)
        continue:'$isobject(a)
        set a.status = "terminated", a.statusMessage = "Closed in Packline before the SOP ran."
        set:$$$ISOK(a.%Save()) n = n + 1
    }
    quit n
}

/// Starts the SOP when the issue has no analysis by it yet.
ClassMethod StartIfNone(uid As %String) As %Status
{
    quit:$isobject(..Latest(uid)) $$$OK
    quit ..Start(uid)
}

/// Called by Packline.DampAirSOP: fills SCO's analysis of the issue from its damp spell
/// (issueData: start, end, peak, zoneId) and the stored forecast.
ClassMethod Fill(context As SC.Core.BP.IssueContext) As %Status
{
    set issue = context.issue, a = context.analysis
    quit:'$isobject(issue)||'$isobject(a) $$$ERROR($$$GeneralError, "no issue or analysis in the context")
    set sop = ##class(%DynamicObject).%FromJSON(..Text(issue.issueData))
    set a.rootCauseAnalysis = sop.rootCause, a.impactAnalysis = sop.impact, a.recommendation = sop.recommendation
    set a.severity = issue.severity, a.urgency = $select(issue.severity = 1: 1, 1: 2)
    set it = sop.options.%GetIterator(), sc = $$$OK
    while it.%GetNext(, .o) && $$$ISOK(sc) {
        set sc = context.createNewScenario()
        continue:$$$ISERR(sc)
        set s = context.newScenario
        set s.optionNumber = o.n, s.optionName = o.name, s.description = o.description
        set s.recommended = o.recommended, s.feasibility = o.feasibility, s.timeImpact = o.hours
        set sc = context.addScenarioToAnalysis()
    }
    quit sc
}

/// The SOP's words for one damp spell, as JSON: rootCause, impact, recommendation, options.
ClassMethod Text(issueData As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    data = json.loads(issueData or "{}")
    hum = iris.cls("Packline.Humidity")
    inside = float(hum.TempC())
    zone = data.get("zoneId")
    data = dict(data, end=weather.data_end(data) or data.get("start"))
    if zone and zone != "ALL":          # a spell a zone's sensor measured
        from packline import zones
        z = {x[0]: x for x in zones.ZONES}.get(zone, (zone, zone, "stock"))
        return json.dumps(weather.damp_sop(data, [], inside, int(hum.Threshold()), z[1], z[2]))
    rows = [r for r in json.loads(hum.Rows()) if data.get("start", "") <= r["time"] <= data.get("end", "")]
    return json.dumps(weather.damp_sop(data, rows, inside, int(hum.Threshold())))
}

/// The latest analysis SCO keeps for an issue, or "": {"process", "status", "rootCause",
/// "impact", "recommendation", "options": [{"n", "name", "description", "recommended"}]}.
ClassMethod Latest(uid As %String) As %DynamicObject
{
    &sql(SELECT ID INTO :issueId FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE ""
    set process = ..#PROCESS
    &sql(SELECT TOP 1 ID INTO :id FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId AND processName = :process ORDER BY runSequence DESC)
    quit:SQLCODE ""
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(id)
    quit:'$isobject(a) ""
    set out = {"process":(a.processName), "status":(a.status), "rootCause":(a.rootCauseAnalysis),
               "impact":(a.impactAnalysis), "recommendation":(a.recommendation), "options":[]}
    for i = 1:1:a.scenarios.Count() {
        set s = a.scenarios.GetAt(i)
        continue:'$isobject(s)
        set o = {"n":(s.optionNumber), "name":(s.optionName), "description":(s.description)}
        do o.%Set("recommended", ''s.recommended, "boolean")
        do out.options.%Push(o)
    }
    quit out
}

}

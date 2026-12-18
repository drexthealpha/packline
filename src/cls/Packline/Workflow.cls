/// The SOPs attached to Packline's issues, each an SCO issue-analysis business process that
/// writes the root cause, the impact, a recommendation and three options into the issue's
/// analysis in SCO:
///   Packline.DampAirSOP       each damp-air issue (packline.weather.damp_sop)
///   Packline.ExpiringLotSOP   each lot issue SCO's KPIs raise: mark down, pick first (packline.sop)
///   Packline.LateSupplierSOP  each supplier to call, and the overdue shipments to chase (packline.sop)
Class Packline.Workflow
{

Parameter PROCESS = "Packline.DampAirSOP";

Parameter LOTPROCESS = "Packline.ExpiringLotSOP";

Parameter SUPPLIERPROCESS = "Packline.LateSupplierSOP";

/// Asks SCO to run an SOP for one issue (SCO's runissueanalysis). SCO's queue service picks
/// it up within seconds. A run still in progress is left to finish.
ClassMethod Start(uid As %String, process As %String = {..#PROCESS}) As %Status
{
    set body = {"processName":(process)}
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

/// Keeps a damp-air SOP's recommendation in step with its issue once readings change when to
/// act (packline.weather.sop_recommendation: "now" when a zone already reads damp, else
/// "before" the spell). Only a run waiting for Sam's choice is touched, and only that line:
/// the run is not restarted, so no second task reaches Sam.
ClassMethod Recommend(uid As %String) As %Status
{
    &sql(SELECT ID, issueData INTO :issueId, :data FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE $$$OK
    set p = ..#PROCESS
    &sql(SELECT TOP 1 ID INTO :id FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId AND processName = :p ORDER BY runSequence DESC)
    quit:SQLCODE $$$OK
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(id)
    quit:'$isobject(a) $$$OK
    quit:(a.status '= a.#STATUSWORKFLOW)||(a.recommendation = "") $$$OK
    set want = ##class(%DynamicObject).%FromJSON(..Text(data)).recommendation
    quit:want=a.recommendation $$$OK
    set a.recommendation = want
    quit a.%Save()
}

/// Starts the SOP when the issue has no analysis by it yet.
ClassMethod StartIfNone(uid As %String, process As %String = {..#PROCESS}) As %Status
{
    quit:$isobject(..Latest(uid)) $$$OK
    quit ..Start(uid, process)
}

/// The SOP for each open lot issue (SCO's StockExpiringRate and StockPackFirst) and each open
/// late-supplier issue (DO-...-call-..., DO-...-chase) that has none yet. Run after the lot
/// issues are worded (Packline.LotIssues.Describe: setup, the hourly service). Not in a test
/// sandbox, which keeps off the reviewer's issues. SCO's queue takes one analysis per poll, so
/// they are asked for in the order Sam needs them: the supplier calls, the lots to mark down
/// this week, the next lot to pick first, then the rest by expiry. Returns how many started.
ClassMethod StartAll(Output started As %Integer) As %Status
{
    set started = 0, sc = $$$OK
    quit:$data(^||PacklineSandbox) $$$OK
    set line = ##class(Packline.Actions).Line()
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT i.uid, %EXACT(i.triggerObjectId) AS kpi, i.severity, TO_CHAR(p.expirationDate, 'YYYY-MM-DD') AS exp"
        _" FROM SC_Data.Issue i LEFT JOIN SC_Data.ProductInventory p ON p.uid = i.impactedObjectId WHERE i.status <> 'closed'"
        _" AND ((i.triggerType = 'KPI' AND i.triggerObjectId IN ('StockExpiringRate', 'StockPackFirst')) OR i.uid %STARTSWITH ?)", line)
    set firstPick = 1
    while rs.%Next() {
        set process = ..ProcessFor(rs.uid, rs.kpi)
        continue:process=""
        if process = ..#SUPPLIERPROCESS { set rank = 1 }
        elseif rs.kpi = "StockPackFirst" { set rank = 4 }
        elseif rs.severity = 1 { set rank = 2 }
        else { set rank = 3 }
        set todo(rank, rs.exp_" ", rs.uid) = process
    }
    // The pick-first lot that expires soonest goes right after this week's mark-downs.
    set exp = $order(todo(4, "")), uid = $select(exp = "": "", 1: $order(todo(4, exp, "")))
    if uid '= "" set todo(2, "~", uid) = todo(4, exp, uid) kill todo(4, exp, uid)
    set rank = ""
    for { set rank = $order(todo(rank)) quit:rank=""
        set exp = ""
        for { set exp = $order(todo(rank, exp)) quit:exp=""
            set uid = ""
            for { set uid = $order(todo(rank, exp, uid), 1, process) quit:uid=""
                continue:$isobject(..Latest(uid))
                set one = ..Start(uid, process)
                if $$$ISOK(one) { set started = started + 1 } else { set sc = $$$ADDSC(sc, one) }
            }
        }
    }
    quit sc
}

/// Which SOP an issue gets ("" for none): from SCO's KPI that raised it, or its uid.
ClassMethod ProcessFor(uid As %String, kpi As %String = "") As %String
{
    quit:(kpi = "StockExpiringRate")||(kpi = "StockPackFirst") ..#LOTPROCESS
    quit:kpi="WarehouseHumidityHigh" ..#PROCESS
    quit:$extract(uid, 1, 4)="HUM-" ..#PROCESS
    quit:(uid [ "-call-SUP-")||($piece(uid, "-", *) = "chase") ..#SUPPLIERPROCESS
    quit ""
}

/// A lot this many days or fewer from expiry is marked down this week (Packline.ExpiringLotSOP's
/// decision; packline.sop.MARK_DOWN_NOW_DAYS is the same number).
Parameter MARKDOWNDAYS = 7;

/// Days from today to the expiry of the lot an issue is about ("" when unknown): from the
/// issue's issueData (Packline.LotIssues writes expirationDate there), else from SC_Data.
ClassMethod DaysLeft(issue As SC.Data.Issue) As %String
{
    quit:'$isobject(issue) ""
    set exp = ""
    try { set exp = ##class(%DynamicObject).%FromJSON(issue.issueData).%Get("expirationDate") } catch {}
    if exp = "" {
        set lot = issue.impactedObjectId
        &sql(SELECT TO_CHAR(expirationDate, 'YYYY-MM-DD') INTO :exp FROM SC_Data.ProductInventory WHERE uid = :lot)
        if SQLCODE set exp = ""
    }
    quit:exp="" ""
    set d = $zdateh($extract(exp, 1, 10), 3, , , , , , , "")
    quit:d="" ""
    quit d - $zdateh(##class(Packline.Today).Date(), 3)
}

/// The zone a damp-air issue's spell was measured in (issueData zoneId), or "" for a spell
/// the forecast found (zoneId absent or ALL).
ClassMethod Zone(issue As SC.Data.Issue) As %String
{
    quit:'$isobject(issue) ""
    set z = ""
    try { set z = ##class(%DynamicObject).%FromJSON(issue.issueData).%Get("zoneId") } catch {}
    quit z
}

/// Called by the SOP business processes once they have chosen a path: fills SCO's analysis
/// of the issue with the words and options for it. kind "damp", path "zone" or "forecast":
/// from the spell (issueData: start, end, peak, zoneId) and the stored forecast; kind "lot",
/// path "packFirst", "markDownNow" or "markDown": from the lot Packline.LotIssues wrote into
/// issueData; kind "supplier", path "chase" or "call": from the issue's own text. The
/// process sets the urgency itself.
ClassMethod Fill(context As SC.Core.BP.IssueContext, kind As %String = "damp", path As %String = "") As %Status
{
    set issue = context.issue, a = context.analysis
    quit:'$isobject(issue)||'$isobject(a) $$$ERROR($$$GeneralError, "no issue or analysis in the context")
    if kind = "damp" {
        set sop = ##class(%DynamicObject).%FromJSON(..Text(issue.issueData, path))
    } else {
        set sop = ##class(%DynamicObject).%FromJSON(..TextFor(kind, issue.uid, issue.issueData, issue.description, issue.triggerObjectId, issue.impactedObjectId, path))
    }
    set a.rootCauseAnalysis = sop.rootCause, a.impactAnalysis = sop.impact, a.recommendation = sop.recommendation
    set a.severity = issue.severity
    set it = sop.options.%GetIterator(), sc = $$$OK
    while it.%GetNext(, .o) && $$$ISOK(sc) {
        set sc = context.createNewScenario()
        continue:$$$ISERR(sc)
        set s = context.newScenario
        set s.optionNumber = o.n, s.optionName = o.name, s.description = o.description
        set s.recommended = o.recommended, s.feasibility = o.feasibility, s.timeImpact = o.hours
        set:o.cost'="" s.costImpact = o.cost
        set sc = context.addScenarioToAnalysis()
    }
    quit sc
}

/// The SOP's words for one damp spell, as JSON: rootCause, impact, recommendation, options.
/// path: "zone" (a zone's readings found it) or "forecast"; "" decides from issueData.
ClassMethod Text(issueData As %String, path As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import weather
    data = json.loads(issueData or "{}")
    hum = iris.cls("Packline.Humidity")
    inside = float(hum.TempC())
    zone = data.get("zoneId")
    if not path:
        path = "zone" if zone and zone != "ALL" else "forecast"
    data = dict(data, end=weather.data_end(data) or data.get("start"))
    if path == "zone":                  # a spell a zone's sensor or meter measured
        from packline import zones
        z = {x[0]: x for x in zones.ZONES}.get(zone, (zone, zone, "stock"))
        return json.dumps(weather.damp_sop(data, [], inside, int(hum.Threshold()), z[1], z[2]))
    rows = [r for r in json.loads(hum.Rows()) if data.get("start", "") <= r["time"] <= data.get("end", "")]
    # Where the damp air reaches: the lots' places in SCO's inventory (Packline's own dataset).
    exposed = None
    if data.get("peak"):
        from packline import samples
        inv = [{"uid": r[0], "ProductId": r[1], "Quantity": r[2], "expirationDate": r[3], "lotNumber": r[4], "locationNumber": r[5]}
               for r in iris.sql.exec("SELECT uid, productId, quantity, TO_CHAR(expirationDate,'YYYY-MM-DD'), lotNumber, locationNumber "
                                      "FROM SC_Data.ProductInventory")]
        prods = [{"uid": r[0], "Name": r[1]} for r in iris.sql.exec("SELECT uid, name FROM SC_Data.Product")]
        exposed = samples.exposure_line(samples.exposure(int(data["peak"]), inside, inv, prods, int(hum.Threshold()),
                                                         iris.cls("Packline.Today").Date()))
    return json.dumps(weather.damp_sop(data, rows, inside, int(hum.Threshold()), exposed=exposed))
}

/// The SOP's words for a lot or supplier issue, as JSON (packline.sop): rootCause, impact,
/// recommendation, options. text: the issue's description (a longer one is in issueData).
/// path: the process's choice ("packFirst", "markDownNow", "markDown"; "chase", "call");
/// "" decides from the issue as the process would.
ClassMethod TextFor(kind As %String, uid As %String, issueData As %String, description As %String = "", kpi As %String = "", lot As %String = "", path As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import sop
    try:
        data = json.loads(issueData or "{}")
    except ValueError:
        data = {}
    text = data.get("text") or description or ""
    if kind == "lot" and not data.get("productId") and lot:
        # Not worded yet (SCO's queue was quicker than Packline's words): the lot from SC_Data.
        for item, qty, exp in iris.sql.exec("SELECT productId, quantity, TO_CHAR(expirationDate, 'YYYY-MM-DD') "
                                            "FROM SC_Data.ProductInventory WHERE uid = ?", lot):
            data = dict(data, productId=item, quantity=qty, expirationDate=exp)
    if kind == "lot" and data.get("productId"):
        for (name,) in iris.sql.exec("SELECT name FROM SC_Data.Product WHERE uid = ?", data["productId"]):
            data = dict(data, name=name)
        # Its unit cost, as every page counts it: PO line value / quantity (lots.unit_costs).
        for (value, qty) in iris.sql.exec("SELECT SUM(value), SUM(quantity) FROM SC_Data.PurchaseOrderLine "
                                          "WHERE productId = ? AND quantity > 0 AND value IS NOT NULL", data["productId"]):
            if qty:
                data = dict(data, unitCost=float(value) / float(qty))
    if kind == "lot":
        asof = iris.cls("Packline.Today").Date()
        window = int(iris.cls("Packline.Lots").Window())
        if path == "packFirst" or (not path and kpi == "StockPackFirst"):
            return json.dumps(sop.lot_sop("packFirst", data, text, asof, window))
        soon = {"markDownNow": True, "markDown": False}.get(path)
        return json.dumps(sop.lot_sop("markDown", data, text, asof, window, soon=soon))
    return json.dumps(sop.supplier_sop(uid or "", text, path or None))
}

/// The latest analysis SCO keeps for an issue, or "": {"process", "status", "rootCause",
/// "impact", "recommendation", "options": [{"n", "name", "description", "recommended", "cost"}],
/// "waiting" (its run waits for Sam's choice on its IRIS Workflow task), "chosen" (the option
/// SCO recorded, actionTaken)}.
ClassMethod Latest(uid As %String) As %DynamicObject
{
    &sql(SELECT ID INTO :issueId FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE ""
    set p1 = ..#PROCESS, p2 = ..#LOTPROCESS, p3 = ..#SUPPLIERPROCESS
    &sql(SELECT TOP 1 ID INTO :id FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId AND processName IN (:p1, :p2, :p3) ORDER BY runSequence DESC)
    quit:SQLCODE ""
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(id)
    quit:'$isobject(a) ""
    set out = {"process":(a.processName), "status":(a.status), "rootCause":(a.rootCauseAnalysis),
               "impact":(a.impactAnalysis), "recommendation":(a.recommendation), "options":[], "chosen":(a.actionTaken)}
    do out.%Set("waiting", (a.status = a.#STATUSWORKFLOW) && (a.workflowId '= ""), "boolean")
    for i = 1:1:a.scenarios.Count() {
        set s = a.scenarios.GetAt(i)
        continue:'$isobject(s)
        set o = {"n":(s.optionNumber), "name":(s.optionName), "description":(s.description)}
        do:s.costImpact'="" o.%Set("cost", +s.costImpact, "number")
        do o.%Set("recommended", ''s.recommended, "boolean")
        do out.options.%Push(o)
    }
    quit out
}

/// Sam's task, the last step of each SOP (an IRIS Workflow task to Packline.Sam): its subject
/// is the issue, its message the recommendation and the options, its actions the option
/// numbers ("1,2,3"), one of which SCO's completeissueworkflow sends back as Sam's choice.
ClassMethod TaskSubject(context As SC.Core.BP.IssueContext) As %String
{
    quit $extract("Choose an option: "_context.issue.description, 1, 255)
}

ClassMethod TaskMessage(context As SC.Core.BP.IssueContext) As %String
{
    set a = context.analysis, nl = $char(13, 10), msg = a.recommendation_nl
    for i = 1:1:a.scenarios.Count() {
        set o = a.scenarios.GetAt(i)
        continue:'$isobject(o)
        set msg = msg_nl_o.optionNumber_": "_o.optionName
    }
    quit $extract(msg, 1, 30000)
}

ClassMethod TaskActions(context As SC.Core.BP.IssueContext) As %String
{
    set a = context.analysis, out = ""
    for i = 1:1:a.scenarios.Count() {
        set o = a.scenarios.GetAt(i)
        continue:'$isobject(o)
        set out = out_$select(out = "": "", 1: ",")_o.optionNumber
    }
    quit out
}

/// The task an issue's SOP waits on, or "": {"taskId", "actions" ("1,2,3"), "recommended"
/// (option number), "names" {"1": "Mark it down", ...}}. Waiting means SCO linked the run to its
/// IRIS Workflow task (analysis status "workflow", its workflowId) and the task is still open.
ClassMethod Waiting(uid As %String) As %DynamicObject
{
    &sql(SELECT ID, status INTO :issueId, :status FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE ""
    // SCO takes a choice only for an issue in workflow status: an issue opened again after a
    // close (a spell back over the line) keeps its old run's task, which no longer counts.
    quit:status'="workflow" ""
    &sql(SELECT TOP 1 ID INTO :id FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId ORDER BY runSequence DESC)
    quit:SQLCODE ""
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(id)
    quit:'$isobject(a) ""
    quit:(a.status '= a.#STATUSWORKFLOW)||(a.workflowId = "") ""
    set t = ##class(EnsLib.Workflow.TaskResponse).%OpenId(a.workflowId)
    quit:'$isobject(t) ""
    quit:t.%TaskStatus.IsComplete ""
    set out = {"taskId":(a.workflowId), "actions":(t.%Actions), "recommended":"", "names":{}}
    for i = 1:1:a.scenarios.Count() {
        set s = a.scenarios.GetAt(i)
        continue:'$isobject(s)
        do out.names.%Set(s.optionNumber, s.optionName)
        set:s.recommended&&(out.recommended = "") out.recommended = s.optionNumber
    }
    set:out.recommended="" out.recommended = $piece(out.actions, ",")
    quit out
}

/// After Sam chose (SCO's completeissueworkflow completed the task): nothing more to do in the
/// run; SCO records the option on the analysis and closes the issue. A task cancelled (the
/// issue closed another way) comes back with no option.
ClassMethod Chosen(context As SC.Core.BP.IssueContext, choice As %String) As %Status
{
    quit $$$OK
}

}

/// What Sam does on the screens goes back into SCO as issue updates, through SCO's issue
/// API (Packline.SCO), so a second person or another device sees it:
///   each "Do first" line is one SCO issue (uid DO-<date>-<kind>[-<ref>]) with an owner and
///   a next step in issueData; "Done" closes it with a note, "Not done" opens it again;
///   "Log the call" closes the supplier's call line with what was agreed, or records the
///   call as a closed issue of its own (CALL-<date>-<supplier>) when there is no such line.
Class Packline.Actions
{

/// The uid prefix of the plan's lines in SCO: "DO-". The ObjectScript tests set a prefix of
/// their own for their process only (Sandbox), so every line a test files, ticks or calls
/// about is the test's own issue, and the reviewer's lines and answers are never touched.
ClassMethod Line() As %String
{
    quit $get(^||PacklineSandbox("line"), "DO-")
}

/// Starts (on = 1) or ends a test sandbox in this process: lines are filed as "DOTEST-" and a
/// call's answers are kept in a process-private global. Nothing else sees either.
ClassMethod Sandbox(on As %Boolean = 1)
{
    kill ^||PacklineSandbox
    set:on ^||PacklineSandbox("line") = "DOTEST-"
}

/// The uid prefix of a call logged with no open call line: "CALL-", or "CALLTEST-" in a test
/// sandbox, so a reviewer's own calls are not counted by a test and a test's never by the pages.
ClassMethod CallPrefix() As %String
{
    quit $select($data(^||PacklineSandbox("line")): "CALLTEST-", 1: "CALL-")
}

/// Where the call answers live: ^Packline("Answers"), or the sandbox's own copy.
ClassMethod AnswersRef() As %String
{
    quit $select($data(^||PacklineSandbox("line")): $name(^||PacklineSandbox("Answers")), 1: $name(^Packline("Answers")))
}

/// The number of answers each supplier's call has had on one day, as JSON {supplierId: n}.
ClassMethod AnswerCounts(asof As %String) As %String
{
    set ref = ..AnswersRef(), out = {}, sup = ""
    for {
        set sup = $order(@ref@(asof, sup)) quit:sup=""
        set n = 0, k = ""
        for { set k = $order(@ref@(asof, sup, k)) quit:k=""  set n = n + 1 }
        do out.%Set(sup, n)
    }
    quit out.%ToJSON()
}

/// Raises the issue of every "Do first" line that has none yet. Returns how many were new.
ClassMethod Raise(asof As %String = {##class(Packline.Today).Date()}, Output raised As %Integer) As %Status
{
    set raised = 0, sc = $$$OK
    try {
        set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(asof, 0))
        set it = b.actionItems.%GetIterator()
        while it.%GetNext(, .item) {
            // Lines about an event with its own issue (a damp spell's HUM-, SCO's lot issues) point at it: not filed again.
            continue:$extract(item.uid, 1, $length(..Line()))'=..Line()
            continue:##class(Packline.Humidity).IssueExists(item.uid)
            $$$ThrowOnError(##class(Packline.SCO).CreateIssue(..Body(item)))
            set raised = raised + 1
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The hourly re-check: an open "Do first" issue of the day whose line is no longer on the
/// board (the part is no longer short, the supplier no longer due a call, the expired lots
/// are booked out, the late orders shipped) is closed in SCO, with a note that says so.
/// Lines still on the board, and issues Sam closed, are left as they are. Returns how many
/// were closed.
ClassMethod Reconcile(asof As %String = {##class(Packline.Today).Date()}, Output closed As %Integer) As %Status
{
    set closed = 0, sc = $$$OK
    try {
        set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(asof, 0))
        set it = b.actionItems.%GetIterator()
        while it.%GetNext(, .item) {
            set u = item.uids.%GetIterator()
            while u.%GetNext(, .uid) { set want(uid) = 1 }
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH ? AND status <> 'closed'", ..Line()_asof_"-")
        while rs.%Next() {
            continue:$data(want(rs.uid))
            set one = ##class(Packline.SCO).CloseIssue(rs.uid, "Cleared: no longer on the Monday board when Packline checked at "_$zdatetime($horolog, 3, 2)_".")
            if $$$ISERR(one) { set sc = $$$ADDSC(sc, one) } else { set closed = closed + 1 }
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod Body(item As %DynamicObject) As %DynamicObject [ Language = python ]
{
    import iris, json
    from packline import board
    return iris.cls("%DynamicObject")._FromJSON(json.dumps(board.action_issue(json.loads(item._ToJSON()))))
}

/// Closes one Packline issue in SCO with Sam's note. A "Do first" line not raised yet is
/// raised first (the board can be newer than the hourly run).
/// Sam's Done on an issue. When the issue's SOP waits for his choice (its IRIS Workflow task,
/// Packline.Workflow.Waiting), the choice goes to SCO's own completeissueworkflow: option (an
/// option number; "" takes the SOP's recommended one) and the note, which SCO records on the
/// analysis (actionTaken) and the issue (resolution); the issue is then closed with who chose.
/// Otherwise SCO's closeissue, with the note. Either way SCO keeps who did it (resolutionUser).
ClassMethod Done(uid As %String, note As %String = "", option As %String = "", user As %String = {$username}) As %Status
{
    if '##class(Packline.Humidity).IssueExists(uid) {
        if $extract(uid, 1, $length(..Line())) '= ..Line() quit $$$ERROR($$$GeneralError, "no Packline issue "_uid)
        set item = ..Item(uid)
        if '$isobject(item) quit $$$ERROR($$$GeneralError, "no Packline issue "_uid)
        $$$QuitOnError(##class(Packline.SCO).CreateIssue(..Body(item)))
    }
    &sql(SELECT status INTO :status FROM SC_Data.Issue WHERE uid = :uid)
    if $get(status) = "closed" quit $$$OK          // done already: SCO allows no second close
    if note = "" set note = "Done in Packline by "_user
    set w = ##class(Packline.Workflow).Waiting(uid)
    if $isobject(w) {
        if option = "" set option = w.recommended
        if '$listfind($listfromstring(w.actions), option) quit $$$ERROR($$$GeneralError, "option "_option_" is not one of "_w.actions_" for "_uid)
        set said = "Option "_option_$select(w.names.%Get(option) '= "": ": "_w.names.%Get(option), 1: "")_", chosen by "_user_". "_note
        $$$QuitOnError(##class(Packline.SCO).CompleteWorkflow(uid, option, $extract(said, 1, 500)))
        quit ##class(Packline.SCO).UpdateIssue(uid, {"status":"closed", "resolutionUser":(user)})
    }
    if option '= "" quit $$$ERROR($$$GeneralError, uid_" has no SOP waiting for a choice")
    $$$QuitOnError(##class(Packline.SCO).CloseIssue(uid, $extract(note, 1, 500)))
    quit ##class(Packline.SCO).UpdateIssue(uid, {"resolutionUser":(user)})
}

/// Done for a call line whose SOP waits on Sam's choice, without making the caller wait: SCO's
/// completeissueworkflow takes about 5 s to return (its own wait, after the task is complete).
/// The line is marked closing (^Packline("Closing", uid)), which the board and Issues read as
/// closed, and a background job sends the choice and closes the issue (Finish). A line with
/// no SOP waiting, or a test sandbox (which checks SCO's record at once), is done here.
ClassMethod DoneSoon(uid As %String, note As %String = "") As %Status
{
    if ($data(^||PacklineSandbox("line"))) || '$isobject(##class(Packline.Workflow).Waiting(uid)) quit ..Done(uid, note)
    set ^Packline("Closing", uid) = $lb($zdatetime($ztimestamp, 3, 1), note)
    kill ^Packline("CloseFailed", uid)
    job ##class(Packline.Actions).Finish(uid, note, $username)::5
    if '$test kill ^Packline("Closing", uid) quit ..Done(uid, note)
    quit $$$OK
}

/// The background half of DoneSoon: SCO's completeissueworkflow, then the issue closed. A
/// failure is kept in ^Packline("CloseFailed", uid) (For IT shows it) and the line opens again.
ClassMethod Finish(uid As %String, note As %String, user As %String)
{
    try {
        set sc = ..Done(uid, $select(note = "": "Done in Packline by "_user, 1: note), , user)
    } catch ex {
        set sc = ex.AsStatus()
    }
    set:$$$ISERR(sc) ^Packline("CloseFailed", uid) = $system.Status.GetErrorText(sc)
    kill ^Packline("Closing", uid)
}

/// True while a call line's close runs in the background (DoneSoon).
ClassMethod Closing(uid As %String) As %Boolean
{
    quit $data(^Packline("Closing", uid)) > 0
}

/// The note a call line closing in the background is closed with (DoneSoon), or "".
ClassMethod ClosingNote(uid As %String) As %String
{
    quit $listget($get(^Packline("Closing", uid)), 2)
}

/// Waits (up to `seconds`) until no close runs in the background; 1 when none is left.
ClassMethod Settle(seconds As %Integer = 20) As %Boolean
{
    for i = 1:1:seconds * 4 { quit:'$data(^Packline("Closing"))  hang 0.25 }
    quit '$data(^Packline("Closing"))
}

/// The damp-air card before its day: Sam marks the precautions taken (dock doors shut, soft
/// stock covered). The issue stays open while the damp spell is ahead (SCO's KPI would raise it
/// again), so this is kept as the issue's note in SCO: who, when and what. SCO closes the issue
/// by itself once the spell has passed.
ClassMethod Ready(uid As %String) As %Status
{
    &sql(SELECT status INTO :status FROM SC_Data.Issue WHERE uid = :uid)
    quit:SQLCODE $$$ERROR($$$GeneralError, "no Packline issue "_uid)
    quit:status="closed" $$$OK
    set when = $zdatetime($ztimestamp, 3, 1)
    quit ##class(Packline.SCO).UpdateIssue(uid, {"resolutionNote":("Precautions taken: dock doors to stay shut and soft stock covered, noted by "_$username_" at "_when_" UTC.")})
}

ClassMethod Undo(uid As %String) As %Status
{
    // A close still running in the background (DoneSoon) ends first, then the issue reopens.
    for i = 1:1:80 { quit:'..Closing(uid)  hang 0.25 }
    if '##class(Packline.Humidity).IssueExists(uid) quit $$$ERROR($$$GeneralError, "no Packline issue "_uid)
    quit ##class(Packline.SCO).ReopenIssue(uid)
}

/// A supplier call. The call's answers (Answer, recorded first by Packline.API) count against
/// what the call card asked (Asks): each PO owed by the week's end and each shipment past its
/// PO date. When every one has an answer, the supplier's "Call" line of the day is closed with
/// the note. While some are still open, the line stays open, its next step names them, and
/// the call itself is kept as a closed issue of its own, CALL-<date>-<supplier>-<time>, as is
/// a call with no open line (closed already, or the supplier has none): every call is in SCO.
/// Returns the uid of the line (open) or of the issue that holds the call; progress is
/// {"asked", "answered", "left": [labels]}.
ClassMethod LogCall(supplierId As %String, note As %String, Output uid As %String, Output progress As %DynamicObject) As %Status
{
    set asof = ##class(Packline.Today).Date()   // a call always counts for today
    set note = $extract("Call logged by "_$username_$select(note = "": ".", 1: ": "_note), 1, 500)
    set progress = ##class(%DynamicObject).%FromJSON(..Progress(supplierId))
    set line = ..Line()_asof_"-call-"_supplierId, open = 0
    if ##class(Packline.Humidity).IssueExists(line) {
        &sql(SELECT status INTO :status FROM SC_Data.Issue WHERE uid = :line)
        set open = (status '= "closed")
    } elseif $isobject(..Item(line)) {
        set open = 1
    }
    if open && 'progress.left.%Size() {
        // Every order answered: the line's next step says so before SCO closes it, so the
        // closed issue does not keep the last call's "Still to confirm" list.
        set uid = line
        if '##class(Packline.Humidity).IssueExists(line) {
            set item = ..Item(line)
            if $isobject(item) $$$QuitOnError(##class(Packline.SCO).CreateIssue(..Body(item)))
        }
        $$$QuitOnError(..SetNextStep(line, ..AllAnswered(progress.%ToJSON())))
        quit ..DoneSoon(line, note)
    }
    &sql(SELECT name INTO :name FROM SC_Data.Supplier WHERE uid = :supplierId)
    if SQLCODE quit $$$ERROR($$$GeneralError, "no supplier "_supplierId)
    // Two calls in the same second (a double click, two people) each get their own uid:
    // the time to the millisecond, then -2, -3, ... if that is taken; under a lock so two
    // processes do not pick the same one.
    lock +^Packline("Call", supplierId):10
    if '$test quit $$$ERROR($$$GeneralError, "another call to "_supplierId_" is being logged; try again")
    set sc = $$$OK
    try {
        set uid = ..CallUid(asof, supplierId)
        set data = {"owner":"Sam", "nextStep":"None: the call is logged.", "raisedBy":"Packline"}
        set body = {"uid":(uid), "description":("Call to "_name_" logged."), "severity":3,
            "impactedObjectType":"Supplier", "impactedObjectId":(supplierId),
            "triggerType":"API", "triggerObjectId":"PacklineDoFirst", "issueData":(data.%ToJSON())}
        $$$ThrowOnError(##class(Packline.SCO).CreateIssue(body))
        $$$ThrowOnError(##class(Packline.SCO).CloseIssue(uid, note))
        set progress.callUid = uid
        if open {
            // The line stays open: its next step says what is still to confirm.
            if '##class(Packline.Humidity).IssueExists(line) $$$ThrowOnError(..Raise(asof))
            $$$ThrowOnError(..SetNextStep(line, ..StillToConfirm(progress.%ToJSON())))
            set uid = line
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    lock -^Packline("Call", supplierId)
    quit sc
}

/// Writes one issue's next step (issueData.nextStep) in SCO, keeping the rest of its issueData.
ClassMethod SetNextStep(uid As %String, step As %String) As %Status
{
    &sql(SELECT issueData INTO :raw FROM SC_Data.Issue WHERE uid = :uid)
    if SQLCODE quit $$$ERROR($$$GeneralError, "no SCO issue "_uid)
    set d = ##class(%DynamicObject).%FromJSON($select($get(raw) = "": "{}", 1: raw))
    set d.nextStep = step
    quit ##class(Packline.SCO).UpdateIssue(uid, {"issueData":(d.%ToJSON())})
}

/// The call line's next step once every order has an answer (packline.suppliers.all_answered).
ClassMethod AllAnswered(progress As %String) As %String [ Language = python ]
{
    import json
    from packline import suppliers
    return suppliers.all_answered(json.loads(progress))
}

ClassMethod StillToConfirm(progress As %String) As %String [ Language = python ]
{
    import json
    from packline import suppliers
    return suppliers.still_to_confirm(json.loads(progress))
}

/// What the call card asks one supplier about today (packline.suppliers.call_asks), as JSON.
ClassMethod Asks(supplierId As %String) As %String [ Language = python ]
{
    import iris, json
    from packline import board, scdata
    asof = iris.cls("Packline.Today").Date()
    return json.dumps(board.supplier_detail(scdata.load(iris), supplierId, asof)["asks"])
}

/// The full ref of the order a call asks about that ref names (its uid or first 8 characters), or "".
ClassMethod Resolve(asks As %String, ref As %String) As %String [ Language = python ]
{
    import json
    from packline import suppliers
    a = suppliers.find_ask(json.loads(asks or "[]"), ref)
    return a["ref"] if a else ""
}

/// One call's answers in words, for SCO's note (packline.suppliers.answers_note).
ClassMethod Note(given As %String, asks As %String) As %String [ Language = python ]
{
    import json
    from packline import suppliers
    return suppliers.answers_note([(a["ref"], a["value"]) for a in json.loads(given)], json.loads(asks or "[]"))
}

/// The answers recorded today for one supplier: {full ref: "YYYY-MM-DD" or "onTime"}.
ClassMethod Answers(supplierId As %String) As %DynamicObject
{
    set asof = ##class(Packline.Today).Date(), out = {}, ref = ""
    set root = ..AnswersRef()
    for { set ref = $order(@root@(asof, supplierId, ref), 1, v) quit:ref=""  do out.%Set(ref, $list(v)) }
    quit out
}

/// Records one answer the supplier gave on a call: a date, or "onTime" (on time as planned).
ClassMethod Answer(supplierId As %String, ref As %String, value As %String)
{
    set root = ..AnswersRef()
    set @root@(##class(Packline.Today).Date(), supplierId, ref) = $lb(value, $username, $zdatetime($ztimestamp, 3))
}

/// The call's progress: asked, answered, and the labels still open, as JSON.
ClassMethod Progress(supplierId As %String, asks As %String = "") As %String [ Language = python ]
{
    import iris, json
    from packline import suppliers
    me = iris.cls("Packline.Actions")
    asks = json.loads(asks or me.Asks(supplierId))
    answers = json.loads(me.Answers(supplierId)._ToJSON())
    return json.dumps(suppliers.call_progress(asks, answers))
}

/// CALL-<date>-<supplier>-<hhmmssmmm> (CALLTEST- in a test sandbox), with -2, -3, ... when SCO has that uid already.
ClassMethod CallUid(asof As %String, supplierId As %String) As %String
{
    set t = $piece($ztimestamp, ",", 2)
    set base = ..CallPrefix()_asof_"-"_supplierId_"-"_$translate($ztime(t\1, 1), ":")_$extract($piece($fnumber(t, "", 3), ".", 2)_"000", 1, 3)
    set uid = base
    for n = 2:1 { quit:'##class(Packline.Humidity).IssueExists(uid)  set uid = base_"-"_n }
    quit uid
}

/// The "Do first" line with this uid on today's board, or "": only today's lines are raised.
ClassMethod Item(uid As %String) As %DynamicObject
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(##class(Packline.Today).Date(), 0))
    set it = b.actionItems.%GetIterator()
    while it.%GetNext(, .item) { if item.uid = uid return item }
    quit ""
}

/// Status of Packline's issues in SCO, by uid: {"DO-...": {"status", "note", "closed", "owner", "nextStep"}}.
ClassMethod Statuses(prefix As %String = "") As %DynamicObject
{
    set out = {}
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT uid, status, resolutionNote, COALESCE(closeTime, lastUpdatedTime) AS closeTime, issueData FROM SC_Data.Issue"
        _" WHERE uid %STARTSWITH ? OR uid %STARTSWITH ? OR uid %STARTSWITH 'HUM-' OR uid %STARTSWITH 'HUMO-'", ..Line(), ..CallPrefix())
    while rs.%Next() {
        continue:(prefix'="")&&($extract(rs.uid, 1, $length(prefix))'=prefix)
        set row = {"status":(rs.status), "note":(rs.resolutionNote), "closed":(rs.closeTime)}
        try {
            set data = ##class(%DynamicObject).%FromJSON(rs.issueData)
            set row.owner = data.owner, row.nextStep = data.nextStep
        } catch { }
        do out.%Set(rs.uid, row)
    }
    quit out
}

}

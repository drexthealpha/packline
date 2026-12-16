/// Packline's calls into SCO, through SCO's documented REST APIs where it can:
///   /api/SC/scdata/v1/issues (create, update), /purchaseorders/:uid and /supplyshipments/:uid
///   (update: a date from a supplier call), /api/SC/scbi/v1/closeissue/:uid,
///   /api/SC/scbi/v1/kpi/definitions/:name and /kpi/values/:name.
/// A REST call needs a signed-in user. While Packline.API serves a request that came with
/// Basic auth (a script, curl -u), that Authorization header is passed on to SCO's REST API
/// (through the web gateway, ^Packline("SCOHost"), default "webgateway"), so SCO checks that
/// user's rights. The pages sign in once (Packline.API.SignIn) and send no password, so
/// their requests use the in-process way below, as the signed-in user.
/// Packline's own sign-in (sam) has SQL rights only inside Packline's web applications, so its
/// requests always use the in-process way.
/// Background work (the hourly weather service, setup.sh) has no user to pass on and keeps
/// no password, so it calls the classes behind those same routes in-process (*ApiImpl, with
/// a %request/%response pair of its own); so does a request when the gateway cannot be
/// reached. ^Packline("SCOVia") records which way the last call went.
Class Packline.SCO
{

/// The Authorization header of the browser request being served, or "".
ClassMethod Auth() As %String
{
    quit:'$isobject($get(%request)) ""
    quit:'%request.%IsA("%CSP.Request") ""
    quit $get(%request.CgiEnvs("HTTP_AUTHORIZATION"))
}

/// One call to SCO's REST API with the caller's credentials. Returns 0 when it could not be
/// made (no user to pass on, gateway down, route or login refused): the caller then uses
/// the in-process class. Otherwise 1, with code (HTTP status) and res (the parsed body).
ClassMethod Rest(method As %String, path As %String, body As %DynamicAbstractObject = "", Output code As %Integer, Output res) As %Boolean
{
    set code = 0, res = ""
    set auth = ..Auth()
    quit:auth="" 0
    quit:$get(^Packline("SCORest"), 1)=0 0
    // A user whose SQL rights come from Packline's web-only role (sam: Packline.Setup.Users)
    // has none in SCO's own REST application, where SCO answers some routes with an error of
    // its own rather than a 403 (runissueanalysis: "Error while getting Issue object"). Such a
    // user goes the in-process way, with the rights Packline's web application gives.
    quit:$listfind($listfromstring($roles), ##class(Packline.Setup).#APPROLE) 0
    try {
        set req = ##class(%Net.HttpRequest).%New()
        set req.Server = $get(^Packline("SCOHost"), "webgateway"), req.Port = $get(^Packline("SCOPort"), 80)
        set req.Timeout = 10, req.OpenTimeout = 2
        do req.SetHeader("Authorization", auth)
        do req.SetHeader("Accept", "application/json")
        if $isobject(body) {
            set req.ContentType = "application/json", req.ContentCharset = "utf-8"
            do req.EntityBody.Write(body.%ToJSON())
        }
        set sc = req.Send(method, "/api/SC/"_path)
        if $$$ISERR(sc) set code = 0 quit
        set code = req.HttpResponse.StatusCode, text = ""
        if $isobject(req.HttpResponse.Data) {
            while 'req.HttpResponse.Data.AtEnd { set text = text _ req.HttpResponse.Data.Read(32000) }
        } else {
            set text = req.HttpResponse.Data
        }
        set text = $zconvert(text, "I", "UTF8")
        // Keep only the JSON: this release can print its request object ahead of the answer.
        set at = $find(text, "{") - 1, at2 = $find(text, "[") - 1
        if (at2 > 0) && ((at <= 0) || (at2 < at)) set at = at2
        if at > 0 { try { set res = ##class(%DynamicAbstractObject).%FromJSON($extract(text, at, *)) } catch { set res = text } }
        else { set res = text }
    } catch ex {
        set code = 0
    }
    // Not reached, not signed in, no such route on this SCO, or a user without SCO's API
    // rights (Packline's own role has none, Packline.Setup.Users): the in-process way.
    if (code = 0) || (code = 401) || (code = 403) || (code = 404) || (code = 405) quit 0
    set ^Packline("SCOVia") = "REST "_$zdatetime($horolog, 3)
    quit 1
}

ClassMethod InProcess() [ Private ]
{
    set ^Packline("SCOVia") = "in-process "_$zdatetime($horolog, 3)
}


/// The value SCO's Business KPI API reports for one KPI (GET /kpi/values/:name).
/// On this release that code also prints its request object; the print goes to the null
/// device here, so it cannot end up in Packline's own answer.
ClassMethod KpiValue(name As %String) As %DynamicAbstractObject
{
    if ..Rest("GET", "scbi/v1/kpi/values/"_$zconvert(name, "O", "URL"), , .code, .res) && $isobject(res) && (code < 300) quit res
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set io = $io, null = ##class(%Device).GetNullDevice(), v = ""
    open null use null
    try {
        set v = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiValue(name)
    } catch ex { }
    use io close null
    if $isobject($get(ex)) throw ex
    quit v
}

/// SCO's definition of one KPI (GET /kpi/definitions/:name), as an object.
ClassMethod KpiDefinition(name As %String) As %DynamicObject
{
    if ..Rest("GET", "scbi/v1/kpi/definitions/"_$zconvert(name, "O", "URL"), , .code, .res) && $isobject(res) && (code < 300) quit res
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set def = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinition(name)
    quit $select($isobject(def): def, 1: ##class(%DynamicObject).%FromJSON(def))
}

/// Creates a Business KPI definition in SCO (POST /kpi/definitions), or updates it when SCO
/// already has one of that name (PUT /kpi/definitions/:name). how: "created" or "updated".
ClassMethod PutKpi(def As %DynamicObject, Output how As %String) As %Status
{
    set how = "created"
    if ..Rest("POST", "scbi/v1/kpi/definitions", def, .code, .res) {
        quit:code<300 $$$OK
        set how = "updated"
        if ..Rest("PUT", "scbi/v1/kpi/definitions/"_$zconvert(def.name, "O", "URL"), def, .code, .res) quit ..RestStatus(code, res)
    }
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    // As over REST: create, and when SCO refuses (it has one of that name), update.
    set how = "created", res = ##class(SC.Core.API.KPI.KpiApiImpl).CreateKpiDefinition(def)
    quit:+%response.Status<400 ..Status(res)
    set %response = ##class(%CSP.Response).%New()
    set how = "updated", res = ##class(SC.Core.API.KPI.KpiApiImpl).UpdateKpiDefinition(def.name, def)
    quit ..Status(res)
}

/// The eight KPIs Packline posts, as SCO reports them:
/// [{"name", "label", "value", "raw", "base", "watching", "warning"}], and for a percentage
/// "value" as raw / base to one decimal (also "exact") and SCO's own rounding as "scoValue". SupplierOTIF's value
/// is already that share (81.0).
ClassMethod Kpis() As %DynamicArray
{
    set out = []
    for name = "SupplierOTIF", "LatePOLines", "StockExpiringRate", "StockPackFirst", "LateStoreOrders", "RevenueByBasket", "WarehouseHumidityHigh", "OutdoorHumidityHigh" {
        set row = {"name":(name)}
        try {
            set def = ..KpiDefinition(name)
            set row.label = def.label, row.watching = def.watchingThreshold, row.warning = def.warningThreshold
            set row.valueType = def.deepseeKpiSpec.valueType
            set v = ..KpiValue(name).values.%Get(0)
            set row.value = v.value
            if $isobject(v.details) set row.raw = v.details.rawValue, row.base = v.details.baseValue
            // A percentage: SCO's value is rounded up to a whole number (64,569 of 122,783: 53).
            // value is raw / base to one decimal (52.6), the figure every page shows; SCO's
            // own rounding stays beside it as scoValue, so no answer shows a second figure.
            if (row.valueType = "percentage") && +row.base {
                do row.%Set("scoValue", row.value, "number")
                do row.%Set("value", +$fnumber(100 * row.raw / row.base, "", 1), "number")
                do row.%Set("exact", row.value, "number")
                set row.valueIs = "the share to one decimal (raw / base), as every page shows it; scoValue is SCO's own whole-number rounding"
            }
            // SupplierOTIF is a raw KPI whose measure is the share to one decimal (81.0), so
            // SCO's own value is the figure the pages show; raw and base are its PO lines.
            if name = "SupplierOTIF" {
                set raw = 0, base = 0, it = ..SupplierOTIF().%GetIterator()
                while it.%GetNext(, .s) { set raw = raw + s.otif, base = base + s.due }
                set row.raw = raw, row.base = base
                do row.%Set("exact", +row.value, "number")
                set row.valueIs = "SCO's value: the share of PO lines on time in full, one decimal"
            }
        } catch ex {
            set row.error = ex.DisplayString()
        }
        do out.%Push(row)
    }
    quit out
}

/// PO lines due and on time in full per supplier, counted in the cube SCO's SupplierOTIF KPI
/// reads (its value is the share of these, to one decimal): {"Prairie Crunch Snacks":
/// {"due": 389, "otif": 231}, ...}. The screens show these, so the supplier table, the
/// standings, the calls and the KPI are one number.
ClassMethod SupplierOTIF() As %DynamicObject
{
    set out = {}, cube = ..KpiDefinition("SupplierOTIF").deepseeKpiSpec.cube
    for pass = "due", "otif" {
        set filter = "[due].[H1].[flag].&[Yes]"_$select(pass = "otif": ",[otif].[H1].[flag].&[Yes]", 1: "")
        set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT {[Measures].[%COUNT]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM ["_cube_"] %FILTER ("_filter_")", , .sc)
        $$$ThrowOnError(sc)
        for r = 1:1:rs.%GetRowCount() {
            kill labels
            do rs.%GetOrdinalLabel(.labels, 2, r)
            set name = $get(labels(1)), row = out.%Get(name)
            if '$isobject(row) set row = {"due":0, "otif":0} do out.%Set(name, row)
            do row.%Set(pass, +rs.%GetOrdinalValue(1, r), "number")
        }
    }
    quit out
}

/// One SCO Business KPI split by one of its dimensions, worked out the way the KPI works
/// out its value: its cube, measure, KPI and base conditions and the dimension, all read
/// from the KPI definition in SCO. {"<member>": {"value": n, "base": n}, ...}; base only
/// for a KPI with base conditions.
ClassMethod KpiBreakdown(kpi As %String, dimension As %String) As %DynamicObject
{
    set spec = ..KpiDefinition(kpi).deepseeKpiSpec
    set dim = ""
    set it = spec.kpiDimensions.%GetIterator()
    while it.%GetNext(, .d) { if d.name = dimension set dim = d.cubeDimension }
    if dim = "" $$$ThrowStatus($$$ERROR($$$GeneralError, kpi_" has no dimension "_dimension))
    set out = {}, passes = $listbuild("value") _ $select($isobject(spec.baseConditions) && spec.baseConditions.%Size(): $listbuild("base"), 1: "")
    for i = 1:1:$listlength(passes) {
        set pass = $list(passes, i)
        set filter = $select(pass = "base": spec.baseConditions.%Get(0), 1: spec.kpiConditions.%Get(0))
        set rs = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT {[Measures].["_spec.kpiMeasure_"]} ON 0, NON EMPTY "_dim_".Members ON 1 FROM ["_spec.cube_"] %FILTER "_filter, , .sc)
        $$$ThrowOnError(sc)
        for r = 1:1:rs.%GetRowCount() {
            kill labels
            do rs.%GetOrdinalLabel(.labels, 2, r)
            set name = $get(labels(1)), row = out.%Get(name)
            if '$isobject(row) set row = {"value":0} do out.%Set(name, row)
            do row.%Set(pass, +rs.%GetOrdinalValue(1, r), "number")
        }
    }
    quit out
}

/// POST /issues through SCO. body: uid, description (128), severity, impactedObjectType,
/// impactedObjectId, triggerType, triggerObjectId, issueData (512, JSON: owner, nextStep).
ClassMethod CreateIssue(body As %DynamicObject) As %Status
{
    if ..Rest("POST", "scdata/v1/issues", body, .code, .res) quit ..RestStatus(code, res)
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.IssueApiImpl).CreateIssue(body)
    quit ..Status(res)
}

/// POST /closeissue/:uid {"comment"} through SCO: status closed, resolution type manual,
/// the comment as resolution note. SCO refuses to close an issue while an analysis of it
/// is waiting to run (the damp-air SOP, queued for SCO's next minute): that run is marked
/// terminated, as SCO marks a run the user replaces, and the close is sent again.
ClassMethod CloseIssue(uid As %String, note As %String) As %Status
{
    set sc = ..CloseOnce(uid, note)
    if $$$ISERR(sc) && ($system.Status.GetErrorText(sc) [ "in progress") && ##class(Packline.Workflow).Stop(uid) {
        set sc = ..CloseOnce(uid, note)
    }
    quit sc
}

ClassMethod CloseOnce(uid As %String, note As %String) As %Status [ Private ]
{
    if ..Rest("POST", "scbi/v1/closeissue/"_$zconvert(uid, "O", "URL"), {"comment":(note)}, .code, .res) quit ..RestStatus(code, res)
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.KPI.IssueApiImpl).CloseIssue(uid, {"comment":(note)}, .code)
    if $get(code) >= 400 quit $$$ERROR($$$GeneralError, "SCO did not close "_uid_": "_..Reason($select($isobject(res): res, 1: code)))
    quit $$$OK
}

/// POST /completeissueworkflow/:uid {"selectedOption", "comment"} through SCO: the choice on the
/// IRIS Workflow task the issue's SOP waits on. SCO completes the task with that option (the SOP
/// run resumes and ends), records it on the analysis (actionTaken, resolution workflowAction)
/// and puts the comment on the issue (status "workflow action triggered"). SCO waits 5 seconds
/// for the run to resume before it answers.
ClassMethod CompleteWorkflow(uid As %String, option As %String, comment As %String) As %Status
{
    set body = {"selectedOption":(option), "comment":(comment)}
    if ..Rest("POST", "scbi/v1/completeissueworkflow/"_$zconvert(uid, "O", "URL"), body, .code, .res) quit ..RestStatus(code, res)
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.KPI.IssueApiImpl).CompleteWorkflow(uid, body, .code)
    if $get(code) >= 400 quit $$$ERROR($$$GeneralError, "SCO did not take the choice for "_uid_": "_..Reason($select($isobject(res): res, 1: code)))
    quit $$$OK
}

/// PATCH /issues/:uid through SCO.
ClassMethod UpdateIssue(uid As %String, body As %DynamicObject) As %Status
{
    if ..Rest("PATCH", "scdata/v1/issues/"_$zconvert(uid, "O", "URL"), body, .code, .res) quit ..RestStatus(code, res)
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.IssueApiImpl).UpdateIssue(uid, body)
    quit ..Status(res)
}

/// The date a supplier gave on a call, written into SCO's own record through SCO's data API:
/// on a purchase order it is the committed delivery date (PATCH /purchaseorders/:uid), on a
/// supply shipment still on its way the updated arrival (PATCH /supplyshipments/:uid). ref:
/// a PO or shipment uid, or its first 8 characters as the pages show it; it must be this
/// supplier's, open (PO) or not delivered (shipment). date: 2026-12-15. what: "PO 9c2e279b"
/// or "shipment d9882c88". The PO's requested date and the carrier's committed arrival stay
/// as they were, so the on-time KPI still judges against the first promise.
/// saved: what SCO now keeps, read back from SCO's own data API after the write (GET
/// /purchaseorders/:uid or /supplyshipments/:uid), as {object, uid, field, value, sql, api}, where
/// uid is the full id (the pages show its first 8 characters), value the date as 2026-12-15,
/// and sql and api read it back with that full id, ready to paste.
ClassMethod Redate(supplierId As %String, ref As %String, date As %String, Output what As %String, Output saved As %DynamicObject) As %Status
{
    set what = "", uid = "", kind = "", saved = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.PurchaseOrder WHERE supplierId = ? AND %EXACT(orderStatus) IN ('Open', 'PartialShip') AND (uid = ? OR uid %STARTSWITH ?)", supplierId, ref, ref_"-")
    if rs.%Next() { set uid = rs.uid, kind = "PO" }
    else {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SupplyShipment WHERE supplierId = ? AND deliveredDateTime IS NULL AND (uid = ? OR uid %STARTSWITH ?)", supplierId, ref, ref_"-")
        if rs.%Next() set uid = rs.uid, kind = "shipment"
    }
    quit:uid="" $$$ERROR($$$GeneralError, "no open PO or undelivered shipment "_ref_" of "_supplierId)
    set what = kind_" "_$extract(uid, 1, 8)
    set field = $select(kind = "PO": "committedDeliveryDate", 1: "updatedEta")
    // The value before the call, kept for an Undo (Packline.Data.DateChange).
    set old = ..Record(kind, uid).%Get(field)
    set sc = ..WriteDate(kind, uid, field, date_"T00:00:00Z")
    quit:$$$ISERR(sc) sc
    set value = $extract(..Record(kind, uid).%Get(field), 1, 10)
    set obj = $select(kind = "PO": "PurchaseOrder", 1: "SupplyShipment")
    // With the full id, ready to paste: the SQL and SCO's own API path that read the date back.
    set saved = {"object":(obj), "uid":(uid), "field":(field), "value":(value),
                 "sql":("SELECT uid, "_field_" FROM SC_Data."_obj_" WHERE uid = '"_uid_"'"),
                 "api":("/api/SC/scdata/v1/"_$select(kind = "PO": "purchaseorders/", 1: "supplyshipments/")_uid)}
    if value '= date quit $$$ERROR($$$GeneralError, "SCO kept the date "_value_" for that order, not "_date)
    set saved.changeId = ##class(Packline.Data.DateChange).Note(supplierId, obj, uid, field, old, value)
    quit $$$OK
}

/// One date field of a purchase order (kind "PO") or supply shipment, through SCO's data API
/// (PATCH /purchaseorders/:uid, /supplyshipments/:uid), else in-process. value "" clears it.
ClassMethod WriteDate(kind As %String, uid As %String, field As %String, value As %String) As %Status
{
    set body = {}
    if value = "" { do body.%Set(field, "", "null") } else { do body.%Set(field, value) }
    set path = "scdata/v1/"_$select(kind = "PO": "purchaseorders/", 1: "supplyshipments/")_$zconvert(uid, "O", "URL")
    if ..Rest("PATCH", path, body, .code, .res) quit ..RestStatus(code, res)
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    if kind = "PO" { set res = ##class(SC.Core.API.Data.PurchaseOrderApiImpl).UpdatePurchaseOrder(uid, body) }
    else { set res = ##class(SC.Core.API.Data.SupplyShipmentApiImpl).UpdateSupplyShipment(uid, body) }
    quit ..Status(res)
}

/// Puts back the value a supplier call replaced (Packline.Data.DateChange row id), through
/// the same SCO data API, and marks the row undone (who, when); the row stays as the audit.
/// Only the latest change still in force for that record can be undone. done: {object, uid,
/// field, value (as SCO now keeps it, "" for none), was (the date taken back)}.
ClassMethod UndoDate(id As %String, Output done As %DynamicObject) As %Status
{
    set done = ""
    set r = ##class(Packline.Data.DateChange).%OpenId(id, 4)
    quit:'$isobject(r) $$$ERROR($$$GeneralError, "no date change "_id)
    quit:r.undoneAt'="" $$$ERROR($$$GeneralError, "that date was already put back")
    quit:##class(Packline.Data.DateChange).Latest(r.recordUid)'=id $$$ERROR($$$GeneralError, "a later date was given for that order; undo that one first")
    set kind = $select(r.objectName = "PurchaseOrder": "PO", 1: "shipment")
    set sc = ..WriteDate(kind, r.recordUid, r.field, r.oldValue)
    quit:$$$ISERR(sc) sc
    set now = ..Record(kind, r.recordUid).%Get(r.field)
    if $extract(now, 1, 10) '= $extract(r.oldValue, 1, 10) quit $$$ERROR($$$GeneralError, "SCO kept "_$extract(now, 1, 10)_", not the earlier "_$extract(r.oldValue, 1, 10))
    set r.undoneBy = $username, r.undoneAt = $zdatetime($ztimestamp, 3)
    $$$QuitOnError(r.%Save())
    set done = {"object":(r.objectName), "uid":(r.recordUid), "field":(r.field), "value":($extract(now, 1, 10)), "was":(r.newValue)}
    quit $$$OK
}

/// One purchase order (kind "PO") or supply shipment as SCO's data API returns it
/// (GET /purchaseorders/:uid, /supplyshipments/:uid), or an empty object.
ClassMethod Record(kind As %String, uid As %String) As %DynamicObject
{
    set path = "scdata/v1/"_$select(kind = "PO": "purchaseorders/", 1: "supplyshipments/")_$zconvert(uid, "O", "URL")
    if ..Rest("GET", path, , .code, .res) && $isobject(res) && (code < 300) quit res
    do ..InProcess()
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    // This release prints a milestone lookup while it reads: sent to the null device, so it
    // cannot end up in Packline's own answer.
    set io = $io, null = ##class(%Device).GetNullDevice(), res = ""
    open null use null
    try {
        if kind = "PO" { set res = ##class(SC.Core.API.Data.PurchaseOrderApiImpl).GetPurchaseOrderById(uid) }
        else { set res = ##class(SC.Core.API.Data.SupplyShipmentApiImpl).GetSupplyShipmentById(uid) }
    } catch ex { }
    use io close null
    if $isobject($get(ex)) throw ex
    if '$isobject(res) { try { set res = ##class(%DynamicObject).%FromJSON(res) } catch { set res = {} } }
    quit res
}

/// "Order the rest" on the pick plan: a real purchase order in SCO, through SCO's data API
/// (POST /purchaseorders with its one line), Open, placed today, due on the day the chosen
/// supplier's lead time gives (Packline.Board.OrderChoiceJson), at the item's PO unit cost,
/// marked dataSource "Packline" so it can be told apart and cancelled. saved: what SCO now
/// keeps, read back (GET /purchaseorders/:uid): {uid, supplierId, supplier, productId,
/// quantity, value, requestedDeliveryDate, orderStatus}.
ClassMethod CreatePO(item As %String, qty As %Integer, Output saved As %DynamicObject) As %Status
{
    set saved = ""
    set today = ##class(Packline.Today).Date()
    set json = ##class(Packline.Board).OrderChoiceJson(item, today, qty)
    quit:json="" $$$ERROR($$$GeneralError, "no supplier has delivered "_item_" yet")
    set c = ##class(%DynamicObject).%FromJSON(json)
    set uid = "PL-"_$zconvert($system.Util.CreateGUID(), "L")
    set line = {"uid":(uid_"-10"), "lineNumber":"10", "purchaseOrderId":(uid), "productId":(item), "unitOfMeasure":"Each",
                "status":"Active", "requestedDeliveryDate":(c.arrives_"T00:00:00Z"), "shipToLocationId":"LOC-WARE-001"}
    do line.%Set("quantity", +qty, "number"), line.%Set("value", +c.value, "number")
    set body = {"uid":(uid), "orderStatus":"Open", "supplierId":(c.supplierId), "orderPlacedDate":(today_"T00:00:00Z"),
                "requestedDeliveryDate":(c.arrives_"T00:00:00Z"), "shipToLocationId":"LOC-WARE-001", "orderCurrency":"USD",
                "dataSource":"Packline", "lineItems":[(line)]}
    do body.%Set("orderValue", +c.value, "number")
    if ..Rest("POST", "scdata/v1/purchaseorders", body, .code, .res) {
        set sc = ..RestStatus(code, res)
    } else {
        do ..InProcess()
        new %request, %response
        set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
        // This release prints a milestone lookup while it creates a PO: sent to the null device,
        // so it cannot end up in Packline's own answer.
        set io = $io, null = ##class(%Device).GetNullDevice(), res = ""
        open null use null
        try { set res = ##class(SC.Core.API.Data.PurchaseOrderApiImpl).CreatePurchaseOrder(body) } catch ex { }
        use io close null
        if $isobject($get(ex)) throw ex
        set sc = ..Status(res)
    }
    quit:$$$ISERR(sc) sc
    // SCO keeps a PO's lines as rows of their own: read back, and added when the PO came without.
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = :uid)
    if '+$get(n) {
        if ..Rest("POST", "scdata/v1/purchaseorderlines", line, .code, .res) { set sc = ..RestStatus(code, res) }
        else {
            new %request, %response
            set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
            set sc = ..Status(##class(SC.Core.API.Data.PurchaseOrderLineApiImpl).CreatePurchaseOrderLine(line))
        }
        quit:$$$ISERR(sc) sc
    }
    set po = ..Record("PO", uid)
    quit:po.uid'=uid $$$ERROR($$$GeneralError, "SCO did not keep the purchase order "_uid)
    set saved = {"uid":(uid), "supplierId":(po.supplierId), "supplier":(c.supplier), "productId":(item),
                 "quantity":(+qty), "value":(+po.orderValue), "requestedDeliveryDate":($extract(po.requestedDeliveryDate, 1, 10)),
                 "orderStatus":(po.orderStatus), "leadDays":(c.leadDays), "onTimePct":(c.onTimePct),
                 "api":("/api/SC/scdata/v1/purchaseorders/"_uid)}
    quit $$$OK
}

/// Cancels a purchase order Packline placed (dataSource "Packline"): its line and the order are
/// deleted through SCO's data API (DELETE /purchaseorderlines/:uid, /purchaseorders/:uid).
/// Orders from anywhere else are refused.
ClassMethod CancelPO(uid As %String) As %Status
{
    &sql(SELECT dataSource INTO :src FROM SC_Data.PurchaseOrder WHERE uid = :uid)
    quit:SQLCODE $$$ERROR($$$GeneralError, "no purchase order "_uid)
    quit:src'="Packline" $$$ERROR($$$GeneralError, "purchase order "_uid_" was not placed in Packline")
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = ?", uid), sc = $$$OK
    while rs.%Next() && $$$ISOK(sc) {
        if ..Rest("DELETE", "scdata/v1/purchaseorderlines/"_$zconvert(rs.uid, "O", "URL"), , .code, .res) { set sc = ..RestStatus(code, res) continue }
        new %request, %response
        set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
        set sc = ..Status(##class(SC.Core.API.Data.PurchaseOrderLineApiImpl).DeletePurchaseOrderLine(rs.uid))
    }
    quit:$$$ISERR(sc) sc
    if ..Rest("DELETE", "scdata/v1/purchaseorders/"_$zconvert(uid, "O", "URL"), , .code, .res) quit ..RestStatus(code, res)
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    quit ..Status(##class(SC.Core.API.Data.PurchaseOrderApiImpl).DeletePurchaseOrder(uid))
}

/// Opens a closed issue again (a "Done" pressed by mistake).
ClassMethod ReopenIssue(uid As %String) As %Status
{
    quit ..UpdateIssue(uid, {"status":"open", "resolutionNote":"", "resolutionType":"", "resolutionUser":"", "closeTime":""})
}

ClassMethod RestStatus(code As %Integer, res) As %Status [ Private ]
{
    if code >= 400 quit $$$ERROR($$$GeneralError, "SCO answered "_code_": "_..Reason(res))
    if $isobject(res) && res.%IsA("%DynamicObject") && (res.Status = "Error") quit $$$ERROR($$$GeneralError, "SCO: "_res.Message)
    quit $$$OK
}

ClassMethod Status(res) As %Status [ Private ]
{
    if $isobject(%response) && (+%response.Status >= 400) {
        quit $$$ERROR($$$GeneralError, "SCO answered "_+%response.Status_": "_..Reason($get(res)))
    }
    if $isobject(res) && res.%IsA("%DynamicObject") && (res.Status = "Error") {
        quit $$$ERROR($$$GeneralError, "SCO: "_res.Message)
    }
    quit $$$OK
}

/// SCO's reason in one line, from its error answer ({"summary"}, {"errors": [{"error"}]} or
/// {"Message"}), not the raw JSON.
ClassMethod Reason(res) As %String
{
    if $isobject(res) && res.%IsA("%DynamicObject") {
        set t = res.summary
        if (t = "") && $isobject(res.errors) && res.errors.%Size() set t = res.errors.%Get(0).error
        if t = "" set t = res.Message
        if t = "" set t = res.%ToJSON()
    } elseif $isobject(res) {
        set t = res.%ToJSON()
    } else {
        set t = res
    }
    set t = $zstrip(t, "<>W")
    // "ERROR #8730: Requested resource not available." reads as its words alone.
    if t ? 1"ERROR #"1.N1": ".E set t = $piece(t, ": ", 2, *)
    quit $extract($zstrip(t, ">", "."), 1, 300)
}

}

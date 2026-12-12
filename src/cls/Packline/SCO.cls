/// Packline's calls into SCO's own API implementation classes, the code behind
/// /api/SC/scdata/v1/issues and /api/SC/scbi/v1 (closeissue, kpi/values). Calling them
/// in-process keeps SCO's checks and side effects (status, close time, resolution type)
/// and needs no second login. They read %request and set %response, so each call gets
/// its own pair and leaves the caller's untouched.
Class Packline.SCO
{

/// The value SCO's Business KPI API reports for one KPI (GET /kpi/values/:name).
/// On this release that code also prints its request object; the print goes to the null
/// device here, so it cannot end up in Packline's own answer.
ClassMethod KpiValue(name As %String) As %DynamicAbstractObject
{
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
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set def = ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiDefinition(name)
    quit $select($isobject(def): def, 1: ##class(%DynamicObject).%FromJSON(def))
}

/// The seven KPIs Packline posts, as SCO reports them:
/// [{"name", "label", "value", "raw", "base", "watching", "warning"}].
ClassMethod Kpis() As %DynamicArray
{
    new %request, %response
    set out = []
    for name = "SupplierOnTimeRate", "LateSupplierDeliveries", "StockExpiringRate", "LateStoreOrders", "RevenueByBasket", "WarehouseHumidityHigh", "OutdoorHumidityHigh" {
        set row = {"name":(name)}
        try {
            set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
            set def = ..KpiDefinition(name)
            set row.label = def.label, row.watching = def.watchingThreshold, row.warning = def.warningThreshold
            set row.valueType = def.deepseeKpiSpec.valueType
            set v = ..KpiValue(name).values.%Get(0)
            set row.value = v.value
            if $isobject(v.details) set row.raw = v.details.rawValue, row.base = v.details.baseValue
        } catch ex {
            set row.error = ex.DisplayString()
        }
        do out.%Push(row)
    }
    quit out
}

/// Delivered and on-time shipments per supplier, worked out as SCO's SupplierOnTimeRate
/// KPI works out its value (see KpiBreakdown): {"Prairie Crunch Snacks": {"delivered": 267,
/// "onTime": 159}, ...}. The screens show these, so the supplier table, the calls and the
/// KPI are one number.
ClassMethod SupplierOnTime() As %DynamicObject
{
    set out = {}, all = ..KpiBreakdown("SupplierOnTimeRate", "supplier")
    set it = all.%GetIterator()
    while it.%GetNext(.name, .row) { do out.%Set(name, {"delivered":(row.base), "onTime":(row.value)}) }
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
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.IssueApiImpl).CreateIssue(body)
    quit ..Status(res)
}

/// POST /closeissue/:uid {"comment"} through SCO: status closed, resolution type manual,
/// the comment as resolution note.
ClassMethod CloseIssue(uid As %String, note As %String) As %Status
{
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.KPI.IssueApiImpl).CloseIssue(uid, {"comment":(note)}, .code)
    if $get(code) >= 400 quit $$$ERROR($$$GeneralError, "SCO did not close "_uid_": "_$select($isobject(res):res.%ToJSON(), 1:code))
    quit $$$OK
}

/// PATCH /issues/:uid through SCO.
ClassMethod UpdateIssue(uid As %String, body As %DynamicObject) As %Status
{
    new %request, %response
    set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
    set res = ##class(SC.Core.API.Data.IssueApiImpl).UpdateIssue(uid, body)
    quit ..Status(res)
}

/// Opens a closed issue again (a "Done" pressed by mistake).
ClassMethod ReopenIssue(uid As %String) As %Status
{
    quit ..UpdateIssue(uid, {"status":"open", "resolutionNote":"", "resolutionType":"", "resolutionUser":"", "closeTime":""})
}

ClassMethod Status(res) As %Status [ Private ]
{
    if $isobject(%response) && (+%response.Status >= 400) {
        quit $$$ERROR($$$GeneralError, "SCO answered "_%response.Status_": "_$select($isobject(res):res.%ToJSON(), 1:$get(res)))
    }
    if $isobject(res) && res.%IsA("%DynamicObject") && (res.Status = "Error") {
        quit $$$ERROR($$$GeneralError, "SCO: "_res.Message)
    }
    quit $$$OK
}

}

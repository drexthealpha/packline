/// Task 4: the numbers Sam reads first, as one IRIS BI KPI (one row, one column each),
/// for the "Packline/Warehouse" dashboard. Values come from Packline.Board, so the
/// dashboard and the Packline screen always agree.
Class Packline.KPI.Warehouse Extends %DeepSee.KPI
{

XData KPI [ XMLNamespace = "http://www.intersystems.com/deepsee/kpi" ]
{
<kpi xmlns="http://www.intersystems.com/deepsee/kpi" name="Packline/Warehouse" sourceType="manual" caption="Warehouse today">
<property name="UnitsLate" displayName="Units that can't reach stores in time" format="#,#"/>
<property name="MarkDownWeek" displayName="Of those, to mark down this week" format="#,#"/>
<property name="PctExpiring" displayName="% stock that can't reach stores in time" format="#.#"/>
<property name="PctExpired" displayName="% stock expired" format="#.#"/>
<property name="LateStoreOrders" displayName="Late store orders" format="#"/>
<property name="PartsShort" displayName="Parts short this week" format="#"/>
<property name="WorstOTIF" displayName="Worst on time in full so far %" format="#.#"/>
<property name="WorstSupplier" displayName="Worst on time so far"/>
<property name="CallFirst" displayName="Call first"/>
<property name="Revenue" displayName="Revenue booked" format="$#,#"/>
<property name="RevenueShipped" displayName="Revenue shipped" format="$#,#"/>
</kpi>
}

Method %OnLoadKPI() As %Status
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json(##class(Packline.Today).Date()))
    set ..%seriesCount = 1, ..%seriesNames(1) = b.asof
    // The mark-down card's two numbers, in its words: the units that can't reach stores in
    // time (KPI StockExpiringRate), and those of them that expire this week (7 days or fewer).
    set ..%data(1, "UnitsLate") = b.expiring.unitsExpiring
    set w = $select($isobject(b.expiring.summary) && $isobject(b.expiring.summary.weeks) && b.expiring.summary.weeks.%Size(): b.expiring.summary.weeks.%Get(0), 1: "")
    set ..%data(1, "MarkDownWeek") = $select($isobject(w) && (w.days = "1-7"): w.units, 1: 0)
    set ..%data(1, "PctExpiring") = b.expiring.pctExpiring
    set ..%data(1, "PctExpired") = b.expiring.pctExpired
    set ..%data(1, "LateStoreOrders") = b.lateSalesOrders.count
    set ..%data(1, "PartsShort") = b.week.short.%Size()
    // The board lists the suppliers worst on time first: the tile names the supplier too.
    set ..%data(1, "WorstOTIF") = $select(b.suppliers.%Size():b.suppliers.%Get(0).otifPct, 1:"")
    set ..%data(1, "WorstSupplier") = $select(b.suppliers.%Size():b.suppliers.%Get(0).name, 1:"")
    // Whom the plan calls first (rank 1 on its call list): a supplier holding an overdue
    // shipment of a short item comes before the worst on time, so the two can differ.
    set ..%data(1, "CallFirst") = ""
    set it = b.suppliers.%GetIterator()
    while it.%GetNext(, .s) { if s.callRank = 1 set ..%data(1, "CallFirst") = s.name quit }
    set ..%data(1, "Revenue") = b.revenue.total
    set ..%data(1, "RevenueShipped") = b.revenue.shipped
    quit $$$OK
}

}

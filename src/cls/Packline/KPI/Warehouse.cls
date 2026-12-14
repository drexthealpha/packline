/// Task 4: the numbers Sam reads first, as one IRIS BI KPI (one row, one column each),
/// for the "Packline/Warehouse" dashboard. Values come from Packline.Board, so the
/// dashboard and the Packline screen always agree.
Class Packline.KPI.Warehouse Extends %DeepSee.KPI
{

XData KPI [ XMLNamespace = "http://www.intersystems.com/deepsee/kpi" ]
{
<kpi xmlns="http://www.intersystems.com/deepsee/kpi" name="Packline/Warehouse" sourceType="manual" caption="Warehouse today">
<property name="PctExpiring" displayName="% stock too late for stores" format="#.#"/>
<property name="PctExpired" displayName="% stock expired" format="#.#"/>
<property name="LateStoreOrders" displayName="Late store orders" format="#"/>
<property name="PartsShort" displayName="Parts short this week" format="#"/>
<property name="WorstOnTime" displayName="Worst supplier on time %" format="#.#"/>
<property name="Revenue" displayName="Revenue booked" format="$#,#"/>
<property name="RevenueShipped" displayName="Revenue shipped" format="$#,#"/>
</kpi>
}

Method %OnLoadKPI() As %Status
{
    set b = ##class(%DynamicObject).%FromJSON(##class(Packline.Board).Json($get(^Packline("AsOf"), "2026-12-11")))
    set ..%seriesCount = 1, ..%seriesNames(1) = b.asof
    set ..%data(1, "PctExpiring") = b.expiring.pctExpiring
    set ..%data(1, "PctExpired") = b.expiring.pctExpired
    set ..%data(1, "LateStoreOrders") = b.lateSalesOrders.count
    set ..%data(1, "PartsShort") = b.week.short.%Size()
    set ..%data(1, "WorstOnTime") = $select(b.suppliers.%Size():b.suppliers.%Get(0).onTimePct, 1:"")
    set ..%data(1, "Revenue") = b.revenue.total
    set ..%data(1, "RevenueShipped") = b.revenue.shipped
    quit $$$OK
}

}

/// Task 4: revenue booked per gift basket, straight from SC_Data in SQL.
Class Packline.KPI.Revenue Extends %DeepSee.KPI
{

XData KPI [ XMLNamespace = "http://www.intersystems.com/deepsee/kpi" ]
{
<kpi xmlns="http://www.intersystems.com/deepsee/kpi" name="Packline/Revenue" sourceType="sql" caption="Revenue booked by basket"
 sql="SELECT p.name AS Basket, SUM(l.value) AS Revenue, SUM(l.quantity) AS Units FROM SC_Data.SalesOrderLine l JOIN SC_Data.Product p ON p.uid = l.productId GROUP BY p.name ORDER BY 2 DESC">
<property name="Revenue" columnNo="2" format="$#,#"/>
<property name="Units" columnNo="3" format="#"/>
</kpi>
}

}

/// Loads the remapped contest CSV files (src/python/packline/remap.py) into the
/// SC_Data tables that ship with Supply Chain Orchestrator.
/// Each header is checked against INFORMATION_SCHEMA first; a header the installed
/// table does not have is reported and left out, not guessed at.
Class Packline.Loader
{

/// File order: parents before children, so foreign keys resolve.
Parameter FILES = "locations:Location,carriers:Carrier,suppliers:Supplier,customers:Customer,products:Product,BOM:BOM,inventoryThresholds:InventoryThreshold,productInventory:ProductInventory,demandPlan:DemandPlan,purchaseOrders:PurchaseOrder,purchaseOrderLines:PurchaseOrderLine,supplyShipments:SupplyShipment,supplyShipmentLines:SupplyShipmentLine,salesOrders:SalesOrder,salesOrderLines:SalesOrderLine,salesShipments:SalesShipment,salesShipmentLines:SalesShipmentLine";

/// dir: folder with the remapped files. A table that already has rows is skipped
/// unless force=1, so running setup twice does not double the data.
ClassMethod LoadDir(dir As %String, force As %Boolean = 0) As %Status
{
    set sc = $$$OK
    set dir = ##class(%File).NormalizeDirectory(dir)
    for i=1:1:$length(..#FILES, ",") {
        set pair = $piece(..#FILES, ",", i)
        set file = dir_$piece(pair, ":", 1)_".csv", table = $piece(pair, ":", 2)
        set sc1 = ..LoadFile(file, table, force)
        if $$$ISERR(sc1) {
            write "  ", table, ": ", $system.Status.GetErrorText(sc1), !
            set sc = $$$ADDSC(sc, sc1)
        }
    }
    quit sc
}

ClassMethod LoadFile(file As %String, table As %String, force As %Boolean = 0) As %Status
{
    if '##class(%File).Exists(file) quit $$$ERROR($$$GeneralError, "missing "_file)
    set before = ..Count(table)
    if before > 0, 'force {
        write "  SC_Data.", table, ": ", before, " rows already, skipped", !
        quit $$$OK
    }
    // Header row -> which columns the table has
    set stream = ##class(%Stream.FileCharacter).%New()
    set stream.TranslateTable = "UTF8"
    $$$QuitOnError(stream.LinkToFile(file))
    set header = $zstrip(stream.ReadLine(), "<>W", $char(13,10,65279))
    set cols = "", vals = "", fileCols = "", unmatched = ""
    for j=1:1:$length(header, ",") {
        set h = $piece(header, ",", j)
        set fileCols = fileCols_$listbuild("f"_j_" VARCHAR(4000)")
        set real = ..ColumnName(table, h)
        if real = "" { set unmatched = unmatched_$listbuild(h) continue }
        set cols = cols_$listbuild(real), vals = vals_$listbuild("f"_j)
    }
    // COLUMNS names every field of the file; VALUES picks the ones the table takes.
    // %NOJOURN: the SC database is not journaled (setup.sh) and a failed load is re-run, so
    // the load's transactions stay out of the journal too (keeps the peak disk use down).
    set sql = "LOAD %NOJOURN DATA FROM FILE '"_file_"' COLUMNS ("_$listtostring(fileCols, ",")_")"
        _" INTO SC_Data."_table_" ("_$listtostring(cols, ",")_") VALUES ("_$listtostring(vals, ",")_")"
        _" USING {""from"":{""file"":{""header"":true}}}"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
    if rs.%SQLCODE < 0 quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    set after = ..Count(table)
    write "  SC_Data.", table, ": +", after - before, " rows"
    if unmatched '= "" write " (left out, no such column: ", $listtostring(unmatched, ", "), ")"
    write !
    quit $$$OK
}

/// The column as IRIS spells it, or "" when SC_Data.<table> has no such column.
ClassMethod ColumnName(table As %String, header As %String) As %String
{
    set name = ""
    &sql(SELECT TOP 1 COLUMN_NAME INTO :name FROM INFORMATION_SCHEMA.COLUMNS
         WHERE TABLE_SCHEMA = 'SC_Data' AND UPPER(TABLE_NAME) = UPPER(:table)
           AND UPPER(COLUMN_NAME) = UPPER(:header))
    quit $select(SQLCODE=0:name, 1:"")
}

ClassMethod Count(table As %String) As %Integer
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data."_table)
    quit $select(rs.%Next():rs.n, 1:-1)
}

}

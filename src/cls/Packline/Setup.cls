/// Installs Packline into the SCO namespace. Called by setup.sh.
Class Packline.Setup
{

/// dataDir: remapped CSV folder. appDir: the repository root as mounted in the container.
ClassMethod Run(dataDir As %String, appDir As %String) As %Status
{
    set ns = $namespace
    set appDir = ##class(%File).NormalizeDirectory(appDir)
    set ^Packline("WebDir") = ##class(%File).NormalizeDirectory(appDir_"src/web")
    set:$get(^Packline("AsOf"))="" ^Packline("AsOf") = "2026-12-11"
    write "Loading the contest data into SC_Data", !
    if $$$ISERR(##class(Packline.Loader).LoadDir(dataDir)) write "  some files did not load, see above", !
    $$$QuitOnError(..WebApps(ns))
    for cube = "PacklineSupplierDelivery", "PacklineStock", "PacklineStoreOrders", "PacklineRevenue" {
        write "Building cube ", cube, !
        $$$QuitOnError(##class(%DeepSee.Utils).%BuildCube(cube, 0, 0))
    }
    do ..Weather()
    write "Building cube PacklineHumidity", !
    $$$QuitOnError(##class(%DeepSee.Utils).%BuildCube("PacklineHumidity", 0, 0))
    write "Raising pack-first issues for lots at their alert date", !
    set sc = ##class(Packline.Lots).RaiseAlertIssues(, .lots)
    if $$$ISERR(sc) write "  could not raise them: ", $system.Status.GetErrorText(sc), !
    if $$$ISOK(sc) write "  ", lots, " issue(s) raised", !
    write "Raising one SCO issue per ""Do first"" line, with owner and next step", !
    set sc = ##class(Packline.Actions).Raise(, .lines)
    if $$$ISERR(sc) write "  could not raise them: ", $system.Status.GetErrorText(sc), !
    if $$$ISOK(sc) write "  ", lines, " issue(s) raised", !
    write "Importing the IRIS BI dashboard Packline/Warehouse", !
    $$$QuitOnError($system.OBJ.LoadDir(appDir_"src/dfi", "ck", , 1))
    write "Adding the hourly service to the running production", !
    quit ..AddService("Packline.HumidityService", 3600)
}

/// Fetches the forecast inside IRIS and raises damp-air issues. On failure it prints a
/// line starting "WEATHER FAILED:", which setup.sh looks for to switch to the recorded mock.
ClassMethod Weather() As %Status
{
    write "Fetching the forecast from ", $select($get(^Packline("WeatherBase"))="": "api.weather.gov", 1: ^Packline("WeatherBase")), !
    set sc = ##class(Packline.Humidity).Check(.raised, .changes)
    &sql(SELECT COUNT(*) INTO :n FROM Packline.HumidityReading)
    if $$$ISOK(sc) && '+$get(n) set sc = $$$ERROR($$$GeneralError, "no readings stored")
    if $$$ISERR(sc) {
        write "WEATHER FAILED: ", $system.Status.GetErrorText(sc), !
    } else {
        write "  ", n, " hourly readings; ", raised, " damp-air issue(s) raised", !
        if $isobject($get(changes)) && $isobject(changes.outdoor) write "  ", +changes.outdoor.raised, " outdoor-humidity watch issue(s) raised (low severity; ^Packline(""OutdoorIssue"")=0 turns them off)", !
    }
    quit sc
}

/// /packline for the API and screen; IRIS BI switched on for the namespace's own web
/// application, which the SCO image ships with BI off (its pages answer 403 otherwise).
ClassMethod WebApps(ns As %String) As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set props("DispatchClass") = "Packline.API"
    set props("NameSpace") = ns
    set props("AutheEnabled") = 96          // password, or none: Packline.API then asks for one
    set props("MatchRoles") = ":%All"
    set props("Recurse") = 1
    set props("Description") = "Packline REST API and screen"
    if ##class(Security.Applications).Exists("/packline") {
        $$$QuitOnError(##class(Security.Applications).Modify("/packline", .props))
    } else {
        $$$QuitOnError(##class(Security.Applications).Create("/packline", .props))
    }
    set app = "/csp/"_$zconvert(ns, "L")
    if ##class(Security.Applications).Exists(app) {
        kill props
        set props("DeepSeeEnabled") = 1
        $$$QuitOnError(##class(Security.Applications).Modify(app, .props))
    }
    quit $$$OK
}

/// Adds a business service to the active production through the Ens.Config object API
/// and applies it with UpdateProduction; a second production would stop SCO's own one.
ClassMethod AddService(className As %String, interval As %Integer) As %Status
{
    set prodName = ##class(Ens.Director).GetActiveProductionName()
    if prodName = "" quit $$$ERROR($$$GeneralError, "no production is running in "_$namespace)
    set prod = ##class(Ens.Config.Production).%OpenId(prodName)
    if '$isobject(prod) quit $$$ERROR($$$GeneralError, "cannot open production "_prodName)
    for i=1:1:prod.Items.Count() {
        if prod.Items.GetAt(i).Name = className quit
    }
    if (prod.Items.Count() > 0) && (prod.Items.GetAt(i).Name = className) quit $$$OK
    set item = ##class(Ens.Config.Item).%New()
    set item.Name = className, item.ClassName = className, item.Enabled = 1, item.PoolSize = 1
    set setting = ##class(Ens.Config.Setting).%New()
    set setting.Name = "CallInterval", setting.Target = "Adapter", setting.Value = interval
    do item.Settings.Insert(setting)
    do prod.Items.Insert(item)
    $$$QuitOnError(prod.%Save())
    quit ##class(Ens.Director).UpdateProduction()
}

}

/// Installs Packline into the SCO namespace. Called by setup.sh, and by IPM (module.xml).
Class Packline.Setup
{

/// The IPM install (module.xml, Activate phase): everything setup.sh does inside IRIS.
/// root: the module folder (the repository; /opt/packline in docker compose). The contest
/// CSV files are read from data/dataset when the host has them there; else Fetch downloads
/// them inside IRIS and checks them against scripts/dataset.sha256, so no host step is needed.
ClassMethod Ipm(root As %String) As %Status
{
    // IPM runs this inside its own transaction and commits it after; some steps below
    // (SCO's production and KPI code) end open transactions anyway. Commit it first, so the
    // data load runs outside it, unjournaled as with ./setup.sh, then give IPM back its level.
    set tl = $tlevel
    while $tlevel { tcommit }
    set sc = ..IpmSteps(root)
    do ..ReleaseScoTasks()
    while $tlevel < tl { tstart }
    quit sc
}

ClassMethod IpmSteps(root As %String) As %Status [ Private ]
{
    set root = ##class(%File).NormalizeDirectory(root)
    set csv = root_"data/dataset/"
    if '##class(%File).Exists(csv_"salesOrders.csv") {
        // No dataset on the host: download it here (the module folder may be read-only).
        set csv = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"packline-dataset")
        write "Contest dataset: not in the module folder, downloading it into ", csv, !
        $$$QuitOnError(..Fetch(csv, root_"scripts/dataset.sha256"))
    }
    // Embedded Python imports the rules as the package packline from mgr/python (docker
    // compose mounts it there; elsewhere it is copied from the module).
    set py = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"python/packline")
    if '##class(%File).Exists(py_"__init__.py") {
        do ##class(%File).CreateDirectoryChain(py)
        if '##class(%File).CopyDir(root_"src/python/packline", py, 1) quit $$$ERROR($$$GeneralError, "could not copy the Python package to "_py)
    }
    set data = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"packline-data")
    write "Renaming the CSV headers to SC_Data column names", !
    $$$QuitOnError(..Remap(csv, data))
    $$$QuitOnError(..Run(data, root))
    // A dataset this install downloaded itself is loaded now: deleted (a rerun fetches it again).
    if csv [ "packline-dataset" do ##class(%File).RemoveDirectoryTree(csv)
    $$$QuitOnError(..Kpis(root_"kpi/"))
    write "Issues SCO raises from its KPIs", !
    $$$QuitOnError(##class(Packline.LotIssues).RunKpiTask())
    quit ..WordLotIssues()
}

/// The contest dataset, pinned to the commit the task was published at (as setup.sh).
Parameter DATAURL = "/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset/";

/// Downloads each file named in shaFile (lines "sha256  name", scripts/dataset.sha256) into
/// dir, unless a file there already has the right checksum, and checks every download
/// against its sha256; a mismatch stops the install.
ClassMethod Fetch(dir As %String, shaFile As %String) As %Status
{
    do ##class(%File).CreateDirectoryChain(dir)
    set list = ##class(%Stream.FileCharacter).%New()
    $$$QuitOnError(list.LinkToFile(shaFile))
    set n = 0, sc = $$$OK
    while 'list.AtEnd {
        set line = $zstrip(list.ReadLine(), "<>W")
        continue:line=""
        set want = $piece(line, " "), name = $piece(line, " ", *), path = dir_name
        if ..Sha256(path) = want { set n = n + 1 continue }
        set r = ##class(%Net.HttpRequest).%New(), r.Server = "raw.githubusercontent.com", r.Https = 1
        set r.SSLConfiguration = "ISC.FeatureTracker.SSL.Config"
        set sc = r.Get(..#DATAURL_name)
        if $$$ISOK(sc) && (r.HttpResponse.StatusCode '= 200) set sc = $$$ERROR($$$GeneralError, "HTTP "_r.HttpResponse.StatusCode)
        quit:$$$ISERR(sc)
        set f = ##class(%Stream.FileBinary).%New()
        set sc = f.LinkToFile(path)
        set:$$$ISOK(sc) sc = f.CopyFromAndSave(r.HttpResponse.Data)
        quit:$$$ISERR(sc)
        if ..Sha256(path) '= want { set sc = $$$ERROR($$$GeneralError, "checksum mismatch for "_name) quit }
        set n = n + 1
    }
    if $$$ISERR(sc) quit $$$ERROR($$$GeneralError, "contest dataset: "_$system.Status.GetErrorText(sc)_" (check the internet connection, or run ./setup.sh --data-only on the host)")
    write "  ", n, " files in ", dir, ", checksums match", !
    quit $$$OK
}

/// The file's sha256 in lower-case hex, or "" when there is no such file.
ClassMethod Sha256(path As %String) As %String
{
    quit:'##class(%File).Exists(path) ""
    set f = ##class(%Stream.FileBinary).%New()
    quit:$$$ISERR(f.LinkToFile(path)) ""
    quit $zconvert(##class(%xsd.hexBinary).LogicalToXSD($system.Encryption.SHAHashStream(256, f)), "L")
}

/// After SCO's KPI task raised its lot issues: each gets its own words (Packline.LotIssues),
/// and the counts are printed.
ClassMethod WordLotIssues() As %Status
{
    // The damp-air issue's words and SOP first: SCO's issue-analysis queue takes the SOPs in turn.
    set sc2 = $$$OK
    try { do ##class(Packline.Humidity).WordIssues() } catch ex { set sc2 = ex.AsStatus() }
    // (The hourly service, started a moment earlier, may have worded some of them already.)
    set sc = ##class(Packline.LotIssues).Describe()
    set all = 0, worded = 0
    for kpi = "StockExpiringRate", "StockPackFirst" {
        &sql(SELECT COUNT(*), SUM(CASE WHEN issueData LIKE '%"wordedBy"%' THEN 1 ELSE 0 END), SUM(CASE WHEN severity = 1 THEN 1 ELSE 0 END)
             INTO :open, :done, :high
             FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = :kpi AND status <> 'closed')
        set all = all + $get(open), worded = worded + $get(done)
        write "  ", kpi, ": ", +$get(open), " open issue(s), one per lot", $select(kpi = "StockPackFirst": " to pick first (low severity)", 1: " that can't reach stores in time; "_(+$get(high))_" high severity (7 days or fewer left: mark down this week), the rest low"), !
    }
    write "  ", worded, " of these ", all, " say their own item, units, expiry and next step", !
    // Each lot issue and each late-supplier issue has its SOP queued in SCO (Describe started them).
    set p1 = ##class(Packline.Workflow).#LOTPROCESS, p2 = ##class(Packline.Workflow).#SUPPLIERPROCESS
    &sql(SELECT COUNT(DISTINCT issueId) INTO :sops FROM SC_Core_Data_Internal.IssueAnalysis WHERE processName IN (:p1, :p2))
    write "  ", +$get(sops), " lot and late-supplier issues have their SOP in SCO's issue analysis (options to respond)", !
    // The damp-air and supplier SOPs end waiting for Sam's choice: SCO's own task
    // CheckIssueAnalysisStatus links each run to its workflow task (the analysis's workflowId;
    // the issue's status becomes "workflow"). SCO runs it each minute, but its scheduled tasks
    // are held during setup, so setup runs it itself until every run is linked: the install is
    // settled when setup ends.
    set p3 = ##class(Packline.Workflow).#PROCESS, end = $zh + 240, left = 0
    for {
        &sql(SELECT COUNT(*) INTO :left FROM SC_Core_Data_Internal.IssueAnalysis WHERE processName IN (:p2, :p3) AND status IN ('created', 'in progress', 'running custom bp'))
        quit:('+$get(left))||($zh > end)
        hang 3
        set t = ##class(SC.Core.Tasks.CheckIssueAnalysisStatus).%New()
        try { do t.OnTask() } catch { }
    }
    &sql(SELECT COUNT(*) INTO :waiting FROM SC_Core_Data_Internal.IssueAnalysis WHERE processName IN (:p2, :p3) AND status = 'workflow')
    write "  ", +$get(waiting), " damp-air and supplier issues wait for Sam's choice (an IRIS Workflow task each, linked by SCO)", $select(+$get(left): "; "_left_" still being linked", 1: ""), !
    // Every lot in a KPI's band has its issue (open, or closed by Sam): else the install is wrong.
    for kpi = "StockExpiringRate:TooLate", "StockPackFirst:PackFirst" {
        set n = ##class(Packline.LotIssues).Missing($piece(kpi, ":"), $piece(kpi, ":", 2))
        if n {
            write "ISSUES WRONG: ", n, " lot(s) in ", $piece(kpi, ":"), " have no open issue", !
            set sc = $$$ERROR($$$GeneralError, n_" lot(s) in "_$piece(kpi, ":")_" have no open issue")
        }
    }
    // The damp-air issues SCO's WarehouseHumidityHigh raised (worded above, with their SOP).
    set kpi = ##class(Packline.Humidity).#KPI
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = :kpi AND status <> 'closed')
    write "  WarehouseHumidityHigh: ", +$get(n), " open issue(s), one per damp spell (forecast, or readings sent to /zones/readings)", !
    // Each rests on a forecast hour or a sensor's reading.
    &sql(SELECT COUNT(*) INTO :bad FROM SC_Data.Issue i WHERE i.triggerType = 'KPI' AND i.triggerObjectId = :kpi AND i.status <> 'closed'
         AND NOT EXISTS (SELECT 1 FROM SC_Data.InsideHumidity h WHERE h.uid = i.impactedObjectId AND h.source IN ('estimate', 'sensor')))
    if +$get(bad) {
        write "ISSUES WRONG: ", bad, " damp-air issue(s) rest on no forecast hour or sensor reading", !
        set sc2 = $$$ERROR($$$GeneralError, bad_" damp-air issue(s) rest on no forecast hour or sensor reading")
    }
    quit $select($$$ISERR(sc): sc, 1: sc2)
}

ClassMethod Remap(src As %String, dst As %String) As %Status [ Language = python ]
{
    import iris
    from packline import remap
    try:
        done = remap.remap_dir(src, dst)
    except Exception as exc:
        return iris.system.Status.Error(5001, "remap: " + str(exc))
    print(f"  {len(done)} files")
    return 1
}

/// Posts each Business KPI in kpiDir (kpi/*.json) to SCO, or updates it when SCO has it.
ClassMethod Kpis(kpiDir As %String) As %Status
{
    write "Business KPIs", !
    set rs = ##class(%File).FileSetFunc(kpiDir, "*.json"), sc = $$$OK
    while rs.%Next() {
        set stream = ##class(%Stream.FileCharacter).%New()
        set sc = stream.LinkToFile(rs.Name)
        quit:$$$ISERR(sc)
        set def = ##class(%DynamicObject).%FromJSON(stream)
        set sc = ##class(Packline.SCO).PutKpi(def, .how)
        write "  ", def.name, ": ", $select($$$ISOK(sc): how, 1: $system.Status.GetErrorText(sc)), !
        if $$$ISERR(sc) quit
    }
    // Earlier releases posted LateSupplierDeliveries (counting shipments); LatePOLines counts
    // PO lines, as OTIF does, and takes its place.
    set old = ##class(Packline.SCO).KpiDefinition("LateSupplierDeliveries")
    if $$$ISOK(sc) && $isobject(old) && (old.name = "LateSupplierDeliveries") {
        new %request, %response
        set %request = ##class(%CSP.Request).%New(), %response = ##class(%CSP.Response).%New()
        do ##class(SC.Core.API.KPI.KpiApiImpl).DeleteKpiDefinition("LateSupplierDeliveries")
        write "  LateSupplierDeliveries: removed (LatePOLines counts PO lines, as OTIF does)", !
    }
    quit sc
}

/// dataDir: remapped CSV folder. appDir: the repository root as mounted in the container.
ClassMethod Run(dataDir As %String, appDir As %String) As %Status
{
    set ns = $namespace
    set appDir = ##class(%File).NormalizeDirectory(appDir)
    set ^Packline("WebDir") = ##class(%File).NormalizeDirectory(appDir_"src/web")
    set:$get(^Packline("AsOf"))="" ^Packline("AsOf") = "2026-12-11"
    // SCO's own run of its KPI task waits until the install is over (setup.sh, or Ipm, ends it).
    $$$QuitOnError(..HoldScoTasks())
    // With --ipm, the compile ran inside IPM's transaction (some 20 MB of journal): a new file first.
    do ..NewJournal()
    write "Loading the contest data into SC_Data", !
    if $$$ISERR(##class(Packline.Loader).LoadDir(dataDir)) write "  some files did not load, see above", !
    // The renamed CSV copies were for this load only: gone at once, not left until the end
    // (a rerun makes them again from the dataset).
    if dataDir [ "/packline-data" {
        if ##class(%File).RemoveDirectoryTree(dataDir) write "  the renamed CSV copies are deleted, now that they are loaded", !
    }
    // SCO's own cubes take in the new rows now, as its minute task would at some point during
    // the steps below (some 25 MB of journal); then a new journal file, so IRIS compresses it.
    write "SCO's cubes take in the data", !
    set sc = ##class(SC.Core.Tasks.SynchCube).%New().OnTask()
    if $$$ISERR(sc) write "  ", $system.Status.GetErrorText(sc), !
    do ..NewJournal()
    $$$QuitOnError(..WebApps(ns))
    $$$QuitOnError(..Users(appDir_"packline.env"))
    // The chocolate room set point the damp-air rule uses until Sam changes it in Settings.
    set ^Packline("SetPointEnv") = ..Env(appDir_"packline.env", "PACKLINE_SET_POINT_C", 12)
    write "Adding the SOPs (SCO issue-analysis business processes) to the production: damp air, expiring lots, late suppliers", !
    $$$QuitOnError(..AddService("Packline.DampAirSOP"))
    $$$QuitOnError(..AddService("Packline.ExpiringLotSOP"))
    $$$QuitOnError(..AddService("Packline.LateSupplierSOP"))
    write "Adding Sam's workflow (Packline.Sam): the damp-air and supplier SOPs wait for his choice", !
    $$$QuitOnError(..AddWorkflow(..Env(appDir_"packline.env", "PACKLINE_USER", "sam")))
    // SCO's queue starts one issue analysis per poll, every 30 s as shipped: some 70 SOPs on day
    // one would take over half an hour. Every 3 s they are done in about four minutes.
    $$$QuitOnError(..ItemSetting(..#ANALYSISQUEUE, "Adapter", "CallInterval", 3))
    write "Adding the custom object WeatherReading to SCO's data model", !
    // The damp-air rules and the cube PacklineHumidity read the forecast SCO holds there.
    $$$QuitOnError(##class(Packline.WeatherIntegration).Define())
    // The weather folder the pipeline's file source polls: /external/weather-in in the Docker
    // setup (SCO's durable volume), else weather-in under the manager directory (an IPM install).
    set dir = $select(##class(%File).DirectoryExists("/external"): "/external/weather-in/", 1: ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"weather-in"))
    do ##class(%File).CreateDirectoryChain(dir)
    set ^Packline("WeatherDir") = dir
    write "SCO Data Integration pipeline Weather (HTTP fetch -> file in ", dir, " -> file source -> message -> DTL -> WeatherReading) into the production", !
    // Its DTL compiles only once its source message and its target, SC.Data.WeatherReading,
    // exist: loaded from src/di, one class after the other in that order.
    for part = "Message/WeatherRequest", "Message/ForecastRequest", "Message/ForecastPayload", "Message/ForecastLoaded", "Message/ForecastChoice", "BO/WeatherOperation", "BS/WeatherService", "BS/WeatherFileService", "DTL/WeatherTransformation", "BP/WeatherProcess" {
        $$$QuitOnError($system.OBJ.Load(appDir_"src/di/Packline/Integration/"_part_".cls", "cku-d"))
    }
    // The live forecast is https: a TLS client configuration for the operation's HTTP adapter.
    $$$QuitOnError(##class(Packline.WeatherIntegration).MakeTLS())
    $$$QuitOnError(..AddService("Packline.Integration.BP.WeatherProcess"))
    $$$QuitOnError(..AddService("Packline.Integration.BO.WeatherOperation"))
    // No adapter: the service runs in the caller's job (Ens.Director.CreateBusinessService).
    $$$QuitOnError(..AddService("Packline.Integration.BS.WeatherService", , 0))
    // The file source: picks up each fetched forecast within a second.
    $$$QuitOnError(..AddService("Packline.Integration.BS.WeatherFileService", 1))
    // The forecast setup was asked for (setup.sh: recorded unless --live), as the operation's
    // production setting; the Settings panel changes it later.
    $$$QuitOnError(##class(Packline.WeatherIntegration).UseForecast($select($get(^Packline("WeatherAtSetup")) = "live": "live", 1: "recorded")))
    kill ^Packline("WeatherAtSetup"), ^Packline("WeatherBase")
    $$$QuitOnError($system.OBJ.Load(appDir_"src/cube/Humidity.cls", "cku-d"))
    do ..NewJournal()
    // The custom object a zone sensor's readings go into (POST /zones/readings), loaded with
    // Packline's own dataset: generated sample readings (sample-data/, docs/DATASET.md), shown
    // apart on Weather; they raise no issue, as only real readings do.
    write "Adding the custom object ZoneReading to SCO's data model, with Packline's generated sample readings", !
    set sc = ##class(Packline.Zones).Define()
    if $$$ISERR(sc) write "  not defined: ", $system.Status.GetErrorText(sc), !
    if $$$ISOK(sc) write "  ", ##class(Packline.Zones).LoadSamples(appDir), " sample readings loaded (sample-data/zone-readings.csv)", !
    write "  ", ##class(Packline.Zones).LoadLots(appDir), " lots given their lot number and place in SC_Data.ProductInventory (sample-data/lot-locations.csv)", !
    if $$$ISOK(sc) $$$QuitOnError(..Readings(appDir))
    do ..NewJournal()
    write "Adding the custom object InsideHumidity to SCO's data model, and the cube SCO's damp-air KPI reads", !
    $$$QuitOnError(##class(Packline.Humidity).Define())
    // The cube compiles only once its source class exists, so it is loaded here (src/cube).
    $$$QuitOnError($system.OBJ.Load(appDir_"src/cube/DampAir.cls", "cku-d"))
    $$$QuitOnError(..GrantCubes())
    do ..NewJournal()
    for cube = "PacklineSupplierOTIF", "PacklineStock", "PacklineStoreOrders", "PacklineRevenue" {
        write "Building cube ", cube, !
        $$$QuitOnError(##class(Packline.LotIssues).BuildCube(cube))
    }
    // The day they count for: the hourly service builds them again when today moves on.
    set ^Packline("CubesAsOf") = ##class(Packline.Today).Date()
    do ..NewJournal()
    do ..Weather()
    write "Building cube PacklineHumidity", !
    $$$QuitOnError(##class(Packline.LotIssues).BuildCube("PacklineHumidity"))
    // Earlier releases raised the pack-first issues themselves (EXP-...); SCO's StockPackFirst
    // KPI raises them now, so any still open from such an install are closed, saying why.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH 'EXP-' AND status <> 'closed'")
    while rs.%Next() { do ##class(Packline.SCO).CloseIssue(rs.uid, "Replaced by the issue SCO's KPI StockPackFirst raises for this lot.") }
    write "Raising one SCO issue per ""Do first"" line, with owner and next step", !
    set sc = ##class(Packline.Actions).Raise(, .lines)
    if $$$ISERR(sc) write "  could not raise them: ", $system.Status.GetErrorText(sc), !
    if $$$ISOK(sc) write "  ", lines, " issue(s) raised", !
    write "Importing the IRIS BI dashboard Packline/Warehouse", !
    $$$QuitOnError($system.OBJ.LoadDir(appDir_"src/dfi", "ck", , 1))
    // The dashboard in Packline's look: an IRIS BI colour scheme of its own, whose stylesheet
    // Packline serves. Packline's link asks for it (SCHEME=packline); SCO's pages keep theirs.
    set ^DeepSee.UserPortalSchemes("packline") = $listbuild("packline", "Packline", "", "/packline/assets/packline-bi.css")
    write "Adding the hourly service to the running production", !
    quit ..AddService("Packline.HumidityService", 3600)
}

/// Holds off SCO's own scheduled tasks in this namespace (its master task, every minute:
/// cube sync, then the KPI task) until ReleaseScoTasks, and waits for a run in progress to
/// end. While setup builds the cubes and raises the lot issues, a run of SCO's KPI task
/// beside Packline's would see a cube being built, or overlap Packline's run, and close the
/// issues of lots still in a KPI (Packline.LotIssues.RunKpiTask). A task suspended before is
/// left as it is.
ClassMethod HoldScoTasks() As %Status
{
    set ns = $namespace
    new $namespace
    set $namespace = "%SYS"
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM %SYS.Task WHERE NameSpace = ? AND TaskClass = 'SC.Tasks.MasterTask' AND Suspended = 0", ns)
    while rs.%Next() {
        set sc = ##class(%SYS.Task).Suspend(rs.ID)
        return:$$$ISERR(sc) sc
        set ^|ns|Packline("HeldScoTask", rs.ID) = $zdatetime($horolog, 3)
        set t = ##class(%SYS.Task).%OpenId(rs.ID)
        for i = 1:1:300 { quit:t.RunningJobNumber=""  hang 0.2 do t.%Reload() }
    }
    quit $$$OK
}

/// Before a rerun of setup loads Packline's classes again (setup.sh compiles only the classes
/// that changed, so a plain rerun recompiles none): SCO's scheduled tasks are held, as on a
/// first install (its minute task queues the issue analyses that run Packline's SOPs), and an
/// analysis already running is let finish (at most 30 s), so a class that did change is not
/// replaced under a running SOP ("CLASS DOES NOT EXIST ... Packline.ExpiringLotSOP.Thread1").
/// The tasks are released at the end of setup (ReleaseScoTasks).
ClassMethod Settle() As %Status
{
    $$$QuitOnError(..HoldScoTasks())
    set end = $zh + 30
    for {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Data_Internal.IssueAnalysis WHERE status IN ('in progress', 'running custom bp')")
        quit:'(rs.%Next() && rs.n)||($zh > end)
        hang 1
    }
    quit $$$OK
}

/// Lets SCO's scheduled tasks run again (those HoldScoTasks held).
ClassMethod ReleaseScoTasks() As %Status
{
    set ns = $namespace, sc = $$$OK, id = ""
    new $namespace
    set $namespace = "%SYS"
    for { set id = $order(^|ns|Packline("HeldScoTask", id)) quit:id=""  set sc = $$$ADDSC(sc, ##class(%SYS.Task).Resume(id)) }
    kill ^|ns|Packline("HeldScoTask")
    quit sc
}

/// A new journal file, then, when the one before it is over 5 MB, a wait (at most 30 s,
/// about 10 s in practice) until IRIS has compressed it. Each of SCO's custom objects
/// (WeatherReading, ZoneReading) compiles classes, which IRIS journals even in an
/// unjournaled database (inside transactions), some 20 to 30 MB each: a new file after each
/// step, compressed (about 10 to 1) before the next step writes, keeps the peak disk use of
/// setup, and of --ipm, lower than one file growing past 40 MB. Then PurgeJournals.
ClassMethod NewJournal()
{
    set old = ##class(%SYS.Journal.System).GetCurrentFileName()
    do ##class(%SYS.Journal.System).RollToNextFile()
    if ##class(%File).GetFileSize(old) > 5000000 {
        for i = 1:1:60 { quit:'##class(%File).Exists(old)  hang 0.5 }
    }
    do ..PurgeJournals()
}

/// Deletes only the journal files IRIS no longer needs: PurgeAll keeps every file that crash
/// recovery or a transaction rollback still needs (%SYS.Journal.File's RequiredForRecovery and
/// RequiredForRollback). Earlier releases deleted all but the last two files by name
/// (PurgeOne, which checks nothing); after an unclean stop IRIS then missed a file it needed
/// for its rollback and stayed in single-user mode. What PurgeAll keeps now goes later, by
/// IRIS's own daily purge (2 days, the image's journal settings), which follows the same rule.
ClassMethod PurgeJournals() As %Status
{
    quit ##class(%SYS.Journal.File).PurgeAll()
}

/// Fetches the forecast inside IRIS and raises damp-air issues. On failure it prints a
/// line starting "WEATHER FAILED:", which setup.sh looks for to switch to the recorded mock.
ClassMethod Weather() As %Status
{
    set op = ##class(Packline.WeatherIntegration).#OPERATION
    write "Fetching the forecast through the production (", op, "): ", $select(##class(Packline.WeatherIntegration).Forecast() = "live": "live, from api.weather.gov", 1: "recorded (api.weather.gov, 10 Dec), from the weather-mock container"), !
    set sc = ##class(Packline.Humidity).Check(.raised, .changes)
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.WeatherReading)
    // Each warehouse's forecast through SCO's Data Integration pipeline: a file it did not
    // load in full is said here (and is an SCO issue, WXUP-<location>, on the Issues page).
    set it = ##class(%DynamicArray).%FromJSON(##class(Packline.Humidity).Warehouses()).%GetIterator()
    while it.%GetNext(, .w) {
        set err = $get(^Packline("WeatherUploadError", w.id))
        if err '= "" { write "  SCO DATA INTEGRATION FAILED for ", w.id, ": ", err, " (SCO issue WXUP-", w.id, ")", ! }
        elseif w.lat = "" { write "  ", w.id, ": no coordinates in SCO's location data, so no forecast (zone sensors only)", ! }
        else { write "  ", w.id, ": ", $get(^Packline("WeatherHours", w.id)), " forecast hours loaded into SCO's WeatherReading by SCO Data Integration (pipeline Weather)", !}
    }
    if $$$ISOK(sc) && '+$get(n) set sc = $$$ERROR($$$GeneralError, "no readings stored in SCO")
    if $$$ISERR(sc) {
        write "WEATHER FAILED: ", $system.Status.GetErrorText(sc), !
    } else {
        write "  ", n, " hourly readings in SCO; ", raised, " damp-air issue(s) raised", !
        if $isobject($get(changes)) && $isobject(changes.outdoor) write "  ", +changes.outdoor.raised, " outdoor-humidity watch issue(s) raised (off by default; ^Packline(""OutdoorIssue"")=1 turns them on)", !
    }
    quit sc
}

/// The web application of the IRIS BI dashboard (WebApps).
Parameter BIAPP = "/csp/packline-bi";

/// Both web applications share one sign-in (IRIS's Group By ID): sam signs in on Packline's
/// page and the BI dashboard opens without a second login; signing out ends both. Each
/// application still checks its own resource and roles.
Parameter GROUP = "Packline";

/// And one session (COOKIEPATH): the browser sends the same session cookie to both, so a
/// signed-in browser holds 1 of SCO Community Edition's 8 web connections, not 2 (one per
/// application). IRIS's own portal does the same: /csp/sys and its /csp/sys/mgr, /op, /sec
/// and /exp share the cookie path /csp/sys/. The two names share only "/"; the cookie's name
/// comes from its path, and no other application on this IRIS uses "/". The session keeps
/// the idle timeout of the application it began in (SESSIONTIMEOUT), and any request to either
/// application keeps it alive.
Parameter COOKIEPATH = "/";

/// Seconds a web session lives after its last request. SCO Community Edition allows 8
/// connections and each signed-in browser holds one until its session ends: a closed browser
/// (or a reviewer's headless run) lets it go within 3 minutes, not IRIS's default 15. An open
/// Packline page, or its dashboard, keeps its session with a request a minute (api.ts,
/// Packline.BI.Viewer).
Parameter SESSIONTIMEOUT = 180;

/// /packline for the API and screen; /csp/packline-bi for the IRIS BI dashboard; IRIS BI switched on for the namespace's own web
/// application, which the SCO image ships with BI off (its pages answer 403 otherwise).
ClassMethod WebApps(ns As %String) As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set props("DispatchClass") = "Packline.API"
    set props("NameSpace") = ns
    set props("AutheEnabled") = 96          // password, or none: Packline.API then asks for one
    // Whoever opens it gets only PacklineSignIn: read access to the SC database, enough to
    // serve the page, its files and the sign-in (all Packline.API serves before a sign-in).
    // After it a user has what their own roles give (PacklineUser for sam, %All for superuser).
    if '##class(Security.Roles).Exists("PacklineSignIn") {
        $$$QuitOnError(##class(Security.Roles).Create("PacklineSignIn", "Packline's page before sign-in", "%DB_SC:R"))
    }
    // Users with PacklineUser (sam) also get APPROLE here: Packline's SQL rights, which they
    // do not have outside its web applications (Users).
    // Both roles must exist before an application names them; Users gives them their rights.
    if '##class(Security.Roles).Exists(..#APPROLE) {
        $$$QuitOnError(##class(Security.Roles).Create(..#APPROLE, "Packline's SQL rights, inside its web applications only"))
    }
    if '##class(Security.Roles).Exists("PacklineUser") {
        $$$QuitOnError(##class(Security.Roles).Create("PacklineUser", "Uses Packline (/packline) and views its BI dashboard; no SQL rights of its own", ..#USERRESOURCES))
    }
    set props("MatchRoles") = ":PacklineSignIn,PacklineUser:"_..#APPROLE
    set props("Recurse") = 1
    set props("Description") = "Packline REST API and screen"
    set props("GroupById") = ..#GROUP, props("CookiePath") = ..#COOKIEPATH, props("Timeout") = ..#SESSIONTIMEOUT
    if ##class(Security.Applications).Exists("/packline") {
        $$$QuitOnError(##class(Security.Applications).Modify("/packline", .props))
    } else {
        $$$QuitOnError(##class(Security.Applications).Create("/packline", .props))
    }
    // The IRIS BI dashboard for Packline's user: SCO's own /csp/sc asks for %Ens_Portal (the
    // Interoperability portal), so the dashboard has a web application of its own, open to
    // whoever holds %DeepSee_Portal:U, which lets a user view dashboards but not edit them.
    kill props
    set props("NameSpace") = ns, props("Description") = "Packline's IRIS BI dashboard (view only)"
    set props("AutheEnabled") = 32, props("Resource") = "%DeepSee_Portal", props("DeepSeeEnabled") = 1
    set props("CSPZENEnabled") = 1, props("CSRFToken") = 1, props("Recurse") = 1, props("ServeFiles") = 1
    set props("MatchRoles") = "PacklineUser:"_..#APPROLE      // the dashboard's KPI reads by SQL too
    set props("Path") = $system.Util.InstallDirectory()_"csp/"_ns_"/"
    set props("GroupById") = ..#GROUP, props("CookiePath") = ..#COOKIEPATH, props("Timeout") = ..#SESSIONTIMEOUT
    if ##class(Security.Applications).Exists(..#BIAPP) {
        $$$QuitOnError(##class(Security.Applications).Modify(..#BIAPP, .props))
    } else {
        $$$QuitOnError(##class(Security.Applications).Create(..#BIAPP, .props))
    }
    set app = "/csp/"_$zconvert(ns, "L")
    if ##class(Security.Applications).Exists(app) {
        kill props
        set props("DeepSeeEnabled") = 1
        $$$QuitOnError(##class(Security.Applications).Modify(app, .props))
    }
    quit $$$OK
}

/// The resources Packline's own role holds: the SC database (the data and Packline's code
/// both live there), IRIS's temporary database, and %DeepSee_Portal:U, which opens the IRIS
/// BI dashboard to view (WebApps, BIAPP), not to edit. No SCO REST API (SC_Data_API,
/// SC_BI_API: SCO answers 403): Packline makes its SCO calls (issues, a PO's new date, KPI
/// values, the damp-air SOP) in-process for this user (Packline.SCO). No management portal,
/// no development, no other namespace. Users() adds SCO's two SQL roles for its dictionary and
/// KPIs, and SQL rights on SC_Data and Packline, which Packline's own SQL needs, to APPROLE,
/// which a user holds only inside Packline's web applications.
Parameter USERRESOURCES = "%DB_SC:RW,%DB_IRISTEMP:RW,%DB_IRISLOCALDATA:R,%DeepSee_Portal:U";

/// The role that holds Packline's SQL rights. A user gets it only inside Packline's web
/// applications, as a matching role of PacklineUser (WebApps), so sam signed in to an SQL
/// client on port 1972 can neither read nor change SCO's tables.
Parameter APPROLE = "PacklineApp";

/// One value from packline.env (KEY=value lines), or the default when it is not there.
ClassMethod Env(envFile As %String, key As %String, default As %String = "") As %String
{
    set out = default
    quit:'##class(%File).Exists(envFile) out
    set f = ##class(%Stream.FileCharacter).%New()
    quit:$$$ISERR(f.LinkToFile(envFile)) out
    while 'f.AtEnd {
        set line = $zstrip(f.ReadLine(), "<>W")
        continue:(line = "")||($extract(line) = "#")
        set:$piece(line, "=")=key out = $piece(line, "=", 2, *)
    }
    quit out
}

/// Packline's sign-in user (packline.env: PACKLINE_USER, PACKLINE_PASSWORD; default sam) with
/// the role PacklineUser, which holds only USERRESOURCES. Made again on each run, so a new
/// password in packline.env takes effect. The image's superuser is left as it is.
ClassMethod Users(envFile As %String) As %Status
{
    set user = "sam", pw = "packline-demo"
    if ##class(%File).Exists(envFile) {
        set f = ##class(%Stream.FileCharacter).%New()
        $$$QuitOnError(f.LinkToFile(envFile))
        while 'f.AtEnd {
            set line = $zstrip(f.ReadLine(), "<>W")
            continue:(line = "")||($extract(line) = "#")
            set key = $piece(line, "="), val = $piece(line, "=", 2, *)
            if key = "PACKLINE_USER" set user = val
            if key = "PACKLINE_PASSWORD" set pw = val
        }
    }
    new $namespace
    set $namespace = "%SYS"
    set role = "PacklineUser", res = ..#USERRESOURCES, app = ..#APPROLE
    if ##class(Security.Roles).Exists(role) {
        kill p set p("Resources") = res, p("GrantedRoles") = "", p("Description") = "Uses Packline (/packline) and views its BI dashboard; no SQL rights of its own"
        $$$QuitOnError(##class(Security.Roles).Modify(role, .p))
    } else {
        $$$QuitOnError(##class(Security.Roles).Create(role, "Uses Packline (/packline) and views its BI dashboard; no SQL rights of its own", res))
    }
    // The SQL rights Packline's code needs, in a role a user holds only inside Packline's two
    // web applications (WebApps: a matching role for PacklineUser), never over an SQL client.
    // SCO's own SQL roles for its data dictionary and KPI tables, which its API classes read.
    set granted = "SC_SC_Dictionary_All,SC_SC_KPI_Select"
    if ##class(Security.Roles).Exists(app) {
        kill p set p("GrantedRoles") = granted, p("Description") = "Packline's SQL rights, inside its web applications only"
        $$$QuitOnError(##class(Security.Roles).Modify(app, .p))
    } else {
        $$$QuitOnError(##class(Security.Roles).Create(app, "Packline's SQL rights, inside its web applications only", "", granted))
    }
    kill p
    set p("Roles") = role, p("Password") = pw, p("NameSpace") = "SC", p("FullName") = "Packline user"
    set p("ChangePassword") = 0, p("PasswordNeverExpires") = 1, p("Enabled") = 1
    if ##class(Security.Users).Exists(user) {
        $$$QuitOnError(##class(Security.Users).Modify(user, .p))
    } else {
        $$$QuitOnError(##class(Security.Users).Create(user, role, pw, "Packline user", "SC", , , 0, 1, "Made by Packline's setup"))
        $$$QuitOnError(##class(Security.Users).Modify(user, .p))
    }
    // SQL rights in SC, to the web-only role: SCO's tables (SC_Data) and Packline's own (the
    // audit of dates written into SCO, Packline_Data: no DELETE, its rows stay); read
    // only, the production's log and message headers (the Weather page's hourly checks). An
    // earlier install granted them to PacklineUser itself: taken back.
    set $namespace = "SC"
    for sql = "GRANT SELECT, INSERT, UPDATE, DELETE ON SCHEMA SC_Data TO "_app,
              "GRANT SELECT, INSERT, UPDATE, DELETE ON SCHEMA Packline TO "_app,
              "GRANT SELECT, INSERT, UPDATE ON SCHEMA Packline_Data TO "_app,
              "GRANT SELECT ON Ens_Util.Log, Ens.MessageHeader TO "_app {
        set r = ##class(%SQL.Statement).%ExecDirect(, sql)
        if r.%SQLCODE < 0 quit
    }
    if r.%SQLCODE < 0 quit $$$ERROR($$$GeneralError, sql_": "_r.%Message)
    for sql = "REVOKE SELECT, INSERT, UPDATE, DELETE ON SCHEMA SC_Data FROM "_role,
              "REVOKE SELECT, INSERT, UPDATE, DELETE ON SCHEMA Packline FROM "_role,
              "REVOKE SELECT ON Ens_Util.Log, Ens.MessageHeader FROM "_role {
        do ##class(%SQL.Statement).%ExecDirect(, sql)
    }
    write "Sign-in user for Packline: ", user, " (role ", role, ": Packline and its IRIS BI dashboard; SQL rights only inside them; no SCO API)", !
    quit $$$OK
}

/// SELECT on each Packline cube's tables (schema Packline_Cube_<name>: fact, dimension and
/// listing tables) for Packline's role: SCO's KPI task reads a cube's listing to find the
/// records an issue KPI picks, and Packline runs that task as the signed-in user when Sam
/// presses "Check the forecast now" or changes a setting.
ClassMethod GrantCubes() As %Status
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT Name FROM %Dictionary.CompiledClass WHERE Name %STARTSWITH 'Packline.Cube.' AND Super [ 'CubeDefinition'")
    while rs.%Next() {
        set r = ##class(%SQL.Statement).%ExecDirect(, "GRANT SELECT ON SCHEMA "_$translate(rs.Name, ".", "_")_" TO "_..#APPROLE)
        if r.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "GRANT on "_rs.Name_": "_r.%Message)
    }
    quit $$$OK
}

/// SCO's production item that starts the queued issue analyses (the SOPs), one per poll.
Parameter ANALYSISQUEUE = "Queue Issue Analysis";

/// Sets one setting of an item in the active production (Target "Host" or "Adapter") and
/// updates the production, as an edit on its configuration page does.
ClassMethod ItemSetting(item As %String, target As %String, name As %String, value As %String) As %Status
{
    set prod = ##class(Ens.Config.Production).%OpenId(##class(Ens.Director).GetActiveProductionName())
    quit:'$isobject(prod) $$$ERROR($$$GeneralError, "no production is running in "_$namespace)
    set it = prod.FindItemByConfigName(item)
    quit:'$isobject(it) $$$OK
    set s = it.FindSettingByName(name, target)
    quit:$isobject(s)&&(s.Value=value) $$$OK
    if '$isobject(s) set s = ##class(Ens.Config.Setting).%New(), s.Name = name, s.Target = target do it.Settings.Insert(s)
    set s.Value = value
    $$$QuitOnError(it.%Save())
    $$$QuitOnError(prod.SaveToClass(it))
    quit ##class(Ens.Director).UpdateProduction()
}

/// SCO's Data Integration pipeline Readings into the production (src/di): request message,
/// business process and DTL onto the custom object ZoneReading, an adapterless business
/// service for the readings typed in on the Weather page or sent to POST /zones/readings, and
/// a file source that polls the readings folder for CSV files every 5 seconds. The folder is
/// /external/readings-in in the Docker setup (SCO's durable volume), else readings-in under
/// the manager directory (an IPM install), with loaded/ for the files it has read.
ClassMethod Readings(appDir As %String) As %Status
{
    set dir = $select(##class(%File).DirectoryExists("/external"): "/external/readings-in/", 1: ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"readings-in"))
    do ##class(%File).CreateDirectoryChain(dir_"loaded")
    set ^Packline("ReadingsDir") = dir
    write "SCO Data Integration pipeline Readings (CSV file source or Weather page -> message -> DTL -> ZoneReading) into the production; folder ", dir, !
    set sc = $$$OK
    for part = "Message/ReadingRequest", "BS/ReadingsService", "BS/ReadingsFileService", "DTL/ReadingTransformation", "BP/ReadingProcess" {
        set sc = $system.OBJ.Load(appDir_"src/di/Packline/Integration/"_part_".cls", "cku-d")
        quit:$$$ISERR(sc)
    }
    quit:$$$ISERR(sc) sc
    $$$QuitOnError(..AddService("Packline.Integration.BP.ReadingProcess"))
    $$$QuitOnError(..AddService("Packline.Integration.BS.ReadingsService", , 0))
    quit ..AddService("Packline.Integration.BS.ReadingsFileService", 5)
}

/// Adds a business service or process to the active production through the Ens.Config object API
/// and applies it with UpdateProduction; a second production would stop SCO's own one.
/// interval: a business service's CallInterval; "" for a business process.
/// On a rerun of setup the item is there already: its job is restarted, so it runs the code setup
/// just compiled (a running job keeps the Python modules it loaded, and the hourly check then
/// failed with the old ones).
ClassMethod AddService(className As %String, interval As %Integer = "", poolSize As %Integer = 1) As %Status
{
    set prodName = ##class(Ens.Director).GetActiveProductionName()
    if prodName = "" quit $$$ERROR($$$GeneralError, "no production is running in "_$namespace)
    set prod = ##class(Ens.Config.Production).%OpenId(prodName)
    if '$isobject(prod) quit $$$ERROR($$$GeneralError, "cannot open production "_prodName)
    for i=1:1:prod.Items.Count() {
        if prod.Items.GetAt(i).Name = className quit
    }
    if (prod.Items.Count() > 0) && (prod.Items.GetAt(i).Name = className) {
        quit:'prod.Items.GetAt(i).Enabled $$$OK
        // Time for a job busy with its work to end it (10 s, the default, logged "failed to stop").
        $$$QuitOnError(##class(Ens.Director).EnableConfigItem(className, 0, 0))
        $$$QuitOnError(##class(Ens.Director).UpdateProduction(150))
        quit ##class(Ens.Director).EnableConfigItem(className, 1, 1)
    }
    set item = ##class(Ens.Config.Item).%New()
    set item.Name = className, item.ClassName = className, item.Enabled = 1, item.PoolSize = poolSize
    if interval '= "" {
        set setting = ##class(Ens.Config.Setting).%New()
        set setting.Name = "CallInterval", setting.Target = "Adapter", setting.Value = interval
        do item.Settings.Insert(setting)
    }
    do prod.Items.Insert(item)
    $$$QuitOnError(prod.%Save())
    quit ##class(Ens.Director).UpdateProduction()
}

/// The name of the production item SCO's issue workflows send Sam's task to, and of the IRIS
/// Workflow role behind it (an EnsLib.Workflow.Operation gives each task to its role's users).
Parameter WORKFLOW = "Packline.Sam";

/// Each SOP ends by asking Sam to choose an option: an IRIS Workflow task (EnsLib.Workflow
/// TaskRequest) sent to the production item Packline.Sam, which SCO links to the issue's
/// analysis and SCO's completeissueworkflow completes with Sam's choice. Here: that item, the
/// workflow role of the same name, and Packline's sign-in (sam) as a workflow user in it.
ClassMethod AddWorkflow(user As %String = "sam") As %Status
{
    set role = ..#WORKFLOW
    if '##class(EnsLib.Workflow.RoleDefinition).%ExistsId(role) {
        set r = ##class(EnsLib.Workflow.RoleDefinition).%New(), r.Name = role, r.Description = "Sam: chooses the option on each Packline issue"
        $$$QuitOnError(r.%Save())
    }
    if '##class(EnsLib.Workflow.UserDefinition).%ExistsId(user) {
        $$$QuitOnError(##class(EnsLib.Workflow.UserDefinition).CreateUser(user, "Sam (Packline)"))
    }
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM EnsLib_Workflow.RoleMembership WHERE RoleName = ? AND UserName = ?", role, user)
    if 'rs.%Next() { $$$QuitOnError(##class(EnsLib.Workflow.RoleDefinition).AddUserToRole(role, user)) }
    set prodName = ##class(Ens.Director).GetActiveProductionName()
    quit:prodName="" $$$ERROR($$$GeneralError, "no production is running in "_$namespace)
    set prod = ##class(Ens.Config.Production).%OpenId(prodName)
    for i = 1:1:prod.Items.Count() { if prod.Items.GetAt(i).Name = role return $$$OK }
    set item = ##class(Ens.Config.Item).%New()
    set item.Name = role, item.ClassName = "EnsLib.Workflow.Operation", item.Enabled = 1, item.PoolSize = 1
    do prod.Items.Insert(item)
    $$$QuitOnError(prod.%Save())
    quit ##class(Ens.Director).UpdateProduction()
}

}

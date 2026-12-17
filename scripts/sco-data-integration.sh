#!/usr/bin/env bash
# Where data enters SCO, read from the running image (./setup.sh first).
#
# 1. What SCO Community Edition 2026.1-1.7.3 itself offers for loading data: every route of
#    SCO's REST applications (their own OpenAPI specs) and every SC.* class that loads data. On
#    this image the only loading route is POST /bulkupload (CSV files); the image has no SCO web
#    pages (/csp/sc is empty), so the Data Integration wizard is not in it. That wizard
#    generates a pipeline of four parts in SCO's production (request message,
#    business service with a file, FTP, SQL or S3 source, DTL field mapping, BPL process that
#    saves the SCO object). It has no web source.
# 2. Packline's two Data Integration pipelines, as they run in SCO's own production beside SCO's
#    Bulk Upload (src/di):
#    Weather (an HTTP business operation fetches the forecast, as the wizard has no web source,
#    and it is saved in the weather folder; the wizard's file source loads it, then message, DTL
#    and BPL into WeatherReading) and Readings (the wizard's file source,
#    polling the readings folder for CSV files, and the Weather page's meter readings; then
#    message, DTL and BPL into ZoneReading), with how many records each object holds.
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T sco iris session IRIS -B -U SC <<'OS' | tr -d '\r' | grep -E "^(ROUTES|LOADS|CLASSES|DATA CLASS|PRODUCTION|SCO's own|PIPELINE|HOLDS|FOLDER)"
set n = 0, w = "upload,import,integration,connector,source,ingest,pipeline"
for d = "scaiAPI","scbiAPI","sccloudserviceAPI","datamodelAPI","scmodelAPI","SC.Core.Analytics.SAM.samAPI" { set x = ##class(%Dictionary.CompiledXData).%OpenId(d_".spec||OpenAPI") continue:'$isobject(x)  set it = {}.%FromJSON(x.Data).paths.%GetIterator() while it.%GetNext(.path, .ops) { set it2 = ops.%GetIterator() while it2.%GetNext(.m) { set n = n + 1, hit = 0 for i = 1:1:$l(w, ",") { set:$zcvt(path, "L")[$p(w, ",", i) hit = 1 } write:hit "LOADS ", $zcvt(m, "U"), " ", path, " (", d, ")", ! } } }
write "ROUTES ", n, " routes in SCO's 6 REST applications (/api/SC/scai, scbi, sccs, scdata, scmodel, scsam)", !
set c = "", k = 0 for { set c = $order(^oddCOM(c)) quit:c=""  if $e(c, 1, 3)="SC." { set k = k + 1, hit = 0 for i = 1:1:$l(w, ",") { set:$zcvt(c, "L")[$p(w, ",", i) hit = 1 } write:hit "DATA CLASS ", c, ! } }
write "CLASSES ", k, " SC.* classes", !
set prod = ##class(Ens.Config.Production).%OpenId(##class(Ens.Director).GetActiveProductionName())
write "PRODUCTION ", prod.Name, " (SCO's own production)", !
for i = 1:1:prod.Items.Count() { set it = prod.Items.GetAt(i) if it.Name [ "Bulk Upload" { write "SCO's own loader in it: ", it.Name, " (", it.ClassName, ")", ! } }
for i = 1:1:prod.Items.Count() { set it = prod.Items.GetAt(i) if it.Name [ "Packline.Integration." { write "PIPELINE ", $select(it.Name["Reading":"Readings", 1:"Weather"), ": ", it.Name, $select(it.Enabled:" (enabled)", 1:" (disabled)"), ! } }
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.WeatherReading") do rs.%Next() write "HOLDS SC_Data.WeatherReading: ", rs.n, " forecast hours", !
set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT SUM(CASE WHEN source = 'sample' THEN 1 ELSE 0 END) AS s, COUNT(*) AS n FROM SC_Data.ZoneReading") do rs.%Next() write "HOLDS SC_Data.ZoneReading: ", rs.n - rs.s, " readings from the pipeline Readings, plus ", +rs.s, " generated sample readings (labelled sample, loaded by setup, never counted)", !
write "FOLDER weather file source polls ", $get(^Packline("WeatherDir")), "*.json", !
write "FOLDER readings file source polls ", $get(^Packline("ReadingsDir")), "*.csv", !
halt
OS
n=$(docker compose exec -T sco sh -c 'find /usr/irissys/csp/sc /usr/irissys/csp/SC -type f 2>/dev/null | wc -l')
echo "PAGES $n files of SCO web pages in the image (/usr/irissys/csp/sc and /csp/SC)"

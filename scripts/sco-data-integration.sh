#!/usr/bin/env bash
# Why the weather comes in through a hand-built interoperability pipeline: what SCO Community
# Edition 2026.1-1.7.3 itself offers for loading data, read from the running image (./setup.sh
# first). It lists every route of SCO's REST applications (their own OpenAPI specs) and every
# SC.* class, and picks out what loads data. On this image the only way in is POST /bulkupload
# (CSV files, SC.Core.API.Data.BulkUploadApiImpl); no route or class fetches from a web
# address, and the image ships no SCO web pages (/csp/sc is empty), so there is no Data
# Integration wizard to point at api.weather.gov. Packline therefore builds the pipeline in
# SCO's own production (src/di: HTTP business operation, BPL, DTL into the custom object
# WeatherReading), the interoperability the task author named as Data Integration.
set -euo pipefail
cd "$(dirname "$0")/.."
docker compose exec -T sco iris session IRIS -U SC <<'OS' | tr -d '\r' | grep -E '^(ROUTES|LOADS|CLASSES|DATA CLASS)'
set n = 0, w = "upload,import,integration,connector,source,ingest,pipeline"
for d = "scaiAPI","scbiAPI","sccloudserviceAPI","datamodelAPI","scmodelAPI","SC.Core.Analytics.SAM.samAPI" { set x = ##class(%Dictionary.CompiledXData).%OpenId(d_".spec||OpenAPI") continue:'$isobject(x)  set it = {}.%FromJSON(x.Data).paths.%GetIterator() while it.%GetNext(.path, .ops) { set it2 = ops.%GetIterator() while it2.%GetNext(.m) { set n = n + 1, hit = 0 for i = 1:1:$l(w, ",") { set:$zcvt(path, "L")[$p(w, ",", i) hit = 1 } write:hit "LOADS ", $zcvt(m, "U"), " ", path, " (", d, ")", ! } } }
write "ROUTES ", n, " routes in SCO's 6 REST applications (/api/SC/scai, scbi, sccs, scdata, scmodel, scsam)", !
set c = "", k = 0 for { set c = $order(^oddCOM(c)) quit:c=""  if $e(c, 1, 3)="SC." { set k = k + 1, hit = 0 for i = 1:1:$l(w, ",") { set:$zcvt(c, "L")[$p(w, ",", i) hit = 1 } write:hit "DATA CLASS ", c, ! } }
write "CLASSES ", k, " SC.* classes", !
halt
OS
n=$(docker compose exec -T sco sh -c 'find /usr/irissys/csp/sc /usr/irissys/csp/SC -type f 2>/dev/null | wc -l')
echo "PAGES $n files of SCO web pages in the image (/usr/irissys/csp/sc and /csp/SC)"

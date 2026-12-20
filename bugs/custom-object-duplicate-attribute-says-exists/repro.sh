#!/usr/bin/env bash
# SCO bug: POST /api/SC/scmodel/v1/objects with two attributes of the same name answers
# 400 "Failed to create object <name> as the object already exists", though no object of that
# name exists before or after. Run from the Packline folder with the stack up (./setup.sh).
# The object name is new on every run (ReproDup<seconds>); nothing is created.
set -euo pipefail
cd "$(dirname "$0")/../.."
auth="superuser:$(cat .admin-password)"
api="http://localhost:${PACKLINE_WEB_PORT:-52773}/api/SC/scmodel/v1/objects"
name="ReproDup$(date +%s)"
before=$(curl -s -o /dev/null -w '%{http_code}' -u "$auth" "$api/$name")
answer=$(curl -s -w ' HTTP %{http_code}' -u "$auth" -H 'Content-Type: application/json' -X POST "$api" --data @- <<JSON
{"objectName":"$name","description":"repro","attributes":[
 {"name":"qty","dataType":"Integer","description":"first","required":false},
 {"name":"qty","dataType":"String","description":"second","required":false}]}
JSON
)
after=$(curl -s -o /dev/null -w '%{http_code}' -u "$auth" "$api/$name")
echo "GET $name before: HTTP $before"
echo "POST with two attributes named qty: $answer"
echo "GET $name after: HTTP $after"
case "$answer" in *"already exists"*) [ "$before" = 404 ] && [ "$after" = 404 ] && echo "BUG: 'already exists' for an object that does not exist" ;; *) echo "Not seen" ;; esac

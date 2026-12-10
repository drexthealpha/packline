# Packline plan (contest 50, Holiday Rush Supply Chain)

Code freeze: 20 Dec 2026, 11:59 PM ET; experts get the version as of then (kick-off webinar 9:23-9:52).
Sources: the contest page, the announcement and its comments, the technology-bonus post, the kick-off
webinar, the setup repo's CONTEST_DESCRIPTION.md.

## What wins
Places come from the expert jury. Aim at the judging line ("Complexity, Clarity of Instructions, Developer
Experience, Applicability, and Usability") and the task's question: "would Sam use this on a Monday morning in
December?" Organiser, 1 Dec: "the idea is to resolve all three original problems." All three, all four tasks.

**The idea:** one Monday screen that turns SCO data into a ranked "do first" list with a number on every line
(the part short for this week's baskets and the PO that covers it, whom to call, what to pull, which lot to
pack, when the damp air comes). The rules are one Python package that runs inside IRIS as Embedded Python,
on the host over the CSV files (tests, offline board) or over IRIS by URL; the lot API is also plain SQL, and a
unit test proves both agree.

## Sam's problems and the four tasks

| Problem / task | What Sam gets | Piece |
|---|---|---|
| 1 Late suppliers; Task 1 KPI (Analytics Cube, Business KPI) | On-time % vs PO requested date (and committed); weekly scorecard of two weighted criteria (on time, on time in full by quantity), recent weeks weigh more; standing with advice; "Call X" | `Packline.Cube.SupplierDelivery`, `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json`, `scorecard.py`, `board.py` |
| 2 Expiring stock; Task 2 lot API (inventory, IRIS REST) | Next shippable lot by expiry time; removal and alert dates; pick plan with shortfall; stock by days-to-expiry bands; expired lots to pull; one "pack first" issue per lot | `Packline.Lots`, `GET /packline/lots/next`, `lots.py` |
| Both, together | Parts short for store orders shipping this week (BOM explosion vs shippable stock) and the open PO that covers each | `packweek.py` |
| 3 Humidity; Task 3 (Data Integration, Business KPI, Issue Management) | NWS hourly forecast for LOC-WARE-001; states Normal / Pending / Alerting / Recovering / NoData; one SCO issue per damp spell; offline mock replaying a recorded forecast at the current hour | `Packline.HumidityService`, `Packline.Humidity`, `Packline.Cube.Humidity`, `kpi/WarehouseHumidityHigh.json`, `weather.py`, `alerts.py`, `mock/weather_mock.py` |
| Task 4 Dashboard (Cube, KPI, Dashboard) | The screen at `/packline/`; IRIS BI dashboard `Packline/Warehouse` with a KPI scorecard, supplier and humidity pivots, revenue KPI | `src/ui` (built into `src/web`), `Packline.KPI.*`, `src/dfi/Packline/*` |

Open organiser questions handled as settings: day-21 boundary (`minDays`); weather into Data Integration
(service writes a table, cube and KPI read it).

## Rule lines

| Rule | Where |
|---|---|
| SCO CE image 2026.1-1.7.3 | `docker-compose.yml` |
| Fully functional, original, no copy-pasting, open source | all code written for Packline; MIT |
| English README, TL;DR at top, install steps, description; same text on Open Exchange | README.md (checked by `tests/test_readme.py`); owner copies it |
| Clean clone in a fresh container; dataset fetched by the setup script, not committed | `setup.sh` (pinned commit + checksums), `.gitignore` |
| Platform requirements and any sudo stated | README, Requirements |
| Known fixes: `external` owned by 51773:51773, `UnExpireUserPasswords("*")`, CSV headers to SC_Data names | `setup.sh` (chown inside the container), `remap.py`, `Packline.Loader` |
| Bonus Table "Bonus Title / Proof / Added" | README, end |
| No PII; no obfuscated code; max 3 entries; code freeze 20 Dec | nickname only; owner tags the frozen commit |

## Expert tips

| Tip | Answer |
|---|---|
| Interesting technical idea | one rule core in three runtimes; decisions with numbers, not charts |
| Runs first try, three commands | `git clone`, `./setup.sh` (preflight checks with fixes, health check, auto offline weather), open `/packline/` |
| Online demo with a short script | owner |
| Highlight strongest work; address the task thoroughly | README opens with the real "do first" list |
| Share the challenges | README "What was hard" |
| Personal engagement; README readable in 5 minutes | owner's voice and narrated video; README word cap tested |

## Next steps
1. Run `./setup.sh` with the SCO image; fix what the live schema says (BOM and coordinate column names,
   LOAD DATA types, KPI member keys, issue fields, dashboard import), then `scripts/test-iris.sh`.
2. Owner: README voice, Open Exchange listing, demo, video; tag the freeze commit.

## Bonus Table (README, required, short)
Only what the product earns anyway: Docker (2), Embedded Python (3), IPM (2, at risk: IPM does not install on
the SCO CE image as shipped). Nothing is built for a bonus.

# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him a few pages in
InterSystems Supply Chain Orchestrator (SCO) that say what to do first: which part is short for this week's
store orders and whose purchase order can cover it, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. It covers all three of Sam's problems (late suppliers, expiring
stock, humidity) and the four contest tasks on the real CrunchCo data.

```bash
git clone <this repo> packline && cd packline
./setup.sh                                  # checks, dataset, SCO, Packline, data load, KPIs
open http://localhost:52773/packline/       # user superuser, password SYS
```

> Tested 10 Dec 2026 from a fresh clone on Linux (Docker 29, Compose 5) against the SCO CE 2026.1-1.7.3 image:
> setup, the pages, the API, the issues, the KPIs and the IRIS BI dashboard; 62 Python and 5 ObjectScript tests pass.

## What Sam sees (contest data, as of Friday 11 Dec 2026)

The "Do first" list on the Monday page, as Packline computes it:

1. Short 110 x Candy Canes (12 ct) for store orders shipping within 7 days (need 180, shippable 70);
   chase North Pole Confections PO due 2026-12-15.
2. Call Prairie Crunch Snacks (Average, score 59.0): on time 59.6% of 267 deliveries, 3 open POs due.
3. Call Golden Oven Bakery (Average, score 62.9): on time 63.7% of 292 deliveries, 3 open POs due.
4. Pull 5,091 expired units in 8 lots off the shelf (4.1% of stock on hand).
5. 64,569 units expire within 21 days (52.6%) and cannot go to stores; mark down or use locally.
6. 93 store orders are past their committed ship date ($8,673.27).
7. Damp air: humidity at or above 85% from ... to ... (live forecast for the warehouse).

## The pages

One question per page; Ctrl+K jumps to any page, supplier or item.

- **Monday**: the "Do first" cards, each linking to the page that fixes it; today's numbers; parts short.
- **Suppliers**: scorecard table and on-time chart; a row opens open POs and late deliveries; **Call** says what to ask.
- **Lots**: next lot that can ship and why older ones were skipped; pick plan; stock by expiry; lots to pull.
- **Weather**: humidity forecast against the 85% line, damp spells, issues raised.
- **Orders**: late store orders; revenue by basket. **Issues**: what Packline raised in SCO.

Source in `src/ui` (React, shadcn/ui); the committed build in `src/web` needs no Node. After a change:
`cd src/ui && npm install && npm run build`.

No Docker? The board runs on the CSV files with plain Python 3:

```bash
./setup.sh --data-only
PYTHONPATH=src/python python3 -m packline remap data/dataset data/sc
PYTHONPATH=src/python python3 -m packline board --data data/sc               # text
PYTHONPATH=src/python python3 -m packline board --data data/sc --html board.html   # the pages, one file
PYTHONPATH=src/python python3 -m packline lot PART004 --data data/sc --qty 150
```

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier performance KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json`; scorecard in `src/python/packline/scorecard.py` | SCO Business KPIs; the supplier table |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`, cube `PacklineHumidity`, KPI `WarehouseHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then SCO Issues |
| 4 Warehouse dashboard | the pages at `/packline/` and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`, KPIs `Packline.KPI.*`) | open either |

How each number is worked out, so it can be checked:

- **On time** = delivered on or before the purchase order's requested date, by day. The committed date is
  shown beside it but puts all six suppliers between 56% and 67%; the PO date tells them apart.
- **Supplier score** = two criteria, weighted 50/50: share of shipments on time, and share of the ordered
  quantity delivered on time (lines that have had a delivery). Each week is scored on its own; week n back
  from today weighs (12 - n) / 12, so recent weeks count more and a week stops counting after twelve. Standings:
  Very poor (under 30), Poor (30-50), Average (50-80), Excellent (80-100).
- **Lots** carry a removal date (expiry minus 21 days: it can no longer ship) and an alert date (expiry minus
  30 days: pack it first). The next lot is the first shippable one by expiry time; a pick plan spreads a
  quantity over lots in that order and reports any shortfall. A lot expiring on day 21 is skipped (PART004's
  1 Jan lot on 11 Dec); `minDays=20` changes that. The organisers have not answered this boundary question.
- **Short this week** = open and part-shipped store orders due to ship within 7 days, minus what has shipped,
  exploded through the bill of materials (primary components), against shippable stock.
- **Late store order** = Open or PartialShip, committed ship date passed.
- **Humidity**: hourly forecast for 40.26407, -76.79541 from the US National Weather Service. An hour at or
  above the threshold (85% by default: `set ^Packline("HumidityThreshold")=80`) is Pending; three in a row
  is Alerting; two hours after it ends it is Normal again; a missing hour is NoData and never alerts. Each damp
  spell raises one SCO issue, and each lot reaching its alert date raises one "pack first" issue, once.

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`. Inside IRIS it runs as Embedded Python over
SC_Data; on the host it runs over the CSV files (the tests) or over IRIS with `--iris URL` (needs
`pip install sqlalchemy-iris`). The lot API is also plain SQL, so task 2 works where Embedded Python cannot
import `iris` (reported for SCO CE on arm64); a unit test checks both pick the same lot for every item.

## Requirements

- Docker with Compose v2, git, bash, curl. Written for Linux and macOS; on Windows use WSL2 (not tested yet).
- Disk for the images: SCO 1.62 GB compressed (amd64), several GB unpacked; web gateway 0.11 GB.
- Ports 52773 and 1972 free; internet for the first run. No sudo needed.
- Tests: Python 3 and pytest (tested with Python 3.13, pytest 9.1).

## What setup.sh does

1. Downloads the 17 contest CSV files at the task's commit and checks `scripts/dataset.sha256`.
2. Checks Docker, Compose and the two ports, and says how to fix what is missing.
3. Uses the live weather service, or the recorded mock if `api.weather.gov` does not answer (or `--offline`).
4. Hands `external/` to 51773:51773, starts the containers, waits for health and namespace SC.
5. Un-expires the default passwords (`Security.Users.UnExpireUserPasswords("*")`).
6. Renames the CSV headers to SC_Data column names and loads them.
7. Compiles Packline, creates `/packline`, switches IRIS BI on, builds the cubes, fetches the forecast,
   raises issues, imports the dashboard, adds the hourly service, posts the three KPIs.

Running it again is safe.

IPM: `module.xml` installs the code and web app, not the data; IPM does not install on the SCO CE image
as shipped, so `setup.sh` is the supported path.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 62 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
```

## What was hard

Things that broke on the first real run against the SCO image, and the fix:

- Every URL under `/packline` returned the same half page. The screen handler was named `Page`, which is the
  REST base class's own entry point, so it ran for every request. Renamed it.
- The browser showed a blank page: IRIS answers a missing login with a bare 401, so no login prompt appears.
  The web application now lets the request in and the API itself answers with a Basic challenge.
- The SCO portal and BI pages said "Server unavailable": the gateway image keeps its own `/csp` route to a
  server called LOCAL on 127.0.0.1. Our gateway file now defines LOCAL as the SCO container.
- Issues did not save: SCO keeps at most 128 characters of description. Texts are shorter now.
- In Embedded Python, a DELETE that finds no row raises an error (SQLCODE 100). Upserts instead.
- Behind a proxy the container could not reach the weather service. The check runs inside it now, with the mock as fallback.
- The humidity KPI read 0: its cube was built before the first readings. Now rebuilt after each ingest.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| IPM Package Deployment | `module.xml` (see the IPM note above) | |

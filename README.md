# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him a few web pages, served by the
InterSystems Supply Chain Orchestrator (SCO) container from SCO's data, that say what to do first: which part is short for this week's
store orders and which overdue shipment or order to chase, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. Each line is an SCO issue with an owner and a next step; ticking it
off closes it in SCO. All three of Sam's problems and the four contest tasks, on the real CrunchCo data.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data load, issues, KPIs (about 1 minute once the images are pulled)
```

Then open **http://localhost:52773/packline/** and sign in as `superuser`, password `SYS`.

![The Monday page, served by the SCO container](docs/monday.png)

> Tested 13 Dec 2026 from a fresh clone on Linux (Docker 29), SCO CE 2026.1-1.7.3: setup (also `--ipm`), all pages at 1280
> and 390 px, the API, issues, KPIs and the BI dashboard.

## A 5-minute walk for reviewers

Contest data as of Fri 11 Dec 2026; weather live, or recorded when api.weather.gov is unreachable.

1. **Monday** (http://localhost:52773/packline/). Card 1: 104 Candy Canes (12 ct) short on the shelf; chase
   FedEx shipment 5b2b1e26, 3 days overdue. The "Short this week" table below lists that shipment.
2. On the **Pull expired stock** card, click **Done**. The header says "1 of 8 done" and the **Monday** count in
   the menu drops by one. Reload: the tick stays (the issue is closed in SCO).
3. **Issues**: that issue is now closed. SCO's KPI raises one issue per expiring lot, grouped by expiry week. **Mark-down order** lists the lots, soonest expiry first.
4. **Suppliers**: on Prairie Crunch Snacks click **Call**. The dialog lists the POs due this week; type a note, click
   **Log the call**. The row shows "Called"; SCO keeps the note and closes Monday's Call card.
5. **Lots**: pick Gingerbread Cookies (PART004), then **Pick plan** with 150: three lots, the 1 Jan lot is skipped
   (it expires within 21 days).
6. **Weather**: click **Check the forecast now** twice: nothing new the second time, still one issue per spell
   (damp air inside; low-severity watch issues for outdoor 85%+).
7. **IRIS BI dashboard** (menu, desktop browser; same user and password): Supplier = Golden Oven Bakery shows 186
   on time, 106 late.

The pages: `src/ui` (React), built into `src/web`. Rebuild (Node.js 20.19+, tested 22.23):
`cd src/ui && npm install && npm run build && npm run check:ux`.

No Docker? The board runs on the CSV files with plain Python 3:

```bash
./setup.sh --data-only
PYTHONPATH=src/python python3 -m packline remap data/dataset data/sc
PYTHONPATH=src/python python3 -m packline board --data data/sc --html board.html   # the pages, one file
PYTHONPATH=src/python python3 -m packline lot PART004 --data data/sc --qty 150
```

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier performance KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u superuser:SYS localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`, cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `LateStoreOrders`, `RevenueByBasket`; the pages and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`; filters: supplier, month, day; a desktop view) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How each number is worked out:

- **On time** = delivered by the PO's requested date. The pages show SCO's `SupplierOnTimeRate` KPI counts per
  supplier; a test checks they equal the Python scorecard's.
- **Supplier score** = on time and on time in full, 50/50, per week; week n back weighs (12 - n) / 12. Standing, from the lower of score and on time: Very poor (under 60), Poor (60-80),
  Watch (80-90), Reliable (90 or more).
- **Lots** carry a removal date (expiry minus 21 days: it can no longer ship) and an alert date (minus 30:
  pack it first). The next lot is the first shippable one by expiry; a pick plan fills a quantity in that order.
  A lot expiring on day 21 is skipped (PART004's 1 Jan lot); `minDays=20` changes that (unanswered by the organisers).
- **Short this week** = store orders with a committed ship date within 7 days (as for late orders), through the bill of materials, against shippable
  stock, then against what arrives within 7 days: shipments in transit (by ETA) and what is left on Open and
  part-shipped PO lines. The first overdue cover is the one to chase.
- **Late store order** = open or part-shipped, committed ship date passed.
- **Revenue**: booked = order line value, open orders included; shipped = units shipped x unit price.
- **Damp air**: the National Weather Service hourly forecast. Cold outdoor air is dry once warmed: 0 °C at 90%
  is about 35% at the warehouse's 15 °C. So each hour is judged by its humidity inside (from the dew point): 60%
  or more for three hours is a damp spell and one SCO issue, the alert. Task 3 read literally: three or more
  hours outdoors at 85% or more are a low-severity watch issue (KPI `OutdoorHumidityHigh`), one per spell.
- **Issues**: one per event (damp spell, lot at its alert date, "Do first" line, call), with owner and next
  step. A damp spell's issue follows its hours as the forecast moves. SCO's KPI engine raises the rest:
  `StockExpiringRate` has `issueKpi`, so SCO opens one issue per lot that can no longer go to stores.
- **Value at cost** = units x the part's PO line value / quantity. Mark down soonest expiry first, then value.

Settings, in the running stack (then **Check the forecast now** on the Weather page):

```bash
docker compose exec sco iris session IRIS -U SC
set ^Packline("WarehouseTempC")=12        # the warehouse's air temperature, default 15
set ^Packline("HumidityThreshold")=55     # humidity inside that is damp, default 60
set ^Packline("OutdoorIssue")=0           # no watch issue for outdoor 85%+, default 1
halt
```

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`: Embedded Python inside IRIS, CSV files on the host. The lot API is also SQL; a test checks both pick the same lot.
Packline calls SCO's REST API (`/api/SC/...`) as the signed-in user (`src/cls/Packline/SCO.cls`). The hourly service and setup, with no user, call the classes behind those routes in-process.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux and macOS; on Windows, run it from a WSL2 shell (not tested).
- An x86-64 (amd64) machine. On arm64 (Apple Silicon) Embedded Python in the SCO CE image is reported not to
  import `iris`: the pages and the weather ingest then fail; the lot API (plain SQL) still works.
- Disk: SCO image 1.62 GB compressed (several GB unpacked); web gateway 0.11 GB.
- Ports 52773 and 1972 free; internet for the first run. No sudo needed.
- Tests: Python 3, pytest (tested 3.13, 9.1).

## What setup.sh does

Downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`); checks Docker and the ports;
starts SCO; loads SC_Data; compiles Packline, builds the cubes, fetches the forecast (the recorded mock when the
live one fails, or with `--offline`), raises the issues, imports the dashboard, adds the hourly service and posts
the seven KPIs. Running it again is safe.

`./setup.sh --ipm` installs Packline with IPM instead (IPM 0.10, installed if missing): `zpm "load /opt/packline"` reads
`module.xml` and runs `Packline.Setup.Ipm`, the same steps. Verify: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 90 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
```

## What was hard

- A blank page: IRIS answers a missing login with a bare 401, so the browser asks for nothing. The API now sends a Basic challenge.
- BI pages said "Server unavailable": the gateway image routes `/csp` to its own LOCAL server; ours points it at SCO.
- SCO keeps 128 characters of issue description and takes no second close, so a second call is its own issue.
- An outdoor 85% alert fired on six December days; the dew-point rule alerts once, for the warm front.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| IPM | `module.xml` | + |

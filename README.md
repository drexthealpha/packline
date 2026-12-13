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

> Tested 13 Dec 2026 from a fresh clone on Linux (Docker 29), SCO CE 2026.1-1.7.3: setup, `--reset` and `--ipm` (IPM 0.10.11),
> pytest, ObjectScript tests, `npm run check:ux`, all pages at 1280 and 390 px, API error codes, issues and SOP, KPIs, bulk upload.

## A 5-minute walk for reviewers

Contest data as of Fri 11 Dec 2026; weather live, or recorded when api.weather.gov is unreachable. The walk assumes a
fresh install (header "0 of 7 done"); after earlier runs, `./setup.sh --reset` first.

1. **Monday** (http://localhost:52773/packline/). Card 1: 104 Candy Canes (12 ct) short on the shelf; chase
   FedEx shipment 5b2b1e26, 3 days overdue. "Short this week" below lists it, and the fallback: 117 arrive on time Fri 11 Dec.
2. On the **Pull expired stock** card, click **Done**. The header says "1 of 7 done" and the **Monday** count in
   the menu drops by one. Reload: the tick stays (the issue is closed in SCO).
3. **Issues**: that issue is now closed. SCO's KPI raises one issue per expiring lot, grouped by expiry week; **Mark-down order** lists them.
4. **Suppliers**: on Prairie Crunch Snacks click **Call**. The dialog lists the POs due this week; type a note, click
   **Log the call**. The row shows "Called"; SCO keeps the note and closes Monday's Call card.
5. **Lots**: pick Gingerbread Cookies (PART004), then **Pick plan** with 150: three lots, the 1 Jan lot is skipped
   (it expires within 21 days).
6. **Weather**: click **Check the forecast now** twice: nothing new the second time, still one issue per spell
   (damp air inside; low-severity watch issues for outdoor 85%+). On **Issues**, the damp-air issue shows its SOP in SCO: 3 options.
7. **IRIS BI dashboard** (menu, desktop browser). It has its own IRIS login form: `superuser`, password `SYS`.
   On the deliveries table, Supplier = Golden Oven Bakery shows 186 on time, 106 late.

The pages: `src/ui` (React), built into `src/web`. Rebuild (Node.js 20.19+, tested 22.23):
`cd src/ui && npm ci && npm run build && npm run check:ux`.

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
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`; each fetch also goes through SCO's bulk upload (Data Integration) into the custom object `WeatherReading` (`Packline.WeatherUpload`); SCO issue analysis runs the SOP `Packline.DampAirSOP` on each damp-air issue; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `LateStoreOrders`, `RevenueByBasket`; the pages and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`; a desktop view; each filter sits on the widget it filters) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How each number is worked out:

- **On time**: delivered by the PO's requested date (SCO KPI `SupplierOnTimeRate`).
- **Supplier score**: on time and in full, 50/50 per week, recent weeks weigh more.
- **Standing**: from the lower of score and on time. Under 60 Very poor, 60-80 Poor, 80-90 Watch, 90+ Reliable. Only Poor and Very poor get a Monday call line.
- **Lots**: removal date = expiry - 21 days (can no longer ship); alert date = expiry - 30 (pack first).
- **Next lot**: first shippable lot by expiry; a lot expiring on day 21 is skipped (`minDays=20` keeps it).
- **Short this week**: store orders due within 7 days, through the bill of materials, against shippable stock, then what arrives within 7 days. Fallback: order what on-time arrivals leave short, from the part's most punctual supplier (median lead time).
- **Late store order**: open or part-shipped, committed ship date passed.
- **Revenue**: booked = line value; shipped = units shipped x price.
- **Damp air**: each forecast hour judged by humidity inside at 15 °C (from the dew point). 60%+ for 3 hours = one SCO issue. Outdoor 85%+ for 3 hours = a low-severity watch issue.
- **Issues**: one per event, with owner and next step. Hourly, a Do-first issue whose problem has cleared is closed in SCO.
- **Value at cost**: units x PO unit cost.

Settings, in the running stack (then **Check the forecast now** on the Weather page):

```bash
docker compose exec sco iris session IRIS -U SC
set ^Packline("WarehouseTempC")=12        # warehouse air °C, default 15
set ^Packline("HumidityThreshold")=55     # humidity inside that is damp, default 60
set ^Packline("OutdoorIssue")=0           # no watch issue for outdoor 85%+, default 1
halt
```

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue --> SOP
                              \--SCO bulk upload (Data Integration)--> SC_Data.WeatherReading
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`: Embedded Python inside IRIS, CSV files on the host. The lot API is also SQL; a test checks both agree.
API errors are JSON: 400 for a bad argument or a body that is not a JSON object sent as application/json (nothing changes), 404 for an unknown supplier, issue, item or route, 405 for a wrong method.
Packline calls SCO's REST API (`/api/SC/...`) as the signed-in user (`src/cls/Packline/SCO.cls`); the hourly service and setup call the classes behind those routes in-process.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux and macOS; on Windows, a WSL2 shell (not tested).
- An x86-64 (amd64) machine. On arm64 (Apple Silicon) Embedded Python in the SCO CE image is reported not to
  import `iris`: only the lot API (plain SQL) then works.
- Disk: about 6 GB free for the first run (images 3.9 GB unpacked, plus 0.3 GB; IRIS data in `external/` about 0.45 GB).
- Ports 52773 and 1972 free; internet for the first run; no sudo.
- Tests: Python 3, pytest (tested 3.13, 9.1).

## What setup.sh does

Downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`); checks Docker and the ports;
starts SCO; loads SC_Data; compiles Packline, builds the cubes, fetches the forecast (the recorded mock when the
live one fails, or with `--offline`), raises the issues, imports the dashboard, adds the hourly service, posts
the KPIs. Re-running is safe.

`./setup.sh --ipm` installs Packline with IPM instead (IPM 0.10.11, pinned, installed if missing): `zpm "load /opt/packline"` reads
`module.xml` and runs `Packline.Setup.Ipm`, the same steps. Verify: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 96 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus the screen checks once src/ui has npm ci
```

## Stop and start over

`docker compose --profile offline down` stops Packline; `./setup.sh` starts it again with the data kept.
`./setup.sh --reset` stops it and deletes the IRIS data in `external/` from inside a container (the folder belongs
to the IRIS user, so no sudo). Then `./setup.sh` or `./setup.sh --ipm` installs afresh.

## What was hard

- A blank page: IRIS answers a missing login with a bare 401. The API now sends a Basic challenge.
- BI pages said "Server unavailable": the gateway image routes `/csp` to its own LOCAL server; ours points it at SCO.
- SCO keeps 128 characters of issue description and takes no second close: a second call is its own issue.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| IPM | `module.xml` | + |

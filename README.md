# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him web pages, served by the
InterSystems Supply Chain Orchestrator (SCO) container, that say what to do first: which part is short for this week's
store orders and which overdue shipment or order to chase, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. Each line is an SCO issue with an owner and a next step; ticking it
off closes it in SCO. Sam's three problems and the four contest tasks, on the CrunchCo data.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data load, issues, KPIs (about 1 minute once images are pulled)
```

Then open **http://localhost:52773/packline/** and sign in as `superuser`, password `SYS`.

![The Monday page, served by the SCO container](docs/monday.png)

> Tested 13 Dec 2026 from a fresh clone on Linux (Docker 29), SCO CE 2026.1-1.7.3: setup, `--reset`, `--ipm` (IPM 0.10.11),
> pytest, ObjectScript tests, `npm run check:ux`, pages at 1280 and 390 px.

## A 5-minute walk for reviewers

Contest data as of Fri 11 Dec 2026; weather live, or recorded when api.weather.gov is unreachable. The walk assumes a
fresh install ("0 of 7 done"); after earlier runs, `./setup.sh --reset` first.

1. **Monday** (http://localhost:52773/packline/). Card 1: 104 Candy Canes (12 ct) short on the shelf; chase
   FedEx shipment 5b2b1e26, 3 days overdue. "Short this week" below lists it, and the fallback: 117 arrive on time Fri 11 Dec.
2. On the **Pull expired stock** card, click **Done**: "1 of 7 done", and the menu's
   **Monday** count drops. Reload: the tick stays (closed in SCO).
3. **Issues**: that issue is now closed. SCO's KPI raises one issue per expiring lot, grouped by expiry week; **Mark-down order** lists them.
4. **Suppliers**: on Prairie Crunch Snacks click **Call**. The dialog lists the POs due this week; type a note, click
   **Log the call**. The row shows "Called"; SCO keeps the note and closes Monday's Call card.
5. **Lots**: pick Gingerbread Cookies (PART004), then **Pick plan** with 150: three lots, the 1 Jan lot is skipped
   (it expires within 21 days).
6. **Weather**: click **Check the forecast now** twice: nothing new the second time, still one issue per spell. On **Issues**, the damp-air issue shows its SOP in SCO: 3 options.
7. **IRIS BI dashboard** (menu, desktop), its own login `superuser`, `SYS`.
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
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`; each fetch also goes through SCO's bulk upload into the custom object `WeatherReading`; SCO issue analysis runs the SOP `Packline.DampAirSOP` per damp-air issue; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `LateStoreOrders`, `RevenueByBasket`; the pages and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How each number is worked out:

- **On time**: delivered by the PO's requested date (SCO KPI `SupplierOnTimeRate`).
- **Supplier score**: on time and in full, 50/50 per week, recent weeks weigh more.
- **Standing**: from the lower of score and on time. Under 60 Very poor, 60-80 Poor, 80-90 Watch, 90+ Reliable.
- **Lots**: removal date = expiry - 21 days (can no longer ship); alert date = expiry - 30 (pack first).
- **Next lot**: first shippable lot by expiry; a lot expiring on day 21 is skipped (`minDays=20` keeps it).
- **Short this week**: store orders due within 7 days, through the bill of materials, against shippable stock, then arrivals within 7 days. Fallback: order what on-time arrivals leave short, from the part's most punctual supplier.
- **Late store order**: open or part-shipped, committed ship date passed.
- **Revenue**: booked = line value; shipped = units shipped x price.
- **Damp air**: each forecast hour judged by humidity inside at 15 °C (from the dew point). 60%+ for 3 hours = one SCO issue. Outdoor 85%+ for 3 hours = a low-severity watch issue.
- **Issues**: one per event, with owner and next step. Hourly, Do-first issues whose problem cleared are closed.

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

The rules are one Python package, `src/python/packline`: Embedded Python inside IRIS, CSV files on the host.
API errors are JSON: 400 bad argument or body (nothing changes), 404 unknown supplier, issue, item or route, 405 wrong method.
Packline calls SCO's REST API as the signed-in user (`src/cls/Packline/SCO.cls`); the hourly service calls the same classes in-process.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a week of hourly humidity readings from four warehouse zones,
made by a seeded script. Setup loads them into SCO's data model (custom object `ZoneReading`).
Weather page, **Zone sensors**: the candy aisle was damp Wed 9 Dec, 10:00-15:00, so Sam checks that day's candy.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error stats for a production:
the Weather page's **Hourly checks** tile counts the production's errors and warnings by kind
and component. When forecast fetches fail, Sam sees how often
and why: are damp-air warnings current? Try it (offline install): `docker compose --profile offline stop weather-mock`,
**Check the forecast now** twice, then `start` it again.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux and macOS; on Windows, a WSL2 shell (not tested).
- An x86-64 (amd64) machine. On arm64 (Apple Silicon) Embedded Python in the SCO CE image is reported not to
  import `iris`: only the lot API (plain SQL) then works.
- Disk: about 6 GB free (images 4.3 GB unpacked, IRIS data in `external/` about 0.45 GB).
- Ports 52773 and 1972 free; internet for the first run; no sudo.
- Tests: Python 3, pytest (tested 3.13, 9.1).

## What setup.sh does

Downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`), checks Docker and the ports,
starts SCO, loads SC_Data and the zone readings, compiles Packline, builds the cubes, fetches the forecast (the recorded mock when the
live one fails, or with `--offline`), raises the issues, adds the dashboard, hourly service and KPIs. Re-running is safe.

`./setup.sh --ipm` installs Packline with IPM instead (IPM 0.10.11, pinned, installed if missing): `zpm "load /opt/packline"` reads
`module.xml` and runs `Packline.Setup.Ipm`, the same steps. Verify: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 103 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus the screen checks once src/ui has npm ci
```

## Stop and start over

`docker compose --profile offline down` stops Packline; `./setup.sh` starts it again, data kept.
`./setup.sh --reset` also deletes the IRIS data in `external/` (from inside a container: no sudo); then install afresh.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, card `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml`; install `./setup.sh --ipm`; `zpm "list"` shows `packline 1.0.0` | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

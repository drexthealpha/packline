# Packline

**TL;DR** Packline gives Sam, who runs the CrunchCo warehouse, web pages served by the InterSystems Supply Chain
Orchestrator (SCO) container that say what to do first: what is short this week, which shipments to chase and suppliers
to call, which stock to pull or pack next, and when damp air is coming. Each line is an SCO issue with an owner and
next step, and ticking it off closes it.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data load, issues, KPIs (about 2 minutes once images are pulled)
```

Open **http://localhost:52773/packline/** as `superuser`, password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested 14 Dec 2026 from a fresh clone on Linux (Docker 29), SCO CE 2026.1-1.7.3: setup, `--reset`, `--ipm`, all tests, pages at 1280, 390 and 360 px.

## A 5-minute walk for reviewers

Pages open on the contest's today, Fri 11 Dec 2026. The menu's date field (`?asof=`) previews another day, read-only, as if nothing arrives or ships after Friday. Weather: live (actual dates, labelled), or recorded 10 Dec and replayed as the contest's week from Fri 11 Dec 07:00. After earlier runs: `./setup.sh --reset` (it only wipes), then `./setup.sh`.

1. **Plan**. Card 1: 104 Candy Canes (12 ct) short on the shelf, covered by Fri 18 Dec;
   chase PO 2f68421d (FedEx d9882c88), 2 days overdue. Fallback: Harvest Hollow's 210 due 11 Dec. Card 2: the 22 overdue shipments, per supplier.
   Card 3: call Cocoa Ridge, who holds it.
2. On the **Pull expired stock** card, click **Done**: "1 of 10 done".
   Reload: it stays (closed in SCO).
3. **Issues**: that issue is closed. SCO's issues per lot too late for stores are grouped by expiry week; **Mark-down order** lists them.
4. **Suppliers**: on Prairie Crunch Snacks click **Call**: the 11 POs owed by Fri 18 Dec (3,203 units, part-shipped balances too). Add a note,
   **Log the call**: the row shows "Called"; SCO keeps the note and closes the plan's Call card.
5. **Lots**: **Last day to ship**: 93 Gingerbread Cookies expiring 4 Jan ship until Sun 13 Dec, the last day `lots/next` offers them (no lot numbers in the data: pages name item, expiry, quantity, site, SCO record ID). Pick Gingerbread Cookies (PART004),
   then **Pick plan** with 150: three lots; the 1 Jan lot is skipped (within 21 days).
6. **Weather** (recorded forecast): `docker compose --profile offline stop weather-mock`, **Check the forecast now**: an error toast, and **Hourly checks** counts it. `... start weather-mock` restores it. On **Issues**, the damp-air issue shows 3 ways to respond.
7. **IRIS BI dashboard** (menu, desktop; login `superuser`, `SYS`): on the deliveries table, Golden Oven Bakery shows 186 on time, 106 late.

Pages: `src/ui` (React), built into `src/web`. Rebuild (Node.js 20.19+):
`cd src/ui && npm ci && npm run build`. Screen checks (Playwright): `npx playwright install chromium` once,
then `npm run check:ux` (recorded test data).

No Docker? Python 3 on the CSV files:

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
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`; each fetch also goes into SCO's data model (`WeatherReading`); SCO runs `Packline.DampAirSOP` per damp-air issue (3 responses); cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages and IRIS BI dashboard `Packline/Warehouse` (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How each number is worked out:

- **On time**: delivered by the PO's requested date (SCO KPI `SupplierOnTimeRate`).
- **Supplier score**: on time and in full, 50/50 weekly, recent weeks weigh more.
- **Standing**: from the lower of score and on time. Under 60 Very poor, 60-80 Poor, 80-90 Watch, 90+ Reliable.
- **Call today**: a supplier holding an overdue arrival a short item waits on, or a Poor or Very poor one owing POs this week.
- **Owed**: Open and part-shipped PO lines, ordered minus shipped, as the shortage maths counts them.
- **Lots**: a lot ships only with more than 21 days left (day 21 skipped; organisers unconfirmed; Settings flips it). Pack first from expiry - 30.
- **Short on the shelf**: store orders due within 7 days, through the bill of materials, against shippable stock, then arrivals within 7 days. Fallback: order what on-time arrivals (not from Poor suppliers) leave short from the most punctual supplier.
- **Due, overdue**: a shipment's committed arrival date; a PO not shipped yet, its requested date. Named by PO and carrier (no tracking numbers in the data).
- **Late store order**: open or part-shipped, committed ship date passed, units still to ship; named with the short part holding it.
- **Revenue**: booked = line value; shipped = units shipped x price.
- **Damp air**: each forecast hour judged by humidity inside at 15 °C (from the dew point); 60%+ for 3 hours = one SCO issue; outdoor 85%+ for 3 hours = a low-severity watch issue.
- **Issues**: one per event, with owner and next step; hourly, those whose problem cleared are closed.

**Settings** (menu, or `POST /packline/settings`): warehouse temperature (15 °C), damp line inside (60%),
outdoor watch issue (on), and the 21-day reading (`day21Ships`, off); saving updates the SCO issues at once.

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue --> SOP
                              \--SCO bulk upload (Data Integration)--> SC_Data.WeatherReading
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`: Embedded Python inside IRIS, CSV files on the host.
API errors are JSON `{"error": "..."}` (400, 404, 405, 502). Packline calls SCO's REST API as the signed-in user (`src/cls/Packline/SCO.cls`).

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a week of hourly humidity readings from four warehouse zones, made by a seeded
script, loaded into SCO's data model (custom object `ZoneReading`). Weather page: candy aisle damp Wed 9 Dec, 10:00-15:00; a plan card and SCO issue follow.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error stats for a production: the Weather page's
**Hourly checks** tile counts the production's errors by kind, so Sam sees whether the weather check is failing, and why.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux and macOS; on Windows, a WSL2 shell (not tested).
- An x86-64 (amd64) machine. On arm64 Embedded Python is reported not to work: only the lot API would.
- Disk: about 6 GB free (images 4.3 GB, IRIS data 0.45 GB). Ports 52773 and 1972 free; internet for the first run; no sudo.
- Tests: Python 3, pytest (tested 3.13, 9.1).

## What setup.sh does

Downloads the 17 contest CSVs (checked against `scripts/dataset.sha256`), starts SCO, loads the data, compiles Packline,
builds the cubes, fetches the forecast (recorded if the live one fails, or `--offline`), raises the issues, adds the dashboard,
hourly service and KPIs. Re-running is safe.

`./setup.sh --ipm` installs Packline with IPM 0.10.11 instead: `zpm "load /opt/packline"` reads
`module.xml` and runs `Packline.Setup.Ipm`, the same steps. Verify: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 122 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after npm ci)
./scripts/test-all.sh --quick                             # smoke: pytest, one API call per page
```

## Stop and start over

`docker compose --profile offline down` stops Packline; `./setup.sh` restarts it, data kept.
`./setup.sh --reset` only stops Packline and deletes the IRIS data in `external/` (no sudo); run `./setup.sh` next.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, card `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml`; install `./setup.sh --ipm`; `zpm "list"` shows `packline 1.0.0`; registry package comes with the release | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

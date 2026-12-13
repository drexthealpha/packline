# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him a few web pages, served by the
InterSystems Supply Chain Orchestrator (SCO) container from SCO's data, that say what to do first: which part is short for this week's
store orders and whose purchase order can cover it, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. Each line is an SCO issue with an owner and a next step; ticking it
off closes it in SCO. All three of Sam's problems and the four contest tasks, on the real CrunchCo data.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data load, issues, KPIs (about 1 minute once the images are pulled)
```

Then open **http://localhost:52773/packline/** and sign in as `superuser`, password `SYS`.

![The Monday page, served by the SCO container](docs/monday.png)

> Tested 13 Dec 2026 from a fresh clone on Linux (Docker 29) against SCO CE 2026.1-1.7.3: setup, every page
> at 1280 and 390 px, the API, the issues, the KPIs and the IRIS BI dashboard.

## What Sam sees

Stock, orders and suppliers are the contest data as of Fri 11 Dec 2026. The weather is the live forecast, or
a recorded one when the container cannot reach api.weather.gov; the pages say which. The "Do first" list:

1. Purchasing: 110 Candy Canes (12 ct) short this week; chase North Pole Confections, PO due Tue 15 Dec.
2. Sam: call Prairie Crunch Snacks: on time 59.6% of 267 deliveries.
3. Sam: call Golden Oven Bakery: on time 63.7% of 292 deliveries.
4. Warehouse floor: pull 5,091 expired units in 8 lots.
5. Sam: 64,569 units (52.6%) expire within 21 days and cannot go to stores.
6. Dispatch: 93 store orders are past the committed ship date.
7. Warehouse floor: damp air, only when the forecast has a damp spell (the recorded one does: 78% inside).

## The pages

One question per page; Ctrl+K jumps anywhere. **Monday**: the "Do first" cards
(**Done** closes the line's SCO issues), today's numbers, the seven SCO KPIs. **Suppliers**: scorecard; **Call**
says what to ask, **Log the call** closes the supplier's line in SCO. **Lots**: next lot, pick plan, lots to
pull. **Weather**: humidity inside against the 60% line. **Orders**: late store orders, revenue by basket.
**Issues**: Packline's SCO issues; **Close** closes one in SCO.

Source in `src/ui` (React, shadcn/ui), built into `src/web`. After a change:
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
| 1 Supplier performance KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u superuser:SYS localhost:52773/packline/kpis` (all seven, as SCO reports them) |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`, cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `LateStoreOrders`, `RevenueByBasket`; the pages and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`; filters: supplier, month, day; a desktop view) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How each number is worked out:

- **On time** = delivered by the PO's requested date. The pages show SCO's `SupplierOnTimeRate` KPI counts per
  supplier; a test checks they equal the Python scorecard's.
- **Supplier score** = on time (shipments) and on time in full (quantity), 50/50, per week; week n back
  weighs (12 - n) / 12. Standings: Very poor (under 60), Poor (60-80), Watch (80-90), Reliable (90 or more).
- **Lots** carry a removal date (expiry minus 21 days: it can no longer ship) and an alert date (minus 30:
  pack it first). The next lot is the first shippable one by expiry; a pick plan fills a quantity in that order.
  A lot expiring on day 21 is skipped (PART004's 1 Jan lot); `minDays=20` changes that (unanswered by the organisers).
- **Short this week** = store orders shipping within 7 days, through the bill of materials, against shippable stock.
- **Late store order** = open or part-shipped, committed ship date passed.
- **Damp air**: the US National Weather Service hourly forecast for the warehouse. Outdoor humidity says little
  in December: 0 °C air at 90% is about 35% once at the warehouse's 15 °C. So each hour is judged by the humidity
  the outdoor air would have inside, from its dew point: 60% or more (dew point about 7 °C) for three hours is a
  damp spell and one SCO issue. Outdoor hours at 85% or more are counted (KPI `OutdoorHumidityHigh`) and the
  Weather page says why they raise no issue: the recorded week has six such days but one damp spell.
- **Issues**: one per event (damp spell, lot at its alert date, "Do first" line, call), through SCO's issue
  API, with owner and next step. A damp spell's issue is matched by its hours: it moves with the forecast and
  closes when the spell passes or goes. SCO's own KPI engine raises the rest: `StockExpiringRate` has
  `issueKpi`, so SCO opens one issue per lot that can no longer go to stores and closes it when the lot is gone.

Settings, in the running stack (then **Check the forecast now** on the Weather page):

```bash
docker compose exec sco iris session IRIS -U SC
set ^Packline("WarehouseTempC")=12        # the warehouse's air temperature, default 15
set ^Packline("HumidityThreshold")=55     # humidity inside that is damp, default 60
halt
```

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`: Embedded Python inside IRIS, CSV files on the host. The lot API is also plain SQL; a unit test checks both pick the same lot.
What Packline writes to or reads from SCO goes through SCO's own API classes (`src/cls/Packline/SCO.cls`).

## Requirements

- Docker with Compose v2, git, bash, curl. Linux and macOS; on Windows WSL2 (not tested yet).
- An x86-64 (amd64) machine. On arm64 (Apple Silicon) Embedded Python in the SCO CE image is reported not to
  import `iris`: the pages and the weather ingest then fail; the lot API (plain SQL) still works.
- Disk for the images: SCO 1.62 GB compressed (amd64), several GB unpacked; web gateway 0.11 GB.
- Ports 52773 and 1972 free; internet for the first run. No sudo needed.
- Tests: Python 3 and pytest (tested with 3.13 and 9.1).

## What setup.sh does

Downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`); checks Docker, Compose and the
ports; hands `external/` to user 51773 inside a container; starts SCO; un-expires the default passwords; loads
SC_Data; compiles Packline, builds the cubes, fetches the forecast (the recorded mock when the live one fails,
or with `--offline`), raises the issues, imports the dashboard, adds the hourly service and posts the seven KPIs. Running it again is safe. The IRIS BI dashboard is
an IRIS page with its own login form: the same user and password.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 79 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
```

## What was hard

What broke on real runs against the SCO image, and the fix:

- Every URL under `/packline` returned one half page: the handler was named `Page`, the REST class's own entry point.
- A blank page: IRIS answers a missing login with a bare 401, so the browser asks for nothing. The API now sends a Basic challenge.
- BI pages said "Server unavailable": the gateway image routes `/csp` to its own LOCAL server; ours points it at SCO.
- SCO keeps 128 characters of issue description; a closed issue takes no second close, so a second call is its own issue.
- The outdoor 85% rule raised six issues in six December days. The dew-point rule raises one, for the warm front.
- Pressing Back between two items hung the tab: a table read a new filter list each render as a change (`src/ui/ux/nav.mjs`).
- Behind a proxy the container could not reach the weather service: setup probes from inside it and falls back to the mock.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |

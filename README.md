# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him a few pages in
InterSystems Supply Chain Orchestrator (SCO) that say what to do first: which part is short for this week's
store orders and whose purchase order can cover it, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. Each line is an SCO issue with an owner and a next step; ticking it
off closes it in SCO. All three of Sam's problems and the four contest tasks, on the real CrunchCo data.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data load, issues, KPIs (about 1 minute once the images are pulled)
```

Then open **http://localhost:52773/packline/** in a browser and sign in as `superuser`, password `SYS`.

![The Monday page, served by the SCO container](docs/monday.png)

> Tested 10 Dec 2026 from a fresh clone on Linux (Docker 29, Compose 5) against the SCO CE 2026.1-1.7.3 image:
> setup, every page at 1280 and 390 px, the API, the issues, the KPIs and the IRIS BI dashboard.

## What Sam sees

Stock, orders and suppliers are the contest data as of Fri 11 Dec 2026; the weather is the live forecast (or
the recorded one, labelled so). The "Do first" list, with each line's owner:

1. Purchasing: 110 Candy Canes (12 ct) short this week; chase North Pole Confections, PO due Tue 15 Dec.
2. Sam: call Prairie Crunch Snacks: on time 59.6% of 267 deliveries.
3. Sam: call Golden Oven Bakery: on time 63.7% of 292 deliveries.
4. Warehouse floor: pull 5,091 expired units in 8 lots.
5. Sam: 64,569 units (52.6%) expire within 21 days and cannot go to stores.
6. Dispatch: 93 store orders are past the committed ship date.
7. Warehouse floor: damp air when a warm, wet front comes (78% humidity inside at 15 °C).

## The pages

One question per page; Ctrl+K jumps anywhere. **Monday**: the "Do first" cards
(**Done** closes the line's SCO issue), today's numbers, the three SCO KPIs. **Suppliers**: scorecard; **Call**
says what to ask, **Log the call** closes the supplier's line in SCO. **Lots**: next lot, pick plan, lots to
pull. **Weather**: humidity inside against the 60% line. **Orders**: late store orders, revenue by basket.
**Issues**: Packline's SCO issues with owner, next step and status; **Close** acts on SCO.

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
| 1 Supplier performance KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json`; scorecard in `src/python/packline/scorecard.py` | `curl -u superuser:SYS localhost:52773/packline/kpis`; the supplier table |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`, cube `PacklineHumidity`, KPI `WarehouseHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | the pages at `/packline/` and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`, KPIs `Packline.KPI.*`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) (its own login form: same user) |

How each number is worked out:

- **On time** = delivered by the PO's requested date. The pages show SCO's `SupplierOnTimeRate` KPI counts per
  supplier; a test checks they equal the Python scorecard's.
- **Supplier score** = on time (shipments) and on time in full (quantity), 50/50, per week; week n back
  weighs (12 - n) / 12. Standings: Very poor (under 30), Poor (30-50), Average (50-80), Excellent (80-100).
- **Lots** carry a removal date (expiry minus 21 days: it can no longer ship) and an alert date (minus 30:
  pack it first). The next lot is the first shippable one by expiry; a pick plan fills a quantity in that order.
  A lot expiring on day 21 is skipped (PART004's 1 Jan lot); `minDays=20` changes that (unanswered by the organisers).
- **Short this week** = store orders shipping within 7 days, minus what has shipped, through the bill of
  materials, against shippable stock.
- **Late store order** = Open or PartialShip, committed ship date passed.
- **Damp air**: the US National Weather Service hourly forecast for the warehouse. Outdoor humidity says little
  in December: 0 °C air at 90% is about 35% once at the warehouse's 15 °C. So each hour is judged by the humidity
  the outdoor air would have inside, from its dew point: 60% or more (dew point about 7 °C) for three hours is a
  damp spell and one SCO issue; a missing hour never alerts. The recorded week has outdoor humidity of 85% or more
  on six days but one damp spell. Settings: `^Packline("WarehouseTempC")`, `^Packline("HumidityThreshold")`.
- **Issues**: one per "Do first" line, damp spell, lot at its alert date and call, through SCO's issue API,
  with an owner and a next step in `issueData`.

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the pages
```

The rules are one Python package, `src/python/packline`: Embedded Python over SC_Data inside IRIS, the CSV
files on the host (the tests). The lot API is also plain SQL; a unit test checks both pick the same lot.
What Packline writes to or reads from SCO goes through SCO's own API classes (`src/cls/Packline/SCO.cls`).

## Requirements

- Docker with Compose v2, git, bash, curl. Written for Linux and macOS; on Windows use WSL2 (not tested yet).
- An x86-64 (amd64) machine. On arm64 (Apple Silicon) Embedded Python in the SCO CE image is reported not to
  import `iris`: the pages and the weather ingest then fail; the lot API (plain SQL) still works.
- Disk for the images: SCO 1.62 GB compressed (amd64), several GB unpacked; web gateway 0.11 GB.
- Ports 52773 and 1972 free; internet for the first run. No sudo needed.
- Tests: Python 3 and pytest (tested with Python 3.13, pytest 9.1).

## What setup.sh does

Downloads the 17 contest CSV files at the task's commit (checked against `scripts/dataset.sha256`); checks
Docker, Compose and the ports, saying how to fix what is missing; hands `external/` to user 51773 from inside a
container; starts SCO and the gateway and waits for namespace SC; un-expires the default passwords; renames the
CSV headers to SC_Data names and loads them; compiles Packline, creates `/packline`, switches IRIS BI on, builds
the cubes, fetches the forecast (live, or the recorded mock when the weather service cannot be reached from the
container, or the fetch inside IRIS fails, or with `--offline`), raises the issues, imports the dashboard, adds
the hourly service and posts or updates the three KPIs. Running it again is safe.

IPM: `module.xml` installs the code and web app, not the data; IPM does not install on the SCO CE image
as shipped, so `setup.sh` is the supported path.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 71 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
```

## What was hard

What broke on real runs against the SCO image, and the fix:

- Every URL under `/packline` returned one half page: the handler was named `Page`, the REST class's own entry point.
- A blank page: IRIS answers a missing login with a bare 401, so the browser asks for nothing. The API now sends a Basic challenge.
- SCO portal and BI pages said "Server unavailable": the gateway image routes `/csp` to its own LOCAL server. Our gateway file points LOCAL at SCO.
- SCO keeps 128 characters of issue description; a closed issue takes no second close, so a second call is its own issue.
- SCO's KPI value code prints its request object; Packline sends that print to the null device.
- The outdoor 85% rule raised six issues in six December days. The dew-point rule raises one, for the warm front.
- Pressing Back between two items hung the tab: a table took a new filter list each render as a change. Tested now (`src/ui/ux/nav.mjs`).
- Behind a proxy the container could not reach the weather service: setup probes from inside it and falls back to the mock.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| IPM Package Deployment | `module.xml` (see the IPM note above) | |

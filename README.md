# Packline

**TL;DR** Sam runs the CrunchCo warehouse. On Monday morning Packline gives him one screen in
InterSystems Supply Chain Orchestrator (SCO) that says what to do first: which part is short for this week's
store orders and whose purchase order can cover it, which suppliers to call, which stock to pull, which lot
to pack next, and when damp air is coming. It covers all three of Sam's problems (late suppliers, expiring
stock, humidity) and the four contest tasks, on the real CrunchCo data.

```bash
git clone <this repo> packline && cd packline
./setup.sh                                  # checks, dataset, SCO, Packline, data load, KPIs
open http://localhost:52773/packline/       # user superuser, password SYS
```

> Status (10 Dec): the Python side, the screen and the weather mock run and are tested on the contest data.
> The IRIS classes, dashboard and setup have not yet been run against the SCO image.

## What Sam sees (contest data, as of Friday 11 Dec 2026)

The "Do first" list at the top of the screen, as Packline computes it:

1. Short 110 x Candy Canes (12 ct) for store orders shipping within 7 days (need 180, shippable 70);
   chase North Pole Confections PO due 2026-12-15.
2. Call Prairie Crunch Snacks (Average, score 59.0): on time 59.6% of 267 deliveries, 3 open POs due within
   7 days not yet shipped.
3. Call Golden Oven Bakery (Average, score 62.9): on time 63.7% of 292 deliveries, 3 open POs due.
4. Pull 5,091 expired units in 8 lots off the shelf (4.1% of stock on hand).
5. 64,569 units expire within 21 days (52.6%) and cannot go to stores; mark down or use locally.
6. 93 store orders are past their committed ship date ($8,673.27).
7. Damp air: humidity at or above 85% from ... to ... (live forecast for the warehouse).

Below it: the numbers behind each line. The same figures are in the IRIS BI dashboard `Packline/Warehouse`.

No Docker at hand? The board runs on the CSV files with plain Python 3 (standard library only):

```bash
./setup.sh --data-only
PYTHONPATH=src/python python3 -m packline remap data/dataset data/sc
PYTHONPATH=src/python python3 -m packline board --data data/sc               # text
PYTHONPATH=src/python python3 -m packline board --data data/sc --html board.html
PYTHONPATH=src/python python3 -m packline lot PART004 --data data/sc --qty 150
```

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier performance KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json`; scorecard in `src/python/packline/scorecard.py` | SCO Business KPIs; the supplier table |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production), `Packline.Humidity`, cube `PacklineHumidity`, KPI `WarehouseHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then SCO Issues |
| 4 Warehouse dashboard | the screen `/packline/` and the IRIS BI dashboard `Packline/Warehouse` (`src/dfi`, KPIs `Packline.KPI.*`) | open either |

How each number is worked out, so it can be checked:

- **On time** = delivered on or before the purchase order's requested delivery date (through the shipment
  lines), by calendar day. The committed date is shown beside it; the PO date is the headline because it tells
  the suppliers apart (59.6% to 97.4%) where the committed date puts all six between 56% and 67%.
- **Supplier score** = two criteria, weighted 50/50: share of shipments on time, and share of the ordered
  quantity delivered on time (lines that have had a delivery). Each week is scored on its own; week n back
  from today weighs (12 - n) / 12, so recent weeks count more and a week stops counting after twelve. The score
  falls into a standing: Very poor (under 30), Poor (30-50), Average (50-80), Excellent (80-100), each with
  what Sam should do.
- **Lots** carry a removal date (expiry minus 21 days: it can no longer ship) and an alert date (expiry minus
  30 days: pack it first). The next lot is the first shippable one by expiry time; a pick plan spreads a
  quantity over lots in that order and reports any shortfall. A lot expiring on day 21 is skipped (PART004's
  1 Jan lot on 11 Dec); `minDays=20` changes that. The organisers have not answered this boundary question.
- **Short this week** = open and part-shipped store orders due to ship within 7 days, minus what has shipped,
  exploded through the bill of materials (primary components), against shippable stock.
- **Late store order** = Open or PartialShip and the committed ship date has passed.
- **Humidity**: hourly forecast for 40.26407, -76.79541 from the US National Weather Service. An hour at or
  above the threshold (85% by default: `set ^Packline("HumidityThreshold")=80`) is Pending; three in a row
  is Alerting; two hours after it ends it is Normal again; a missing hour is NoData and never alerts. Each damp
  spell raises one SCO issue, and each lot reaching its alert date raises one "pack first" issue, once.

## How it works

```
contest CSVs --setup.sh--> remap.py (headers -> SC_Data names) --> Packline.Loader (LOAD DATA) --> SC_Data
api.weather.gov (or the mock) --HumidityService, hourly--> Packline.HumidityReading --> spells --> SC_Data.Issue
SC_Data --> cubes --> SCO Business KPIs, IRIS BI dashboard Packline/Warehouse
SC_Data --scdata.py (Embedded Python)--> packline.board --> /packline/board (JSON) --> the screen
```

The rules are one Python package, `src/python/packline`: `lots.py`, `scorecard.py`, `packweek.py`,
`alerts.py`, `weather.py`, `board.py`. Inside IRIS it runs as Embedded Python over SC_Data; on the host it
runs over the CSV files, which is how the tests check it, or over IRIS itself with
`--iris iris://superuser:SYS@localhost:1972/SC` (needs `pip install sqlalchemy-iris`). The lot API is also
written in plain SQL, so task 2 keeps working where Embedded Python cannot import `iris` (reported for the
SCO CE image on arm64); an ObjectScript unit test checks that both give the same lot for every item.

## Requirements

- Docker with Compose v2, git, bash, curl. Written for Linux and macOS; on Windows use WSL2 (not tested yet).
- Disk for the images: SCO 1.62 GB compressed (amd64), several GB unpacked; web gateway 0.11 GB.
- Ports 52773 and 1972 free. Internet for the first run (images, dataset).
- No sudo: the `external` folder is handed to IRIS's user (51773) from inside the SCO container.
- Tests: Python 3 and pytest (tested with Python 3.13, pytest 9.1).

## What setup.sh does

1. Downloads the 17 contest CSV files at the commit the task was published with and checks them against
   `scripts/dataset.sha256`. They are not in this repo.
2. Checks Docker, Compose and the two ports, and says how to fix what is missing.
3. Uses the live weather service, or the recorded mock if `api.weather.gov` does not answer (or `--offline`).
4. Hands `external/` to 51773:51773, starts the containers and waits for the health check and namespace SC.
5. Un-expires the image's default passwords (`Security.Users.UnExpireUserPasswords("*")`).
6. Renames the CSV headers to SC_Data column names and loads them; headers the tables lack are reported.
7. Compiles Packline, creates `/packline`, switches IRIS BI on for `/csp/sc` (off in the image), builds both
   cubes, fetches the forecast, raises issues, imports the dashboard, adds the hourly service to the running
   production, and posts the three KPIs to SCO's KPI API.

Running it again is safe: tables that already have rows are skipped, issues are raised once.

IPM: `module.xml` installs the code, screen and web app, but not the data, and IPM does not install on the
SCO CE image as shipped, so `setup.sh` is the supported path.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 55 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
```

The Python tests run on the real contest data: lot states at every boundary, pick plans, scorecard
weights and standings, the weekly shortfall against a plain BOM count, humidity states, parsing of a recorded
NWS response, and the offline mock end to end.

## What was hard

- The contest CSVs do not use SC_Data's column names (`Status` vs `orderStatus`, `ShipTo` vs
  `shipToLocationId`, ...). The loader checks each one against `INFORMATION_SCHEMA` instead of trusting a list.
- Which date is "on time"? The data has two, and only one of them tells the suppliers apart.
- SCO's production already runs in SC; a second one would stop it. The hourly service joins the running one.
- An issue KPI on a cube without a listing stops SCO's scheduled task, so both cubes have listings.
- A recorded forecast goes stale: the mock moves it to the current hour, so the offline run still has damp
  spells ahead of it.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| IPM Package Deployment | `module.xml` (see the IPM note above) | |

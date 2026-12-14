# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue with an owner; ticking it off closes it.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data, issues, KPIs: about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `superuser`, password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested 14 Dec 2026 from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3: setup, `--reset`, `--ipm`, all tests, every page at 1280, 390 and 360 pixels.

## Sam's Monday morning

The data stops on Friday 11 December 2026, which the organisers said to treat as today.

1. Sam opens the **Plan** page. Six cards, in the order he should act. Each says what is wrong, who acts,
   and the next step. **Details** shows the reasons.
2. Card 1: 82 store orders are late. He passes it to Dispatch: ship the 51 with every part on the shelf first.
3. Card 2: pull 5,091 expired units. The floor team uses the pull list on **Lots**. Sam taps
   **Done**, and the issue closes in SCO.
4. Card 3: call three suppliers, Cocoa Ridge Chocolatiers first. Its page opens on the overdue FedEx shipment
   of candy canes. After the call he types what they said and taps **Log the call**.
5. Card 4: damp air from Tuesday 06:00. Keep dock doors shut; cover candy and cookies.
6. Card 5: 64,569 units are too close to expiry for stores. **Issues** lists them in mark-down order.
7. Card 6: the candy aisle was damp on Wednesday. Check the cases put away that day.
8. A line under the cards: the 104 candy canes short this week are covered by deliveries due by Friday.

## A 5-minute walk for reviewers

These numbers come from SCO's tables after `./setup.sh`. After an earlier run, use `./setup.sh --reset`
(it deletes data only), then `./setup.sh`.

1. **Plan**: six cards. Card 1 reads "82 store orders are late: $4,909.04 still to ship."
2. On card 2, tap **Done**: "1 of 6 done". Reload: it stays done, because it is closed in SCO.
3. **Issues**: that issue is closed. SCO raised one issue per lot too late for stores (54) and per lot to
   pick first (10). Each names its item, quantity and expiry date.
4. **Suppliers**: on Prairie Crunch Snacks tap **Call**: 11 purchase orders owed by Friday 18 December (3,203 units).
   Add a note, tap **Log the call**: the row says "Called".
5. **Lots**: pick Gingerbread Cookies (PART004). The next lot is 93 units expiring 4 January; it can go to
   stores until Sunday 13 December. **Pick plan** for 150 takes three lots and skips the 1 January lot,
   which has exactly 21 days left (see "The 21-day rule").
6. **Weather** (recorded forecast): run `docker compose --profile offline stop weather-mock`, then tap **Check the forecast now**.
   An error appears and **Hourly checks** counts it; `... start weather-mock` brings it back. On **Issues**,
   the damp-air issue lists three ways to respond, written by SCO's workflow.
7. **IRIS BI dashboard** (menu, desktop): Golden Oven Bakery has 186 deliveries on time, 106 late.

## The 21-day rule

The task skips lots "expiring within the next 3 weeks". It does not say if a lot with exactly 21 days left
counts, and the organisers have not answered. By default, a lot ships to stores only while it has more than
21 days left, so the 1 January lot is skipped. **Settings** switches to the other reading, and every count
follows: the lot API, pick plan, plan cards, stock numbers, and SCO's KPI and lot issues (54 lots and 64,569
units become 51 and 61,189). The Lots page states the rule in use.

## The four tasks

An SCO **issue** is a recorded problem, open or closed. A **Business KPI** is a number SCO works out from a
data cube, with two warning levels; it can raise one issue per record it counts.

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u superuser:SYS localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production) loads the forecast, also into SCO's data model (`WeatherReading`); one issue per damp spell, analysed by `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages, and IRIS BI dashboard `Packline/Warehouse` (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **On time**: arrived by the purchase order's date (KPI `SupplierOnTimeRate`: 1,381 of 1,667).
- **Supplier standing**: on time and complete, weekly, recent weeks counting more. Under 60 Very poor, 60 to 80 Poor, 80 to 90 Watch, 90 up Reliable.
- **Who to call**: a supplier holding an overdue delivery a short item waits for, or a Poor or Very poor one owing orders this week.
- **Short on the shelf**: parts that store orders due within 7 days need, against stock that can still ship, then deliveries due within 7 days.
- **Late store order**: open or part-shipped, past the promised ship date, units still to ship.
- **Lot issues**: SCO's KPI task raises and closes one issue per lot for `StockExpiringRate` and `StockPackFirst`. It gives each the KPI's general text, so Packline writes each one's own words through SCO's issue API.
- **Damp air**: outdoor air judged as it would be inside at 15 °C. Three hours at 60% humidity or more make one SCO issue.

**Settings** (menu, or `POST /packline/settings`): warehouse temperature (15 °C), damp level (60%), outdoor
watch issue (off: that air is dry inside), 21-day reading (`day21Ships`, off). Saving updates the SCO issues at once.

## How it works

The rules are one Python package, `src/python/packline`, run as Embedded Python inside IRIS on SCO's tables,
and on the CSV files in tests. The pages are React (`src/ui`), built into `src/web`.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a week of hourly humidity readings from four warehouse zones, loaded into
SCO's data model (custom object `ZoneReading`). They give the candy aisle damp spell and the plan's last card.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees if the weather check fails, and why.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux or macOS; on Windows a WSL2 shell (not tested).
- An x86-64 (amd64) machine: on arm64 Embedded Python is reported not to work.
- About 6 GB free disk. Ports 52773 and 1972 free. Internet on the first run. No sudo.
- Tests: Python 3 and pytest (tested 3.13, 9.1). Screen checks: Node.js 20.19 or later.

## What setup.sh does

It downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`), starts SCO, loads the data,
compiles Packline, builds the cubes and fetches the forecast (a recorded one if the live one fails, or with
`--offline`). Then it adds the KPIs, issues, dashboard and hourly service. Running it again is safe.

`./setup.sh --ipm` installs with IPM 0.10.11 instead (`zpm "load /opt/packline"` reads `module.xml`, same
steps). To check: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 124 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after npm ci in src/ui)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

## Stop and start over

`docker compose --profile offline down` stops Packline; `./setup.sh` starts it again, data kept.
`./setup.sh --reset` stops it and deletes the IRIS data in `external/` (no sudo); then run `./setup.sh`.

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

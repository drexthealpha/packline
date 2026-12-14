# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; ticking it off closes it.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # checks, dataset, SCO, Packline, data, issues, KPIs: about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `superuser`, password `SYS`. The IRIS BI dashboard asks for the same sign-in once more on its own login page.

![The plan page, served by SCO](docs/monday.png)

> Tested 14 Dec 2026 from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## Sam's Monday morning

The data stops on Friday 11 December 2026, which the organisers said to treat as today. Every page uses that today.

1. **Plan**: six cards in the order to act, each with who acts and the next step.
2. Card 1: 82 store orders are late. Dispatch ships the 51 with every part on the shelf first.
3. Card 2: pull 5,091 expired units (list on **Lots**). **Done** closes its SCO issue.
4. Card 3: call three suppliers, Cocoa Ridge Chocolatiers first. Its sheet shows the overdue candy canes
   and how late its orders are likely to be.
5. Card 4: damp air from Tuesday 06:00: keep dock doors shut.
6. Card 5: pack 4,983 near-dated units into this week's baskets, then mark down the other 59,586.
7. Card 6: the candy aisle was damp on Wednesday: check the cases put away then.

## A 5-minute walk for reviewers

The numbers are from SCO's tables after a fresh `./setup.sh`.

1. **Plan**: six cards. Card 1 reads "82 store orders are late: $4,909.04 still to ship."
2. On card 2, tap **Done**: "1 of 6 done". Reload: it stays done, because it is closed in SCO.
3. **Issues**: that issue is closed. SCO raised one issue per lot to mark down (54) and to pick first (10),
   each with its item, quantity and expiry.
4. **Suppliers**: on Prairie Crunch Snacks tap **Call**: 11 purchase orders (3,203 units) owed by Fri 18 Dec.
   Add a note, tap **Log the call**: the row says "Called".
5. **Lots**: pick Gingerbread Cookies (PART004). The next lot is 93 units expiring 4 Jan; it ships until
   Sun 13 Dec. **Pick plan** for 150 takes three lots and skips the 1 January lot, which has exactly 21 days left.
6. **Weather** (recorded forecast; the damp-air dates above hold only with it): run
   `docker compose --profile offline stop weather-mock`, then tap **Check the forecast now**. **Hourly checks**
   counts the error; `... start weather-mock` brings it back. On **Issues**, the damp-air issue lists three
   responses from SCO's workflow.
7. **IRIS BI dashboard** (menu, desktop): sign in again (`superuser` / `SYS`). Golden Oven Bakery has 186 deliveries on time, 106 late.

**Live weather.** When the container reaches api.weather.gov, the forecast's dates follow the real clock while
the stock data stays on Fri 11 Dec. Packline moves the forecast by whole days so the real today shows as
Fri 11 Dec; damp-air days then differ from the walk.

## The 21-day rule

The task skips lots "expiring within the next 3 weeks" but does not say if exactly 21 days counts (asked,
not answered). By default a lot ships only with more than 21 days left, so the 1 January lot is skipped.
**Settings** switches the reading and every count follows, including SCO's KPI and lot issues (54 lots and
64,569 units become 51 and 61,189).

## The four tasks

An SCO **issue** is a recorded problem with an owner. A **Business KPI** is a number SCO works out from a data cube.

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u superuser:SYS localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService` (hourly, in SCO's production) loads the forecast, also into SCO's data model (`WeatherReading`); one issue per damp spell, analysed by `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages, and IRIS BI dashboard `Packline/Warehouse` (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) (second sign-in: `superuser` / `SYS`) |

How the numbers are worked out:

- **On time**: arrived by the PO's date (KPI `SupplierOnTimeRate`: 1,381 of 1,667).
- **Supplier standing**: on time and complete, weekly, recent weeks counting more: under 60 Very poor, 60 to 80 Poor, 80 to 90 Watch, then Reliable.
- **Who to call**: a supplier holding an overdue delivery a short item needs, or a Poor or Very poor one owing orders this week.
- **Short on the shelf**: what store orders due within 7 days need, against shippable stock and deliveries due.
- **Late store order**: past the promised ship date with units still to ship.
- **Mark-down**: lots with 21 days or fewer left cannot go to stores. This week's baskets (store orders due or the demand plan, whichever is larger, through the bill of materials) ship within 7 days and need a week on the shelf, so they take lots with over 14 days left first; the rest is marked down.
- **Lateness forecast**: for each open purchase order, the share of its supplier's last 20 deliveries that came late, and their average days late, give its chance of being late and likely date.
- **Lot issues**: SCO's KPI task raises one per lot (`StockExpiringRate`, `StockPackFirst`), worded by Packline.
- **Damp air**: outdoor air judged as it would be inside at 15 °C. Three hours at 60% humidity or more make one SCO issue.
  Outdoor humidity alone raises none by default: December air at 85% outdoors is 29 to 45% inside.

**Settings** (menu, or `POST /packline/settings`): warehouse temperature (15 °C), damp level (60%), outdoor
watch issue (off), 21-day reading (`day21Ships`, off). Saving updates the SCO issues at once.

## How it works

One Python package, `src/python/packline`, holds the rules: Embedded Python inside IRIS, and on the CSV files
in tests. The pages are React (`src/ui`), built into `src/web`.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a week of hourly humidity in four warehouse zones, in SCO's data model
(custom object `ZoneReading`). They give the plan's last card.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## Requirements

- Docker with Compose v2, git, bash, curl. Linux or macOS; Windows WSL2 is not tested.
- An amd64 machine (Embedded Python is reported not to work on arm64).
- About 6 GB of disk, ports 52773 and 1972 free, internet on the first run. No sudo.
- Tests: Python 3 and pytest (tested 3.13, 9.1). Screen checks: Node.js 20.19 or later.

## What setup.sh does

It downloads the 17 contest CSV files (checked against `scripts/dataset.sha256`), starts SCO, loads the data,
compiles Packline, builds the cubes, fetches the forecast (the recorded one if live fails, or with `--offline`),
and adds the KPIs, issues, dashboard and hourly service. Running it again is safe.

`./setup.sh --ipm` installs with IPM 0.10.11 instead (`zpm "load /opt/packline"` reads `module.xml`). To check: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 127 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after npm ci in src/ui)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

The ObjectScript tests run in SCO's live namespace and put back every issue and setting they touch, so they
pass after the walk.

## Stop and start over

`docker compose --profile offline down` stops Packline; `./setup.sh` restarts it, data kept.
`./setup.sh --reset` deletes the IRIS data in `external/` (no sudo).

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

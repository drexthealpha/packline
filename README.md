# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

You need:

- Docker with Compose v2, git, bash, curl. Linux or macOS; Windows WSL2 is not tested.
- An amd64 machine. SCO's arm64 image exists, but Embedded Python fails in it, and Packline needs it.
  On Apple silicon, Docker Desktop runs the amd64 image under emulation (`platform: linux/amd64` in
  `docker-compose.yml`): slower, and not tested here.
- About 6 GB of disk (4.3 GB of images), 2 GB of RAM for Docker, ports 52773 and 1972 free, internet on the first run. No sudo.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in on Packline's page as `superuser`, password `SYS`.
The plan page repeats the IRIS BI dashboard's main numbers; the full dashboard has its own sign-in.

![The plan page, served by SCO](docs/monday.png)

> Tested 14 Dec 2026 from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How Sam uses it

The data stops on Friday 11 December 2026, the contest's today. Sam opens **Plan**: six cards in the order to act, each with who acts and one next step. Sam ships the late orders that have every part, pulls the expired lots, calls the
suppliers named (with talking points), shuts the dock doors before the damp spell, and packs or marks down
near-dated stock. Each **Done** closes its SCO issue.

## A 5-minute walk for reviewers

Numbers as after a fresh `./setup.sh`.

1. **Plan**: card 1 reads "82 store orders are late: $4,909.04 still to ship"; 31 of them wait on Candy Canes.
2. On card 2 (pull 5,091 expired units), tap **Done**: "1 of 6 done". Reload: it stays done, because it is closed in SCO.
3. **Issues**: it is closed; SCO raised one issue per lot to mark down (54) and to pick first (10).
4. **Suppliers**: on Prairie Crunch Snacks tap **Call**: 11 purchase orders (3,203 units) owed by Fri 18 Dec.
   Add a note, give PO 9c2e279b a new date, tap **Log the call**: the row says "Called", and SCO's PO
   record carries the new date.
5. **Lots**: pick Gingerbread Cookies (PART004). The next lot is 93 units expiring 4 Jan; it ships until
   Sun 13 Dec. **Pick plan** for 150 takes three lots and skips the 1 January lot, which has exactly 21 days left.
6. **Weather** (recorded forecast): damp air from Tue 06:00. On **Issues**, the damp-air issue lists three
   responses from SCO's workflow.
7. **IRIS BI dashboard** (menu, desktop): Golden Oven Bakery has 186 deliveries on time, 106 late.

A failed weather check: `docker compose --profile offline stop weather-mock`, tap **Check the forecast now**,
see it counted under **Hourly checks**, then `... start weather-mock`.

## How it works

![CSV files load into SCO's data model; cubes and KPIs feed SCO issues; the weather service bulk-uploads the forecast; Packline's REST API serves the pages](docs/architecture.png)

- **Data**: `setup.sh` renames the CSV headers to SC_Data column names and loads SCO's own tables.
- **Numbers**: six IRIS BI cubes back eight Business KPIs, posted through SCO's KPI API.
- **Write-back**: a date from a supplier call goes through SCO's data API into the PO (committed delivery
  date) or shipment (updated arrival); the on-time KPI still judges the first promise.
- **Issues**: SCO's KPI task raises one issue per lot; Packline raises one per plan card, call and damp spell.
  A BPL in SCO's workflow analyses the damp-air issue.
- **Weather**: an hourly business service in SCO's production fetches the forecast and bulk-uploads it
  into the custom object `WeatherReading`.
- **Rules and pages**: Python package `src/python/packline` (Embedded Python); React pages in `src/ui`,
  built into `src/web` and served by IRIS.

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u superuser:SYS localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u superuser:SYS 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService`; `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u superuser:SYS -X POST localhost:52773/packline/humidity/check`, then `curl -u superuser:SYS localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages; IRIS BI dashboard (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **On time**: arrived by the PO's date (KPI `SupplierOnTimeRate`: 1,381 of 1,667).
- **Who to call**: a supplier holding an overdue delivery of a short item, or a Poor or Very poor one owing orders this week.
- **Short on the shelf**: what orders due within 7 days need, against shippable stock and deliveries due.
- **Mark-down**: lots with 21 days or fewer left cannot go to stores. This week's baskets take lots with over 14 days left first; the rest is marked down.
- **Lateness forecast**: per open PO, the share of its supplier's last 20 deliveries that came late, and by how many days.
- **Short part** (`cover.py`): a BOM alternate (none in the data); else, with each arrival weighed by its supplier's forecast, the first day the gap is 90% likely covered (Candy Canes: due today, Fri 11 Dec, 91% likely to arrive); else an order from the supplier likeliest to deliver by Friday.
- **Damp air**: three hours at 60% humidity or more, judged as the air would be inside at 15 °C: one SCO issue.

## Design decisions

- **Damp air from the dew point, not outdoor humidity.** December air at 85% outdoors is 29 to 45% inside at
  15 °C, so an outdoor threshold raises alarms nobody can act on.
- **The 21-day boundary is a setting.** The task skips lots "expiring within the next 3 weeks" without saying
  if exactly 21 days counts (asked, not answered). By default a lot ships only with more than 21 days left;
  switching it in **Settings** changes every count, including SCO's KPI and lot issues (54 lots and 64,569 units become 51 and 61,189).
- **SCO raises the lot issues itself.** The stock KPIs are issue KPIs: SCO's task opens and closes one per lot.
- **One rule set, two places.** The same Python runs in IRIS and in the tests on the CSV files;
  ObjectScript tests check its numbers against SQL on SC_Data.
- **One today, real dates kept.** Every page counts from Fri 11 Dec, the snapshot; a live forecast is
  moved there by whole days and labelled "real forecast for Mon 14 Dec, shown as Fri 11 Dec".
- **No AI model.** Every recommendation is a count or rule anyone can redo.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a week of hourly humidity in four warehouse zones, in SCO's custom
object `ZoneReading`.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## More on setup

`setup.sh` checks the 17 CSV files against `scripts/dataset.sha256`, uses the recorded forecast if live
weather fails (or with `--offline`), and is safe to run again.

`./setup.sh --ipm` installs with IPM 0.10.11 instead (`zpm "load /opt/packline"` reads `module.xml`). To check: `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

`docker compose --profile offline down` stops Packline; `./setup.sh` restarts it, data kept.
`./setup.sh --reset` deletes the IRIS data in `external/` (no sudo).

## Tests

Python 3 and pytest (tested 3.13, 9.1); screen checks need Node.js 20.19 or later.

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 134 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after npm ci in src/ui)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

The ObjectScript tests put back every issue, setting and date they touch, so they pass after the walk.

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

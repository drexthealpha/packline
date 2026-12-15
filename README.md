# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows each morning what to do first: late store orders, expired stock,
supplier calls, damp air and stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

You need:

- Docker with Compose v2, git, bash and curl, on Linux or macOS (Windows WSL2 untested).
- **An amd64 (Intel or AMD) machine.** SCO's arm64 image has no working Embedded Python.
- **Apple silicon**: turn on Docker Desktop's "Use Rosetta for x86_64/amd64 emulation". Untested.
- **About 6 GB of free disk**, 2 GB of RAM for Docker, ports 52773 and 1972, internet on the first run. No sudo, no Node.js.
- **Other ports**: `PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`, then 8080 below.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Setup replays a forecast recorded on 10 Dec, so your numbers match the walk.
For today's real forecast, run `./setup.sh --live`.

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).
SCO's admin pages need `superuser`, password `SYS`. `sam` can use Packline's pages, API and BI dashboard, and
change SCO's data tables (Packline's code runs SQL as `sam`), but not SCO's REST APIs or admin pages.

![The plan page, served by SCO](docs/monday.png)

> Tested on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The data stops on Fri 11 Dec 2026, so that Friday is today (`./setup.sh --today` uses the real date).
The **Plan** page lists cards in the order to act on them: what to do, who does it, what comes next.
**Details** holds the numbers and SCO record ids. **Done** closes the card's SCO issue.

**The mark-down card** reads "64,569 units can't reach stores in time; mark down the 21,721 that expire this week." (17 lots).
That is 52.6% of stock. **Details** lists the options: mark down, sell short-dated, donate or write off.

## A 5-minute walk for reviewers

These figures come from a plain `./setup.sh`. With `--live`, the issue counts in steps 3 and 4
and the dates in step 7 follow the real forecast.

1. **Plan**: card 1 reads "82 store orders are late". **Short on the shelf** below reads
   "104 short now", "4,530 on the way" and "94% likely in by Sat 12 Dec". Card 1's Details list the
   deliveries behind that 94%; the overdue Cocoa Ridge shipment is 40% likely by Saturday.
2. On card 2 (pull expired stock), tap **Done**. It stays done: SCO closed its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed there too. Of the 72 issues, 66 are SCO's own
   (one per lot and per damp spell).
4. **Suppliers**: on Prairie Crunch Snacks, tap **Call**, give PO 9c2e279b a new date and tap
   **Log the call**. The row says "1 of 14 answered" (11 POs, 3 overdue shipments). Call again, tap
   **Rest on time as planned** and log it: the calls drop from 3 to 2. **Issues** now counts 73. By curl:
   `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
   then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO** (the call's reply gives the full id). SCO's own REST API needs the admin user:

   ```bash
   curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004): its next lot to ship expires 4 Jan. **Pick plan**
   for 150 takes three lots and skips the lot with exactly 21 days left.
7. **Weather**: the recorded forecast has damp air from Tue 15 Dec 00:00 to Wed 16 Dec 06:00. On **Issues**,
   each damp-air issue lists three responses from SCO's workflow.
8. The **IRIS BI dashboard** in the menu opens without a second sign-in.

## How it works

![Packline's architecture in SCO](docs/architecture.png)

1. **Data**: setup loads the contest's CSV files into SCO; the forecast comes through an SCO pipeline.
2. **SCO KPIs and issues**: cubes feed 8 SCO KPIs; SCO's own KPI task raises and closes the lot and damp-air issues.
3. **Rules**: one Embedded Python package, `src/python/packline`, makes the plan. No AI model.
4. **Pages**: IRIS serves a REST API, the pages and a BI dashboard.

Why one SCO issue per lot: an issue KPI raises one per record (a lot), and SCO closes each by itself when
its lot ships or expires, as the floor picks lot by lot. The pages group them by expiry week.

## The four tasks

| Task | Try it |
|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check` |
| 4 Warehouse dashboard | [the BI dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

SCO parts (KPI files in `kpi/`):

- **Task 1**: cube `PacklineSupplierOTIF`; KPIs `SupplierOTIF`, `LatePOLines`.
- **Task 2**: `Packline.Lots`; when no lot can ship, `"lot": null` and why.
- **Task 3**: SCO Data Integration pipeline `src/di`; fit `src/python/packline/fit.py`; SOP `Packline.DampAirSOP`;
  cubes `PacklineDampAir`, `PacklineHumidity`; KPIs `WarehouseHumidityHigh` (issues), `OutdoorHumidityHigh`.
- **Task 4**: cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`,
  `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; IRIS BI dashboard in `src/dfi`.

How the numbers are worked out:

- **OTIF** (on time in full, KPI `SupplierOTIF`): of the 2,455 PO lines due before Fri 11 Dec, 1,989 (81.0%)
  arrived in full by the requested date. By the committed date: 58.8%.
- **Mark-down**: a lot with 21 days or fewer left cannot go to a store or a gift basket. Whether exactly
  21 days ships is not stated by the organisers: Packline says no, and a setting changes that.
- **When a short part arrives** (`cover.py`): a delivery's chance of coming on time is the share of its
  supplier's last 20 deliveries that did. Pages show the first day the gap is 90% likely filled.
- **Damp air**: three or more hours in a row at 60% humidity or more inside. For hours ahead, Packline warms
  the forecast's outdoor air to the coolest zone's temperature, a straight-line fit on outdoor temperature
  (sample sensor data; chocolate room 12 °C).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs up: OTIF showed 82, not 81.0. | `SupplierOTIF` reads the exact share from the cube. |
| SCO's KPI raised an issue for every damp hour. | The cube marks only each spell's first hour: one issue per spell. |
| Two runs of SCO's KPI task at once closed open lot issues. | Packline runs it one at a time; setup pauses SCO's own run. |
| The pipeline's DTL compiles only once its SCO target exists. | Setup defines `WeatherReading` first, then loads `src/di`. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated week of hourly humidity in four zones, in SCO's
custom object `ZoneReading`. A real sensor replaces the sample:
`curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"zone":"CANDY","time":"2026-12-11 07:00","humidity":52,"temperatureC":14.8}' localhost:52773/packline/zones/readings`
writes one reading.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind.

## More on setup

`setup.sh` checksums the CSV files and is safe to rerun. Options combine (`--live --today`).
Setup loads the data unjournaled, then turns journalling back on.
`./setup.sh --reset` stops Packline and deletes its IRIS data (`external/`).

`./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`). Check it with
`printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC`: it lists `packline 1.0.0`.

## Tests

Tests need Python 3; screen checks also Node.js 20.19+ (about 550 MB of packages and browser):

```bash
python3 -m pip install pytest && (cd src/ui && npm ci && npx playwright install --only-shell chromium)
./setup.sh --data-only && python3 -m pytest -q tests      # the rules on the CSV files, no Docker
./scripts/test-iris.sh                                    # ObjectScript tests in the container
./scripts/test-all.sh                                     # both, plus screen checks (--quick: a smoke run)
```

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml`, `./setup.sh --ipm`. Not yet in the registry | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

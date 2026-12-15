# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows each morning what to do first: late store orders, expired stock,
supplier calls, damp air and stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

Platform requirements:

- **An x86-64 (amd64) machine**: Linux, an Intel Mac, or Windows in a WSL2 shell with Docker Desktop.
- **Not supported: arm64**, such as Apple silicon Macs. SCO's arm64 image has no working Embedded Python.
- Docker with Compose v2, git, bash and curl. No sudo, no Node.js.
- About 6 GB of free disk, 2 GB of RAM for Docker, ports 52773 and 1972, internet on the first run.
- Other ports: `PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`, then use 8080 below.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Setup replays a forecast recorded on 10 Dec, so your numbers match the steps below; `./setup.sh --live` uses today's.

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).

`sam` can use Packline's pages, API and BI dashboard, not SCO's REST APIs or admin pages (`superuser`, password `SYS`).

![The plan page, served by SCO](docs/monday.png)

> Tested on Linux x86-64 (Docker 29) with SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The data stops on Fri 11 Dec 2026, so that Friday is "today" (`./setup.sh --today` uses the real date).

The **Plan** page is a list of **cards**, in the order to act. A card is one task:
one number, who does it and the next step. **Details** holds the rest. **Done** closes its
SCO issue; the damp-air card waits for its day ("Done from Tue 15 Dec").

**The mark-down card** shows "21,721 units to mark down this week" (17 lots).
Its Details give the larger figure: 64,569 units (52.6% of stock) can't reach stores in time.
That follows from the contest data's dates, not Sam's work:
95% of the stock in the contest data expires by Wed 27 Jan 2027.
Does a lot with exactly 21 days left ship? The organisers don't say; Packline says no, a setting changes it.

## Try it in 5 minutes (reviewer steps)

Figures from a plain `./setup.sh`; with `--live`, steps 3, 4 and 7 follow the real forecast.

1. **Plan**: card 1 reads "82 store orders late".
   **Short on the shelf** below it reads "104 short now", "4,530 on the way" and "94% likely in by Sat 12 Dec".
   Card 1's Details: the overdue Cocoa Ridge shipment is 40% likely by Saturday.
2. On card 2 (pull expired stock), tap **Done**: SCO closes its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed. Of the 72 issues, 66 are SCO's own (one per lot or damp spell).
4. **Suppliers**: log two calls to Prairie Crunch Snacks.
   - Before: the Plan says "3 suppliers to call". Prairie Crunch owes 14 answers (11 POs, 3 late shipments).
   - Call 1: tap **Call**, give PO 9c2e279b a new date, tap **Log the call**. The row says "1 of 14 answered".
   - Call 2: tap **Call**, choose **Rest on time as planned**, log it. All 14 are answered.
   - After: the Plan says "2 suppliers to call". **Issues** counts 73; Prairie Crunch's closed line says "14 of 14 answered" under Details.
   - By curl: `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
     then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO** (the call's reply gives the full id). SCO's own REST API needs the admin user:

   ```bash
   curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004): its next lot to ship expires 4 Jan.
   **Pick plan** for 150 takes three lots and skips the lot with exactly 21 days left.
7. **Weather**: damp air from Tue 15 Dec 00:00 to Wed 16 Dec 06:00; **Inside sensors** reads "Sample data".
   On **Issues**, each damp-air issue lists three responses from SCO's workflow.
8. The **IRIS BI dashboard** in the menu opens without a second sign-in.

## How it works

![Packline's architecture in SCO](docs/architecture.png)

1. **Data**: setup loads the contest's CSV files into SCO; the forecast comes through a pipeline.
2. **SCO KPIs and issues**: cubes feed 8 SCO KPIs; SCO's own KPI task raises and closes the issues, one per lot.
3. **Rules**: one Embedded Python package, `src/python/packline`, makes the plan. No AI model.
4. **Pages**: IRIS serves the REST API, pages and BI dashboard.

## The four tasks

| Task | Try it |
|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check` |
| 4 Warehouse dashboard | [the BI dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

SCO parts (KPIs in `kpi/`):

- **Task 1**: cube `PacklineSupplierOTIF`; KPIs `SupplierOTIF`, `LatePOLines`.
- **Task 2**: `Packline.Lots`. When no lot can ship: `"lot": null` and a `reason`.
- **Task 3**: pipeline `src/di`; fit `src/python/packline/fit.py`; SOP `Packline.DampAirSOP`;
  cubes `PacklineDampAir`, `PacklineHumidity`; KPIs `WarehouseHumidityHigh` (issues), `OutdoorHumidityHigh`.
- **Task 4**: cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`,
  `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; IRIS BI dashboard in `src/dfi`.

**About the pipeline**: SCO Community Edition has no Data Integration builder. Its wizard makes these
same four classes from CSV or SQL, not HTTP, so the forecast fetch writes a CSV file.

How numbers are worked out:

- **OTIF** (on time in full, KPI `SupplierOTIF`): of the 2,455 PO lines due before Fri 11 Dec, 1,989 (81.0%)
  arrived in full by the requested date. By the committed date: 58.8%.
- **When a short part arrives** (`cover.py`): a delivery's chance is its supplier's on-time share over its last 20.
- **Damp air**: 60% humidity or more inside, 3 hours in a row.
  The forecast gives outdoor air. Cold air dries out as it warms up indoors.
  So each hour is worked out at the coolest zone: chocolate room 12 °C.
  That temperature comes from the zone sensors, which are **sample data** (generated, not measured).
  The Weather page says "Sample data" until your own readings arrive (see below).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs up: OTIF showed 82, not 81.0. | `SupplierOTIF` reads the exact share from the cube. |
| SCO's KPI raised an issue for every damp hour. | The cube marks only each spell's first hour: one issue per spell. |
| Two runs of SCO's KPI task at once closed open lot issues. | Packline runs it one at a time; setup pauses SCO's own run. |
| The pipeline's DTL compiles only once its SCO target exists. | Setup defines `WeatherReading` first, then loads `src/di`. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated week of hourly humidity in four zones (SCO custom
object `ZoneReading`). Send a real reading with one line; the Weather page then counts it as yours:
`curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"zone":"CANDY","time":"2026-12-11 07:00","humidity":52,"temperatureC":14.8}' localhost:52773/packline/zones/readings`

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind.

## More on setup

- `setup.sh` checksums the CSV files and is safe to rerun.
- Setup loads the data unjournaled, then turns journalling back on.
- `./setup.sh --reset` stops Packline and deletes its IRIS data (`external/`).
- `./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`). Check it with
  `printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC`: it lists `packline 1.0.0`.

## Tests

The core check needs only Docker and Python 3 with pytest:

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # the rules on the CSV files
./scripts/test-iris.sh                                    # ObjectScript tests in the container
```

Screen checks are optional (Node.js 20.19+, about 550 MB): `cd src/ui && npm ci && npx playwright install --only-shell chromium`,
then `./scripts/test-all.sh` runs everything.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | Not claimed: `module.xml` works (`./setup.sh --ipm`); registry publishing pending | |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse, inside InterSystems
Supply Chain Orchestrator (SCO). Each morning it shows what to do first: late orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; Done closes it.

## Before you start

- **An x86-64 (amd64) machine**: Linux, an Intel Mac, or Windows in a WSL2 shell with Docker Desktop.
- **arm64 (Apple silicon): untested.** SCO's arm64 image lacks working Embedded Python; Docker would emulate the amd64 one.
- Docker with Compose v2, git, bash, curl; no sudo, no Node.js. 6 GB disk, 2 GB RAM, internet once.
- Free ports 52773 (web) and 1972 (superserver).
- For the tests: Python 3 with pytest (`pip install pytest`).

Setup checks the ports before downloading anything. If one is taken (another IRIS?), it stops and prints
a command with free ones, such as `PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`; then use 8080 below.

## Install

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Setup replays a forecast recorded 10 Dec, so numbers match the steps below; `--live` uses today's.

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).
SCO's REST APIs and admin pages need `superuser`, password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested on Linux x86-64, Docker 29, SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The data stops on Fri 11 Dec 2026, so that Friday is "today" (`--today`: the real date).

The **Plan** lists **cards** in order: one number, who acts, the next step.
**Details** holds the rest. **Done** closes the card's SCO issue.

**The mark-down card** shows "21,721 units to mark down this week" (17 lots) with 7 days or fewer left.
Under Details: 64,569 units (52.6% of stock) can't reach stores in time. Stores take only lots with more
than 21 days left, and 95% of the stock in the contest data expires by Wed 27 Jan 2027.
Only those 17 need action this week: their SCO issues are high severity, the other 37 low.

Does a lot with exactly 21 days left ship? The organisers don't say. Packline says no;
the **Settings** page (sidebar) changes it.

**Arrival chances.** "40% likely by Sat 12 Dec" on a late delivery comes from that supplier's past
deliveries, not other open orders: of its last 20, those that ran at least as late, and how many had
arrived by each day. Details shows a table: "2 of 5" means 2 of those 5 had arrived. Few cases, so a rough guide.

## Try it in 5 minutes (reviewer steps)

Figures from a plain `./setup.sh`. With `--live`, steps 3, 4 and 7 follow the real forecast.

1. **Plan**: card 1 reads "82 store orders late".
   **Short on the shelf** reads "104 short now", "4,530 on the way" and "94% likely in by Sat 12 Dec".
   Card 1's Details: the overdue Cocoa Ridge shipment is 40% likely by Saturday (table by day).
2. On card 2 (pull expired stock), tap **Done**: SCO closes its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed. Of the 72 issues, 66 are SCO's own (one per lot or damp spell).
   The candy-aisle damp issue says "Sample sensor data, not measured".
4. **Suppliers**: log two calls to Prairie Crunch Snacks.
   - Before: the Plan says "3 suppliers to call"; Prairie Crunch owes 14 answers.
   - Call 1: **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 answered".
   - Call 2: **Call**, **Rest on time as planned**, log it.
   - After: "2 suppliers to call". **Issues** counts 73; Prairie Crunch's line says "14 of 14 answered".
   - By curl: `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
     then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO** (the call's reply gives the full id), as the admin user:

   ```bash
   curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004): its next lot to ship expires 4 Jan.
   **Pick plan** for 150 takes three lots and skips the lot with exactly 21 days left.
7. **Weather**: damp air from Tue 15 Dec 00:00 to Wed 16 Dec 06:00; **Inside sensors** reads "Sample data".
   Each damp-air issue lists three responses from SCO's workflow.
8. **Warehouse dashboard** (menu) opens IRIS BI with no second sign-in. Top rows: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders. Supplier table: 1,989 of 2,455
   PO lines on time in full (Task 1's 81.0%), plus OTIF % per supplier. Damp hours: 24 on 15 Dec, 6 on 16 Dec. **Back to Packline** returns.

## How it works

![Packline's architecture in SCO](docs/architecture.png)

Containers: **sco** (with Packline inside), **webgateway** (port 52773), **weather-mock** (recorded forecast).

1. **Data in SCO.** Setup loads the CSV files; an hourly service in SCO's production adds the forecast.
2. **SCO watches.** Six IRIS BI cubes feed eight SCO KPIs. SCO opens an issue per lot to act on and per
   damp spell, and closes it when over. A damp-air issue starts an SCO workflow.
3. **Packline decides.** One Embedded Python package orders the day's tasks. No AI model.
4. **Sam acts.** Done closes the issue; a logged call writes the supplier's new date into SCO.

## The four tasks

| Task | Try it |
|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0) |

How numbers are worked out:

- **OTIF** (on time in full): of the 2,455 PO lines due before Fri 11 Dec, 1,989 (81.0%)
  arrived in full by the requested date (58.8% by the committed date).
- **Damp air**: 60% humidity or more inside (the **Settings** page changes it), 3 hours in a row. Outdoor air
  dries as it warms indoors, so each forecast hour is judged at the coolest zone, chocolate room 12 °C,
  fitted on **sample** (generated) sensor data.

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs: OTIF showed 82, not 81.0. | The OTIF KPI is a raw value from the cube. |
| SCO's KPI raised an issue per damp hour. | The cube marks each spell's first hour only. |
| Two KPI task runs at once closed lot issues. | One run at a time; setup pauses SCO's own. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated week of hourly humidity in four zones; every text from it
says "sample". A reading you send replaces that hour and counts as measured:
`curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"zone":"CANDY","time":"2026-12-11 07:00","humidity":52,"temperatureC":14.8}' localhost:52773/packline/zones/readings`

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: **Hourly checks** on Weather counts the production's errors by kind.

## More on setup

- Setup checksums the CSV files and is safe to rerun. Setup loads the data unjournaled, then turns journalling back on.
- `./setup.sh --reset` stops Packline and deletes its IRIS data (`external/`).
- `./setup.sh --ipm` installs with IPM from the repo folder (`module.xml`).

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # the rules on the CSV files
./scripts/test-iris.sh                                    # ObjectScript tests in the container
```

Screen checks (optional, Node.js 20.19+): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `./scripts/test-all.sh`.

## For developers

| Part | Where it lives (KPIs in `kpi/`) |
|---|---|
| Task 1 | cube `PacklineSupplierOTIF`; KPIs `SupplierOTIF`, `LatePOLines` |
| Task 2 | `src/cls/Packline/Lots.cls`, `src/python/packline/lots.py` |
| Task 3 | `src/di`, `src/python/packline/fit.py`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| Task 4 | dashboard `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |
| Plan | `src/python/packline/board.py`, `forecast.py` |

**The pipeline**: SCO CE's Data Integration wizard reads CSV or SQL, not HTTP, so the forecast fetch writes a CSV file.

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

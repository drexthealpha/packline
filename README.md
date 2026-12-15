# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse, inside InterSystems
Supply Chain Orchestrator (SCO). Each morning it shows what to do first: late orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; Done closes it.

## Before you start

- **An x86-64 (amd64) machine**: Linux, an Intel Mac, or Windows in a WSL2 shell with Docker Desktop.
- **arm64 (Apple silicon): untested**, emulating the amd64 image (SCO's arm64 one lacks working Embedded Python).
- Docker with Compose v2, git, bash, curl; no sudo, no Node.js. 6 GB disk, 2 GB RAM, internet once.
- Ports 52773 and 1972 free. If one is taken, setup prints a command with free ones
  (`PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`); then use 8080 below.

## Install

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).
SCO's REST APIs and admin pages need `superuser`, password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested on Linux x86-64, Docker 29, SCO CE 2026.1-1.7.3.

## Words used on the pages

- **Plan**: the first page, today's tasks in order. "Today" is Fri 11 Dec 2026, where the data stops.
- **Card**: one task on the Plan: one number, who acts, the next step. High (SCO's severity) first.
- **Details**: the fold under a card, with the reasons behind its number. **Done** closes its SCO issue.

## What data is real

- **Orders, stock, suppliers**: the contest data.
- **Weather**: a real api.weather.gov forecast, recorded on 10 Dec, or live (`--live`), for the
  coordinates in SCO's location data.
- **Humidity inside**: an estimate from the forecast, labelled so.
- **Zone sensors**: a generated week, labelled "sample". It opens no SCO issue; readings you send do.

## Try it in 5 minutes (reviewer steps)

Figures from a plain `./setup.sh` (recorded forecast). With `--live`, only the weather figures move:
card 2 (gone if no damp spell is forecast), the damp hours in steps 7 and 8, and the issue totals
in steps 3 and 4 (one damp-air issue per spell).

1. **Plan**: cards 1 and 2 are High (mark-down, damp air); card 3 reads "82 store orders late".
   Card 2 reads "about 94% humidity inside Tue 15 Dec, estimated from forecast".
   **Short on the shelf** reads "104 short now", "4,530 on the way" and "94% likely in by Sat 12 Dec".
   Card 3's Details: the overdue Cocoa Ridge shipment is 40% likely by Saturday.
2. On card 4 (pull expired stock), tap **Done**: SCO closes its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed. Of the 71 issues, 65 are SCO's own (one per lot or damp spell).
   The one damp-air issue is the forecast's; the sample sensor week raises none.
4. **Suppliers**: log two calls to Prairie Crunch Snacks.
   Before: "3 suppliers to call"; Prairie Crunch owes 14 answers.
   - **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 answered".
   - **Call** again, **Rest on time as planned**, log it.
   - After: "2 suppliers to call"; **Issues** counts 72; "14 of 14 answered".
   - By curl: `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
     then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO** as the admin user (the call's reply gives the full id):

   ```bash
   curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show the new `committedDeliveryDate`.
6. **Lots** opens on Gingerbread Cookies (PART004): its next shippable lot expires 4 Jan.
   **Pick plan** for 150 takes three lots and skips the lot with exactly 21 days left.
7. **Weather**: damp air from Tue 15 Dec 00:00 to Wed 16 Dec 06:00; **Inside sensors** reads "Sample data".
   The damp-air issue lists three responses from SCO's workflow.
8. **Warehouse dashboard** (menu) opens IRIS BI, no second sign-in. Top rows: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders. Supplier table: 1,989 of 2,455
   PO lines on time in full (Task 1's 81.0%), plus OTIF % per supplier. Damp hours: 24 on 15 Dec, 6 on 16 Dec. **Back to Packline** returns.

## Reading the Plan

**The mark-down card** shows "21,721 units to mark down this week" (17 lots) with 7 days or fewer left.
Its Details: 64,569 units (52.6% of stock) can't reach stores in time, as stores take only lots
with more than 21 days left and 95% of the stock in the contest data expires by Wed 27 Jan 2027.

A lot with exactly 21 days left doesn't ship (the organisers don't say);
the **Settings** panel (sidebar, or `#/settings`) changes that.

**Arrival chances** ("40% likely by Sat 12 Dec"): of the supplier's last 20 deliveries, 5 ran this late; 2 of those had arrived by Saturday.

## How it works

![Packline's architecture in SCO](docs/architecture.png)

SCO holds the data; IRIS BI cubes feed its KPIs, which raise the issues. Embedded Python orders
the day's tasks (no AI model). Done and logged calls write back to SCO.

## The four tasks

| Task | Try it |
|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: after setup, `"issuesRaised":0` and `"dampIssuesOpen":1` (setup raised it) |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0) |

- **OTIF** (on time in full): PO lines due before Fri 11 Dec that arrived in full by the requested date
  (81.0%; 58.8% by the committed date).
- **Damp air**: 60% humidity or more inside (a setting), 3 hours in a row. Each forecast hour is
  judged at the coolest zone, chocolate room 12 °C, fitted on the **sample** week: a placeholder.

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs: OTIF showed 82, not 81.0. | The OTIF KPI is a raw value from the cube. |
| SCO's KPI raised an issue per damp hour. | The cube marks each spell's first hour only. |
| Two KPI task runs at once closed lot issues. | One run at a time; setup pauses SCO's own. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated week in four zones, labelled "sample".
Three damp readings in a row, sent, raise that zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # "issuesRaised":1
```

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: **Hourly checks** (Weather page) counts the production's errors by kind.

## More on setup

- Safe to rerun. Setup loads the data unjournaled, then turns journalling back on.
- `--stop` stops Packline, keeping its data; `--start` brings it back (also after a reboot).
- `--reset` stops Packline and deletes its IRIS data (`external/`).
- `--ipm` installs with IPM from the repo folder (`module.xml`); `--today` uses the real date.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # Python 3 with pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript, in the container
```

Screen checks need Node.js 20.19+ (`cd src/ui && npm ci && npx playwright install --only-shell chromium`); then `./scripts/test-all.sh`.

## For developers

| Part | Where it lives (KPIs in `kpi/`) |
|---|---|
| Task 1 | cube `PacklineSupplierOTIF`; KPIs `SupplierOTIF`, `LatePOLines` |
| Task 2 | `src/cls/Packline/Lots.cls`, `src/python/packline/lots.py` |
| Task 3 | `src/di`, `src/python/packline/zones.py`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| Task 4 | dashboard `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |
| Plan | `src/python/packline/board.py`, `forecast.py` |

**Built pages**: `src/web` is committed so installing needs no Node.js. pytest checks its
`build-stamp.json` against the `src/ui` source hash (`tests/test_ui.py`); `npm run check:build` rebuilds and compares every file.

**The pipeline**: SCO CE's Data Integration wizard reads CSV or SQL, not HTTP, so the forecast is written to a CSV file.

**Third-party UI**: `src/ui/src/components/ui` (about 2,800 lines) is from [shadcn/ui](https://ui.shadcn.com)
on Radix UI (both MIT; licence in that folder).

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | `src/python/packline/zones.py`, `docs/DATASET.md`, `Zones.cls`; Weather page | + |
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

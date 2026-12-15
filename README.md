# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse, inside InterSystems
Supply Chain Orchestrator (SCO). Each morning it shows what to do first: late orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; Done closes it.

## Before you start

- **An x86-64 (amd64) machine**: Linux, an Intel Mac, or Windows in a WSL2 shell with Docker Desktop.
- **arm64 (Apple silicon): untested**, emulating the amd64 image (SCO's arm64 one lacks working Embedded Python).
- Docker with Compose v2, git, bash, curl; no sudo, no Node.js. 6 GB disk, 2 GB RAM, internet once.
- Ports 52773 and 1972 free, or setup prints a command with free ones
  (`PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`).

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

- **Plan**: today's tasks in order, High (SCO's severity) first. A **card** is one task: one number,
  who acts, the next step; **Details** gives the reasons; **Done** closes its SCO issue.
- **Short on the shelf**: the table under the cards: parts this week's store orders need beyond stock that can still ship.
- **The expiry figures** (stores take a lot only while it has more than 21 days left):
  **expired: 5,091 units**, to pull; **expire within 21 days: 64,569 units (52.6% of stock)**, too late
  for stores; **of those, 21,721 expire within 7 days**: mark them down this week.

## What data is real

- **Orders, stock, suppliers**: the contest's snapshot, which stops on Fri 11 Dec 2026: "today" on every page.
- **Weather**: a real api.weather.gov forecast for the warehouse in SCO. Sam picks **Live (updated every hour)**
  or **Recorded 10 Dec forecast** in the **Settings** panel (sidebar, or `#/settings`); a badge says which.
  Setup starts on the recording, so reviewers get the figures below. With no damp spell ahead, the Plan
  says so where the damp-air card was ("No damp air forecast for the next 7 days").
- **Humidity inside**: forecast air at the **chocolate room set point, 12 °C**, the coolest room (a setting;
  `PACKLINE_SET_POINT_C` in `packline.env`), labelled an estimate.
- **Zone sensors**: a generated week, labelled "sample": no SCO issue, no calibration. Sent readings do both.

## Try it in 5 minutes (reviewer steps)

Figures from a plain `./setup.sh` (the recorded forecast). With `./setup.sh --live` only the damp-air
figures move: that card, steps 7 and 8, and the issue counts.

1. **Plan**: cards 1 and 2 are High (mark-down, damp air).
   Card 2 reads "about 94% humidity inside, estimated at 12 °C set point"; Details: "estimated from forecast at the 12 °C set point".
   Its Done button reads "Mark done from Tue 15 Dec", when the spell starts.
   Card 3 reads "82 store orders late".
   Card 3's Details: 31 of them wait on Candy Canes, "94% likely in by Sat 12 Dec", counting the overdue Cocoa Ridge shipment as "40% likely by Sat 12 Dec".
   **Short on the shelf** reads "104 short now" and "4,530 on the way" for Candy Canes.
2. On card 4 (pull expired stock), tap **Done**: SCO closes its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed. Of the 71 issues, 65 are SCO's own (one per lot or damp spell).
4. **Suppliers**: "3 suppliers to call"; Prairie Crunch owes 14 answers.
   - **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 answered".
   - **Call** again, **Rest on time as planned**, log it: "14 of 14 answered", "2 suppliers to call", 72 issues.
   - By curl: `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
     then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO** as the admin user:

   ```bash
   curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show the new `committedDeliveryDate`.
6. **Lots** opens on Gingerbread Cookies (PART004): its next shippable lot expires 4 Jan.
   **Pick plan** for 150 takes three lots, skipping the lot with exactly 21 days left.
7. **Weather**: damp air from Tue 15 Dec 00:00 to Wed 16 Dec 06:00; **Inside sensors** reads "Sample data".
   The damp-air issue lists three responses from SCO's workflow.
8. **Warehouse dashboard** (menu) opens IRIS BI, no second sign-in. Top rows: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders. Supplier table: 1,989 of 2,455
   PO lines on time in full (Task 1's 81.0%). Damp hours: 24 on 15 Dec, 6 on 16 Dec. **Back to Packline** returns.

**Arrival chances**: "40% likely by Sat 12 Dec": of the supplier's last 20 deliveries, 5 ran this late and 2 of those arrived by then.

## How it works

![Packline's architecture in SCO](docs/architecture.png)

SCO holds the data; IRIS BI cubes feed its KPIs, which raise the issues. Embedded Python orders
the day's tasks (no AI model). Done and calls write back to SCO.

## The four tasks

| Task | Try it |
|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: after setup, `"issuesRaised":0` and `"dampIssuesOpen":1` (setup raised it) |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0) |

- **OTIF** (on time in full): PO lines due before Fri 11 Dec that arrived in full by the requested date
  (81.0%; 58.8% by the committed date). Percentages show one decimal (SCO's rounded 53 is kept as `scoValue`).
- **Lot dates** (also the answer's `dates` field): `lastShipDate`, the last day a lot can go to stores
  (over 21 days left); `removalDate`, the day after.
- **Damp air**: 60% humidity or more inside (a setting) for 3 hours, at the set point. Sent readings with
  temperatures calibrate a zone after 12 hours (`src/python/packline/fit.py`).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs: OTIF showed 82, not 81.0. | The OTIF KPI is a raw value from the cube. |
| SCO's KPI raised an issue per damp hour. | The cube marks each spell's first hour only. |
| Two KPI task runs at once closed lot issues. | One run at a time; setup pauses SCO's own. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated sample week in four zones. Three damp readings sent in a row raise that zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # "issuesRaised":1
```

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's last fold,
"Hourly check", counts the production's errors by kind.

## More on setup

- Safe to rerun. Setup loads the data unjournaled, then turns journalling back on.
- `--stop` stops Packline, keeping its data; `--start` restarts it.
- `--reset` stops Packline and deletes its IRIS data (`external/`).
- `--ipm` installs with IPM from the repo folder (`module.xml`); `--today` uses the real date.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # Python 3 with pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript, in the container
```

Optional, for the screens only: Node.js 20.19+ and Playwright
(`cd src/ui && npm ci && npx playwright install --only-shell chromium`); then `./scripts/test-all.sh`.

## For developers

| Part | Where it lives (KPIs in `kpi/`) |
|---|---|
| Task 1 | cube `PacklineSupplierOTIF`; KPIs `SupplierOTIF`, `LatePOLines` |
| Task 2 | `src/cls/Packline/Lots.cls`, `src/python/packline/lots.py` |
| Task 3 | `src/di`, `src/python/packline/zones.py`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| Task 4 | dashboard `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |
| Plan | `src/python/packline/board.py`, `forecast.py` |

**Built pages**: `src/web` is committed, so installing needs no Node.js (`tests/test_ui.py` checks it is current).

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
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, last fold | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

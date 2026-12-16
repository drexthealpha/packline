# Packline

**TL;DR** Packline is a plan page for Sam, who runs the CrunchCo warehouse, built inside InterSystems
Supply Chain Orchestrator (SCO). It lists late orders, expiring stock, supplier calls and damp air,
most urgent first. Run it with `./setup.sh` (Docker, about 2 minutes).

![The plan page](docs/monday.png)

## Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline.

- **21,721 units to mark down this week.** He marks them down.
- **Damp air from Tuesday, an estimated 94% humidity inside.** He has the dock doors shut and candy covered.
- **82 store orders are late.** Dispatch ships the ready ones. Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.

The judges ask about a Monday; here it is Friday, where the task's data stops, as the organiser allows.

## How it works

![Architecture](docs/architecture.png)

- **Weather in:** an interoperability pipeline in SCO's production (HTTP business operation, BPL, DTL) writes an SCO custom object.
- **Issues:** IRIS BI cubes feed 8 SCO Business KPIs; three raise SCO issues (lots, damp air). BPL processes add next steps to those and to supplier calls.
- **Inside air:** estimated from the forecast until a meter or sensor reading replaces it.
- **Write-back:** Embedded Python rules order the tasks; pages close SCO issues, write call dates back.

## Install

- **x86-64 (amd64)**: Linux, Intel Mac, Windows (WSL2). **arm64** (Apple silicon): Docker emulates the amd64 image, untested; SCO's own arm64 image has a known Python fault ([SCO bug #41](https://github.com/intersystems-community/sco-bug-reports/issues/41)), so Embedded Python there is unchecked.
- Docker Compose v2, git, bash, curl; no sudo; 2 GB RAM; internet once.
- Disk: 4.3 GB of images plus 1 GB free. On a fresh clone setup peaks at 918 MB and 751 MB stays installed (mostly SCO's own first start); setup checks first.
- Ports 52773 and 1972, the latter for this computer only (setup suggests free ones: `PACKLINE_WEB_PORT=8080 ./setup.sh`).

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo`.
SCO admin: `superuser`, password in `.admin-password` (not the image's `SYS`).

## Try it: Sam's morning in 8 steps

Figures from a plain `./setup.sh`, not `--live`.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   - Card 2 reads "Estimated 94% humidity inside".
2. **Open card 3's Details** (late store orders).
   - "The other 31 wait on Candy Canes (12 ct)", "94% likely in by Sat 12 Dec".
   - Under **More about this**: the overdue Cocoa Ridge shipment alone is "62% likely by Mon 14 Dec".
   - The **Short on the shelf** table reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tap Done on card 4** (pull expired stock), then open **Issues**.
   - Tap **Show all ..., closed too**: the pull task shows Closed.
   - Most are SCO's own (one per expiring lot); the rest are plan tasks.
4. **Call a supplier.** On **Suppliers**, tap **Call** for Prairie Crunch Snacks.
   - Open **10 more orders**, give the 5 Dec PO ($450) a new date, **Log the call**: "1 of 14 orders answered".
   - **Call** again, **Rest on time as planned**: "14 of 14 orders answered".

   ![Call](docs/call.png)
5. **See the date in SCO**: the last two commands in **For reviewers who prefer commands**, just below.
6. **Pick stock.** **Lots** opens on Gingerbread Cookies, next lot 4 Jan.
   - **Pick plan** for 150: three lots, skipping one with 21 days left.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   - **Type in a meter reading**: Candy aisle, 58, **Save the reading**: **Readings inside** marks it "your meter reading".

   ![Weather](docs/weather.png)
8. Open **Warehouse dashboard** (sidebar): IRIS BI, no second sign-in.
   - Stock: 21,721 to mark down this week; 64,569 can't reach stores in time, 52.6% of stock.
   - Orders: 82 late store orders.
   - Suppliers: 1,989 of 2,455 PO lines on time in full (Task 1's 81.0%).
   - Damp hours: 21 on 15 Dec, 4 on 16 Dec.
   - **Back to Packline** returns.

   ![Dashboard](docs/dashboard.png)

<details>
<summary>For reviewers who prefer commands</summary>

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done
curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"ref":"9c2e279b","date":"2026-12-17"}' localhost:52773/packline/suppliers/SUP-0005/call
curl -s -u "superuser:$(cat .admin-password)" localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
```

</details>

## What the figures mean

- **Expiry** (stores take only lots with over 21 days left): **expired: 5,091 units**, to pull;
  **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores; **of those, 21,721
  expire within 7 days**: mark them down this week.
- **On time in full (OTIF)**: a PO line due before Fri 11 Dec that came in full by the requested date.
- **Humidity inside**: outdoor air gets much damper once cooled to the chocolate room's 12 °C (the cool end of
  Callebaut's 12 to 18 °C): about 94% on Tuesday, over the 65% candy can stand (Global Cold Chain Alliance).
  No dehumidifier is assumed. Both are settings, which the sample readings follow; a meter reading counts over it.
- **Arrival chances**: from each supplier's past lateness.

## What data is real

- **Weather**: the contest data ends Fri 11 Dec, so by default a real National Weather Service forecast
  issued 10 Dec for the warehouse is moved onto the contest week. Live uses today's forecast:
  **Settings** panel (sidebar, or `#/settings`); with no damp spell ahead the Plan says "No damp air forecast for the next 7 days".

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline) | `src/dfi`: pivots on cubes `PacklineSupplierOTIF`, `PacklineHumidity`; tiles from IRIS BI KPI `Packline/Warehouse` |

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds a percentage KPI up to a whole number (81.0% showed as 82%). | `SupplierOTIF` is a plain-number KPI on the cube's one-decimal `otifPct`. |
| One damp spell raised an issue per hour. | The cube marks only its first hour. |
| The Data Integration wizard's REST API source is switched off. | Built in SCO's production by hand: HTTP business operation, BPL, DTL. |

## Own dataset and Community Idea

**Own dataset**: see the Bonus Table. Real readings raise a zone's issue (samples never do), e.g.:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error statistics for a production
(status "Community Opportunity" on the live page, read 15 Dec 2026), for the hourly weather check.
On Weather Sam reads "Working", so the damp-air warning is current, or "Not working", so it rests on an
older forecast: he presses **Check the forecast now**, and tells IT if it fails again (counts on **For IT**).

## More on setup

Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep data, even after `docker kill` (`scripts/test-restart.sh`); `--reset` deletes it.

`--today` uses the server's date; `--ipm` is an optional local IPM install of `module.xml` (nothing published).

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript
```

`test-iris.sh` uses an IRIS terminal (`iris session -B`), so signed-in browsers never block it.

Optional, the screens (Node.js 20.19+, Playwright): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `./scripts/test-all.sh`.

<details>
<summary>How the numbers are worked out</summary>

- **Humidity inside:** Card 2's Details: "outdoor air (dew point up to 11.1 °C) reaches about 94% at the chocolate room's 12 °C" (Magnus formula),
  with the air replaced 1.5 times an hour (US EPA average).
- **Arrival chances:** empirical Bayes (beta-binomial). Held-out Brier score (lower is better) 0.264 to 0.173 for overdue
  shipments, 0.056 unchanged otherwise.

</details>

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | [`docs/DATASET.md`](docs/DATASET.md), `sample-data/`: lot number and bin for all 120 lots, written into SCO's inventory (read by card 2 (damp air) and **Lots**); 4 zones; 468 generated hourly zone readings in SCO's `ZoneReading`, on **Weather** | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | Not claimed: no package is published | |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772), marked Community Opportunity. `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

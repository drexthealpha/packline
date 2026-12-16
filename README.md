# Packline

**TL;DR** Packline is a morning plan for Sam, who runs the CrunchCo warehouse, built inside InterSystems
Supply Chain Orchestrator (SCO). It lists late orders, expiring stock, supplier calls and damp air,
most urgent first. Run `./setup.sh` (Docker: about 3 minutes, after SCO's 4.3 GB image downloads once).

**Known limits:** x86-64 only; Apple silicon emulation is untested ([SCO bug #41](https://github.com/intersystems-community/sco-bug-reports/issues/41) breaks Embedded Python in SCO's arm64 image). The IPM package is not on the registry; `./setup.sh --ipm` installs it from the clone.

![The plan page](docs/monday.png)

## Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline.

- **21,721 units to mark down this week.** He marks them down.
- **Damp air from Tuesday, an estimated 94% humidity inside.** He has the dock doors shut and candy covered.
- **82 store orders are late.** Dispatch ships the ready ones. Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.

Friday is Packline's today: the data ends then. **See Mon 14 Dec**, below the Plan's cards, shows Monday.

## How it works

![Architecture](docs/architecture.png)

- **Data in:** two SCO Data Integration pipelines: **Weather** (the forecast) and **Readings** (sensor files, meter readings).
- **Issues:** 8 SCO KPIs measure the data; three raise SCO issues, each with three options.
- **Changes go back into SCO:** closed issues, new dates (with Undo), purchase orders.
- **Sam decides in SCO:** Done, or **Choose** on **Issues**, records his choice on the SCO issue.

## Install

- Linux, Intel Mac or Windows (WSL2) on x86-64.
- Docker Compose v2, git, bash, curl; no sudo; 2 GB RAM; internet once.
- Disk: the 4.3 GB image plus 1 GB free (setup peaks at 918 MB, 751 MB stays installed); setup checks first.
- Ports 52773 and 1972, local only (`PACKLINE_WEB_BIND=0.0.0.0` opens 52773 to your network); setup suggests free ones: `PACKLINE_WEB_PORT=8080 ./setup.sh`.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # first run: the 4.3 GB download (5 to 20 minutes), then about 3 minutes
```

Open **http://localhost:52773/packline/**, sign in as `sam`, password `packline-demo`.
SCO admin: `superuser`, password in `.admin-password`.

## Try it: Sam's morning in 8 steps

Figures are from a plain `./setup.sh`, not `--live`.
**The walk changes the data.** To get the starting figures back, run `./setup.sh --reset`, then `./setup.sh`.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   - Card 2 reads "Estimated 94% humidity inside".
2. **Open card 3's Details** (late store orders).
   - "The other 31 wait on Candy Canes (12 ct)", "94% likely in by Sat 12 Dec".
   - The **Short on the shelf** table reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tap Done on card 4** (pull expired stock), then open **Issues** under **More**.
   - Tap **Show all**. The pull task now shows Closed.
   - Most are lot issues: SCO raises one per lot from Packline's stock KPIs. The rest are plan tasks.
4. **Call a supplier.** On **Suppliers**, tap **Call** for Prairie Crunch Snacks.
   - Open **10 more orders**, give the 5 Dec PO ($450) a new date and press **Log the call**. The panel reads "1 of 14 open orders answered".
   - Tap **Call** again and press **All others on time**, then **Log the call**. The panel then reads "14 of 14 open orders answered".

   ![Call](docs/call.png)
5. **See the date in SCO** with the last two commands below.
6. **Pick stock.** **Lots** opens on Gingerbread Cookies, next lot 4 Jan.
   - **Pick plan** for 150 uses three lots and skips one with 21 days left. For 500, **Order the 267 short** places a purchase order in SCO.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   - Under **Type in a meter reading**, choose Candy aisle, type 58 and press **Save the reading**. **Readings inside** marks it "your meter reading".

   ![Weather](docs/weather.png)
8. Open **Warehouse dashboard** (sidebar): no second sign-in.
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
- **On time in full**: a PO line due before Fri 11 Dec that came in full by the requested date.
- **Humidity inside**: estimated from the forecast, about 94% on Tuesday at the chocolate room's 12 °C (Callebaut: 12 to 18 °C),
  over candy's 65% (Global Cold Chain Alliance), with no dehumidifier assumed.
- **Your readings come first:** once a zone has readings, every page shows the measured figure first and rates the warning by it.

## What data is real

- **Weather**: the contest data ends Fri 11 Dec, so a real National Weather Service forecast
  issued 10 Dec for the warehouse is moved onto the contest week. Live uses today's forecast:
  **Use today's live forecast** on **Weather**, or the **Settings** panel (sidebar, or `#/settings`). With no damp spell ahead the Plan says "No damp air forecast for the next 7 days".
- **Readings inside, lot numbers, bins**: generated samples, labelled as samples; they never count.

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline) | `src/dfi`: pivots on the KPIs' cubes |

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounded the 81.0% KPI up to 82%. | `SupplierOTIF` is a plain-number KPI, one decimal. |
| One damp spell raised an issue per hour. | The cube marks only its first hour. |
| SCO's Data Integration wizard cannot read from the web. | The wizard's own parts (`src/di`), plus a step that fetches the forecast. `scripts/sco-data-integration.sh` lists both pipelines. |

## Own dataset and Community Idea

**Own dataset**: readings you send can raise a zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

or as a sensor file (listed under **Sensor files** on **Weather**):

```bash
printf 'zone,time,humidity\nCOOKIE,2026-12-11 08:00,72\nCOOKIE,2026-12-11 09:00,72\nCOOKIE,2026-12-11 10:00,72\n' > readings.csv
docker compose cp readings.csv sco:/external/readings-in/
```

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error counts for a production
(status "Community Opportunity" on the live page, read 15 Dec 2026), for the hourly weather check.
Weather says "Working", so the damp-air warning is current, or "Not working", so it rests on an
older forecast: Sam presses **Check the forecast now** (counts on **For IT**).

## More on setup

Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep the data (even after `docker kill`); `--reset` deletes it.

`--today` uses the server's date; `--ipm` installs by IPM (`zpm "packline test -only"` tests it). Built pages (`src/web`) are committed: no Node.js needed.

## Tests

```bash
python3 -m pip install pytest
./setup.sh --data-only && python3 -m pytest -q tests      # no Docker
./scripts/test-iris.sh                                    # ObjectScript
```

The tests pass before or after the walk, put your data back and leave no new production error (`scripts/production-errors.sh`). Open browsers never block them (`iris session -B`).

Optional screen checks (Node.js 20.19+, Playwright): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `./scripts/test-all.sh`.

<details>
<summary>How the numbers are worked out</summary>

- **Humidity inside:** leaking outdoor air keeps its moisture, and cooler air holds less (Magnus formula); air is replaced 1.5 times an hour (US EPA).
- **Arrival chances:** past deliveries in by each day, pulled towards all suppliers' average when few (empirical Bayes).
  Error on held-back deliveries (Brier score): 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.

</details>

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | [`docs/DATASET.md`](docs/DATASET.md): lot numbers and bins for 120 lots in SCO's inventory; 468 sample zone readings | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772). `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| Not claimed | IPM, BI Visualization, Online Demo, Find a Bug, Survey, Articles, Video | |

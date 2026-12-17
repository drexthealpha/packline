# Packline

**TL;DR** Packline is a morning plan for Sam, who runs the CrunchCo warehouse, built inside InterSystems
Supply Chain Orchestrator (SCO). It lists late orders, expiring stock, supplier calls and damp air,
most urgent first. Run `./setup.sh` (Docker: about 3 minutes, after SCO's 4.3 GB image downloads once).

**Known limits:** x86-64 only; Apple silicon emulation is untested ([SCO bug #41](https://github.com/intersystems-community/sco-bug-reports/issues/41) breaks Embedded Python in SCO's arm64 image). The IPM package is not on the registry; `./setup.sh --ipm` installs it from the clone.

![The plan page](docs/monday.png)

## Before you start

- Packline treats Friday 11 December as today: the contest data ends then. **See Mon 14 Dec**, under the Plan's cards, shows Monday.
- Some steps change figures that later steps quote. `./setup.sh --reset`, then `./setup.sh`, starts over.
- Each card on the Plan is a **Plan task**. Its **Done** button closes its SCO issues. On **Issues**, **Choose** records one of SCO's responses.

## Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline.

- **21,721 units to mark down this week.** He marks them down.
- **Damp air from Tuesday, an estimated 94% humidity inside.** He has the doors shut and candy covered.
- **82 store orders are late.** Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.

## How it works

![Architecture](docs/architecture.png)

- **Data in:** SCO Data Integration pipelines **Weather** and **Readings** run in SCO's production beside its Bulk Upload: business service, field mapping (DTL), process (BPL) saving the SCO object.
- **Issues:** of 8 SCO KPIs, three raise SCO issues, each with three options.
- **Changes go back into SCO:** closed issues, new dates (undoable), purchase orders.
- **Rules inside IRIS:** `board.py`, `packweek.py` and `forecast.py` run as Embedded Python from the ObjectScript classes `Packline.Board` and `Packline.Actions`.

## Install

- Linux, Intel Mac or Windows (WSL2), with Docker Compose v2, git, bash and curl; no sudo; 2 GB RAM; internet once.
- Disk: the 4.3 GB image plus 1 GB free (setup peaks at 918 MB, 751 MB stays installed).
- Ports 52773 and 1972, local only (`PACKLINE_WEB_BIND=0.0.0.0` opens 52773 to the network); setup suggests free ones: `PACKLINE_WEB_PORT=8080 ./setup.sh`.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh
```

Open **http://localhost:52773/packline/**, sign in as `sam`, password `packline-demo`.

## Try it: Sam's morning in 8 steps

Figures are from a plain `./setup.sh`, not `--live`.

1. **Read the plan.** Card 1 (mark-down) is High.
   - Card 5 (damp air) is a Watch: it reads "Estimated 94% humidity inside".
2. **Open card 2's Details** (late store orders).
   - "The other 31 wait on Candy Canes (12 ct)", "94% likely in by Sat 12 Dec".
   - The **Short on the shelf** table reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tap Done on card 3** (pull expired stock), then open **Issues** under **More**.
   - Tap **Show all**: the pull task shows Closed.
   - Most are lot issues: SCO raises one per lot from Packline's stock KPIs. The rest are plan tasks.
4. **Call a supplier.** On **Suppliers**, tap **Call** for Prairie Crunch Snacks.
   - Open **10 more orders**, give the 5 Dec PO ($450) a new date and press **Log the call**: "1 of 14 answered".
   - **Call** again, **All others on time**, **Log the call**: "14 of 14 answered".

   ![Call](docs/call.png)
5. **See the date in SCO** with the last two commands after step 8.
6. **Pick stock.** **Lots** opens on Gingerbread Cookies, next lot 4 Jan. It can go to stores until its last ship date, Sun 13 Dec.
   - **Pick plan** for 150 uses three lots and skips one with 21 days left. For 500, **Order the 267 short** places a purchase order in SCO.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   - Under **Type in a meter reading**, choose Candy aisle, type 58 and press **Save the reading**. The **Readings inside** table marks it "your meter reading".
   - The damp-air card now shows "Measured 58% in the candy aisle". That is under 65%, so the deadline stays Tue 15 Dec, 03:00.

   ![Weather](docs/weather.png)
8. Open **Warehouse dashboard** (sidebar): no second sign-in.
   - Stock: 21,721 to mark down this week; 64,569 can't reach stores in time, 52.6% of stock.
   - Orders: 82 late store orders.
   - Suppliers: 1,989 of 2,455 PO lines on time in full (Task 1's 81.0%).
   - Damp hours: 21 on 15 Dec, 4 on 16 Dec.
   - **Back to Packline** returns.

   ![Dashboard](docs/dashboard.png)

**For reviewers who prefer commands:**

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done
curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"ref":"9c2e279b","date":"2026-12-17"}' localhost:52773/packline/suppliers/SUP-0005/call
curl -s -u "superuser:$(cat .admin-password)" localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
```

## What the figures mean

- **Expiry** (stores take only lots with over 21 days left): **expired: 5,091 units**, to pull;
  **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores; **of those, 21,721
  expire within 7 days**: mark them down this week.
- **On time in full**: a PO line due before Fri 11 Dec that came in full by the requested date.
- **Humidity inside**: estimated from the forecast, about 94% on Tuesday at the chocolate room's 12 °C (Callebaut: 12 to 18 °C),
  over candy's 65% (Global Cold Chain Alliance). It assumes outdoor air gets in and no dehumidifier runs; a reading replaces it.
  Alone, it is a Watch, not High.

## What data is real

- **Weather**: a real National Weather Service forecast issued 10 Dec for the warehouse,
  moved onto the contest week, as the contest data ends Fri 11 Dec. Live uses today's forecast:
  see the **Settings** panel (sidebar, or `#/settings`). With no damp spell ahead the Plan says "No damp air forecast for the next 7 days".
- **Sample readings inside, lot numbers, bins**: generated, labelled samples; they never count.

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
| SCO's Data Integration has no web source. | An HTTP business operation fetches the forecast (`scripts/sco-data-integration.sh`). |

## Own dataset and Community Idea

**Own dataset**: send three damp candy aisle readings:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T05:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T06:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T07:00","humidity":72}]'
```

or as a file (**Sensor files** on **Weather**), which loads within 10 seconds:

```bash
printf 'zone,time,humidity\nCANDY,2026-12-11 05:00,72\nCANDY,2026-12-11 06:00,72\nCANDY,2026-12-11 07:00,72\n' > readings.csv
docker compose cp readings.csv sco:/external/readings-in/
```

Then check:

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

Either way, the damp-air card reads "Measured 72% in the candy aisle" and is High, titled "Damp air now". The card, the candy aisle's SCO issue and **Weather** say to act now. The dashboard adds 3 damp hours on 11 Dec.

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error counts for a production
(status "Community Opportunity" on the live page, read 15 Dec 2026), for the hourly weather check.
Weather says "Working" when the damp-air warning is current, or "Not working" when it rests on an
older forecast; then Sam presses **Check the forecast now**. **For IT** shows the counts.

## More on setup

Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep the data; `--reset` deletes it.

`--today` uses the server's date. Built pages (`src/web`) are committed, so no Node.js.
After changing `src/ui`, run `npm ci && npm run build` there (Node.js 20.19+), then `./setup.sh`.

## Tests

```bash
python3 -m venv .venv && .venv/bin/pip install pytest   # Ubuntu: needs python3-venv
./setup.sh --data-only && .venv/bin/python -m pytest -q tests      # no Docker, 20 s
./scripts/test-iris.sh                                    # ObjectScript, stack running, 2-3 min
```

They restore your data, ignoring open browsers (`iris session -B`).

Optional screen checks (Node.js 20.19+, Playwright): `scripts/test-all.sh`.

<details>
<summary>How the numbers are worked out</summary>

- **Arrival chances:** past deliveries in by each day, pulled towards all suppliers' average when few (empirical Bayes).
  Error on held-back deliveries (Brier score): 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.

</details>

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | [`docs/DATASET.md`](docs/DATASET.md): lot numbers and bins in SCO's inventory; sample zone readings | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772). `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |

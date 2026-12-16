# Packline

**TL;DR** Packline is a plan page for Sam, who runs the CrunchCo warehouse, built inside InterSystems
Supply Chain Orchestrator (SCO). It lists late orders, expiring stock, supplier calls and damp air,
most urgent first. Run it with `./setup.sh` (Docker, about 2 minutes).

![The plan page, served by SCO](docs/monday.png)

## Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline. Three things stand out:

- **21,721 units to mark down this week.** Too late for stores: he marks them down.
- **Damp air from Tuesday, about 94% humidity inside.** He has the dock doors kept shut and candy covered.
- **82 store orders are late.** Dispatch ships the ready ones. Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.

## How it works

![Architecture](docs/architecture.png)

- **Weather in:** an SCO Data Integration pipeline with an HTTP business operation.
- **Issues:** IRIS BI cubes feed 8 SCO Business KPIs; two raise issues per expiring lot or damp spell; three BPL processes pick next steps.
- **Inside air:** estimated from the forecast until a meter or sensor reading replaces it.
- **Write-back:** Embedded Python rules (no AI) order the tasks; the pages close SCO issues and save a call's dates in SCO.

## Install

- **x86-64 (amd64)**: Linux, Intel Mac, Windows (WSL2). **arm64: untested** (emulated; Embedded Python fails in SCO's arm64 image).
- Docker Compose v2, git, bash, curl; no sudo; 2 GB RAM; internet once.
- Disk: 4.3 GB of images plus 1 GB free. On a fresh clone setup peaks at 917 MB and 741 MB stays installed; setup checks first.
- Ports 52773 and 1972 (setup suggests free ones: `PACKLINE_WEB_PORT=8080 ./setup.sh`).

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo`.
SCO admin: `superuser`/`SYS`.

## Try it: Sam's morning in 8 steps

Figures from a plain `./setup.sh`, not `--live`.

Task cards show their number at the top left; **Details** sits under each card's "Next:" line.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   Card 2 reads "about 94% humidity inside"; Details say how, and **Precautions taken** notes them in SCO.
2. **See why orders are late.** Card 3's Details: "The other 31 wait on Candy Canes (12 ct)", "94% likely in by Sat 12 Dec".
   Under **More about this**, the overdue Cocoa Ridge shipment alone is "62% likely by Mon 14 Dec".
   The **Short on the shelf** table below the cards reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tick off a task.** On card 4 (pull expired stock), tap **Done**. In **Issues** (left sidebar; **Menu** on a phone),
   the green **Show all ..., closed too** link above the list shows it closed.
   Most are SCO's own (one per expiring lot); the rest are plan tasks.
4. **Call a supplier.** On **Suppliers**, in the Prairie Crunch Snacks row, tap **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 orders answered".
   **Call** again, **Rest on time as planned**: "14 of 14 orders answered".

   ![The call, in the supplier's panel](docs/call.png)
5. **See the date in SCO.** The PO holds the new date (commands below).
6. **Pick stock.** **Lots** opens on Gingerbread Cookies, next lot 4 Jan.
   **Pick plan** for 150: three lots, skipping one with 21 days left.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   **Type in a meter reading**: Candy aisle, 58, **Save the reading**; **Readings inside** marks it "your meter reading".

   ![Weather, with a meter reading typed in](docs/weather.png)
8. **See the week.** **Warehouse dashboard** (low in the left sidebar) opens IRIS BI, no second sign-in: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders; 1,989 of 2,455 PO lines on time
   in full (Task 1's 81.0%), worst on time first: Prairie Crunch Snacks (Cocoa Ridge is called first: an overdue short item). Damp hours: 21 on 15 Dec, 4 on 16 Dec. **Back to Packline** returns.

   ![The warehouse dashboard in IRIS BI](docs/dashboard.png)

<details>
<summary>For reviewers who prefer commands</summary>

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done
curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"ref":"9c2e279b","date":"2026-12-17"}' localhost:52773/packline/suppliers/SUP-0005/call
curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
```

</details>

## What the figures mean

- **Expiry** (stores take only lots with over 21 days left): **expired: 5,091 units**, to pull;
  **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores; **of those, 21,721
  expire within 7 days**: mark them down this week.
- **OTIF** (on time in full): PO lines due before Fri 11 Dec that came in full by the requested date.

## How the numbers are worked out

- **Humidity inside:** Card 2's Details: "outdoor air (dew point up to 11.1 °C) reaches about 94% at the chocolate room's 12 °C" (Magnus formula),
  with the air replaced 1.5 times an hour (a US EPA commercial-building average). Damp: 65% for 3 hours, the Global Cold Chain Alliance's candy limit.
- **Arrival chances:** empirical Bayes (beta-binomial). Held-out Brier score 0.264 to 0.173 for overdue
  shipments, 0.056 unchanged otherwise.

## What data is real

- **Weather**: the contest data ends Fri 11 Dec, so by default a real National Weather Service forecast
  issued 10 Dec for the warehouse is moved onto the contest week. **Live (updated every hour)** uses today's forecast:
  **Settings** panel (sidebar, or `#/settings`); with no damp spell ahead the Plan says "No damp air forecast for the next 7 days".
- **Humidity inside**: an estimate (no sensor ships). Its arithmetic matches the CRC Handbook's water vapour table (`tests/test_weather.py`); its guess that inside air holds the outdoor moisture is untested, and **Weather** checks it against any meter readings.

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline) | `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |

Built pages are committed (`src/web`): no Node.js needed.

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds a percentage KPI up (OTIF 81.0 to 82). | `SupplierOTIF` is a raw KPI on the cube's one-decimal measure, `otifPct`. |
| One damp spell raised an issue per hour. | The cube marks only its first hour. |
| The Data Integration wizard's REST API source is switched off. | SCO's Data Integration is IRIS interoperability (task author, kick-off webinar; SCO technical guide): a production with an HTTP business operation, BPL and DTL. |

## Own dataset and Community Idea

**Own dataset** (`docs/DATASET.md`): three SCO custom objects, none from contest files: `WeatherReading` (156
forecast hours), `InsideHumidity` (per hour, plus readings), `ZoneReading` (empty until a reading comes). Three damp readings raise a zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error stats for a production
(status "Community Opportunity" on the live page, read 15 Dec 2026): the hourly weather check's errors, by kind.
On Weather Sam reads "Working", so the damp-air warning is current, or "Not working", so it rests on an
older forecast: he presses **Check the forecast now**, and tells IT if it fails again (counts on **For IT**).

## More on setup

Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep data; `--reset` deletes it.

- `--today`: today is the server's date (figures differ from the walk).
- `--ipm`: the same install through IPM (`module.xml`).

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript
```

`test-iris.sh` waits while signed-in browsers hold SCO Community Edition's 8 web connections.

Optional, the screens (Node.js 20.19+, Playwright): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `./scripts/test-all.sh`.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | `docs/DATASET.md`: forecast and inside-air records, three SCO custom objects | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | Not claimed (`./setup.sh --ipm` installs locally) | |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

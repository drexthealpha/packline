# Packline

**TL;DR** Packline is a plan page for Sam, who runs the CrunchCo warehouse, built inside InterSystems
Supply Chain Orchestrator (SCO). It lists late orders, expiring stock, supplier calls and damp air,
most urgent first. Run it with `./setup.sh` (Docker, about 2 minutes).

![The plan page, served by SCO](docs/monday.png)

## Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline. The contest data ends that Friday, so Packline treats it as
today; on a real Monday it shows that day. Three things stand out:

- **21,721 units to mark down this week.** Too late for stores, so he marks them down.
- **Damp air from Tuesday, about 94% humidity inside.** He has the dock doors kept shut and
  candy and cookies covered.
- **82 store orders are late.** Dispatch ships the ready ones. Sam calls Cocoa Ridge Chocolatiers,
  whose Candy Canes shipment is overdue.

## How it works

![Architecture](docs/architecture.png)

- **Weather in:** an SCO Data Integration pipeline with an HTTP business operation.
- **Issues:** IRIS BI cubes feed 8 SCO Business KPIs; two raise an issue per expiring lot or damp spell; three issue-analysis SOPs give each its options.
- **Inside air:** outdoor air mixed in at the set point; a meter or sensor reading replaces the estimate.
- **Arrival chances:** a supplier's past deliveries, pooled with all suppliers' when few.
- **Write-back:** Embedded Python orders the tasks (fixed rules, no AI); React pages served by IRIS close SCO issues and write a call's date into SCO's purchase order.

## Install

- **x86-64 (amd64)**: Linux, Intel Mac, Windows (WSL2). **arm64: untested** (emulated; SCO's arm64 image lacks working Embedded Python).
- Docker Compose v2, git, bash, curl; no sudo. 2 GB RAM, internet once.
- Disk: 4.3 GB of images, plus about 1 GB installed.
- Ports 52773 and 1972, or setup prints a command with free ones (`PACKLINE_WEB_PORT=8080 ./setup.sh`).

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo`.
SCO admin: `superuser`/`SYS`.

## Try it: Sam's morning in 8 steps

Figures from a plain `./setup.sh`; with `--live` the damp-air ones follow the live forecast.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   Card 2 reads "about 94% humidity inside, estimated at 12 °C set point"; Details say how: "outdoor dew point up to 11.1 °C at the 12 °C set point gives about 94% inside".
   **Precautions taken** notes them in SCO.
2. **See why orders are late.** Card 3's Details: "The other 31 wait on Candy Canes (12 ct)", "94% likely in by Sat 12 Dec".
   Under **More about this**, the overdue Cocoa Ridge shipment alone is "62% likely by Mon 14 Dec".
   **Short on the shelf** reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tick off a task.** On card 4 (pull expired stock), tap **Done**. **Issues** lists it under
   **Show all 71, closed too**. Of the 71 issues, 65 are SCO's own (one per lot or damp spell).
4. **Call a supplier.** On **Suppliers**, Prairie Crunch, tap **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 answered".
   **Call** again, **Rest on time as planned**: "14 of 14 answered".

   ![The call window](docs/call.png)
5. **See the date in SCO.** The purchase order now holds the new date (commands below).
6. **Pick stock.** **Lots** opens on Gingerbread Cookies, next lot 4 Jan.
   **Pick plan** for 150: three lots, skipping one with 21 days left.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   **Type in a meter reading**: Candy aisle, 58, **Save the reading**; **Readings inside** marks it "your meter reading".

   ![Weather, with a meter reading typed in](docs/weather.png)
8. **See the week.** The **Warehouse dashboard** (menu) opens IRIS BI, no second sign-in: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders; 1,989 of 2,455 PO lines on time
   in full (Task 1's 81.0%). Damp hours: 21 on 15 Dec, 4 on 16 Dec. **Back to Packline** returns.

   ![The warehouse dashboard in IRIS BI](docs/dashboard.png)

<details>
<summary>For reviewers who prefer commands</summary>

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done
curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"ref":"9c2e279b","date":"2026-12-17"}' localhost:52773/packline/suppliers/SUP-0005/call
curl -u sam:packline-demo -H 'Content-Type: application/json' -d '{"rest":"onTime"}' localhost:52773/packline/suppliers/SUP-0005/call
curl -s -u superuser:SYS localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
```

</details>

## What the figures mean

- **Expiry** (stores take a lot only with more than 21 days left): **expired: 5,091 units**, to pull;
  **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores; **of those, 21,721
  expire within 7 days**: mark them down this week.
- **OTIF** (on time in full): PO lines due before Fri 11 Dec that came in full by the requested date.

## How the numbers are worked out

- **Humidity inside:** the forecast's dew point (Magnus formula) at the chocolate room set point, 12 °C, the air replaced 1.5
  times an hour (a US EPA commercial-building average). Damp: 65% for 3 hours, the Global Cold Chain Alliance's candy limit.
- **Arrival chances:** empirical Bayes (beta-binomial). Held-out Brier score 0.264 to 0.173 for overdue
  shipments, 0.056 unchanged otherwise.

## What data is real

- **Orders, stock, suppliers**: the contest's snapshot.
- **Weather**: the contest data ends Fri 11 Dec, so the default **Recorded 10 Dec forecast**, a real National
  Weather Service forecast issued 10 Dec for the warehouse, has its hours moved onto the contest week, and the
  walk matches. **Live (updated every hour)** uses today's forecast: **Settings** panel (sidebar, or `#/settings`).
  With no damp spell ahead, the Plan says "No damp air forecast for the next 7 days".
- **Humidity inside**: an estimate until Sam types in a meter reading; no sensor ships.

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline): no second sign-in after signing in to Packline | `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |

`src/web` (built pages) is committed: no Node.js needed. UI kit: [shadcn/ui](https://ui.shadcn.com) (MIT).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds OTIF 81.0 to 82. | A raw count KPI; the pages divide. |
| One damp spell raised an issue per hour. | The cube marks only its first hour. |
| The Data Integration wizard cannot fetch from the web. | An HTTP business operation in the production does. |

## Own dataset and Community Idea

**Own dataset** (`docs/DATASET.md`): three SCO custom objects. Three damp readings raise a zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**, error stats for a production
(status "Community Opportunity" on the live page, read 15 Dec 2026), counted by kind for the hourly weather check.
Sam reads one line on Weather: "Working", so the damp-air warning is current, or "Not working", so it rests on an
older forecast: he presses **Check the forecast now** and tells IT if it fails again. IT sees the counts on **For IT**.

## More on setup

Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep data; `--reset` deletes it.

- `--today`: today is the server's date, not Fri 11 Dec; figures differ from the walk.
- `--ipm`: the same install through IPM from `module.xml`; setup stops unless IPM reports success.
  Check: `echo 'zpm "list" halt' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript
```

Optional, the screens (Node.js 20.19+, Playwright): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `./scripts/test-all.sh`.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | `docs/DATASET.md`: three SCO custom objects | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | Not claimed: local install only (`./setup.sh --ipm`) | |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather's "Weather check" line | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

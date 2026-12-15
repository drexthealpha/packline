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

Each task is an SCO issue: **Done** closes it for everyone; a call's date goes into SCO's purchase order.

## How it works

![Architecture](docs/architecture.png)

- SCO holds the orders, stock and suppliers, plus a forecast its Data Integration pipeline fetches hourly.
- IRIS BI cubes count late deliveries, expiring lots and damp hours; SCO KPIs raise an issue per lot or damp spell.
- Embedded Python orders the tasks and words each issue (fixed rules, no AI).
- React pages, served by IRIS, send Done, calls and dates to SCO's APIs.

## Install

- **x86-64 (amd64)**: Linux, Intel Mac, Windows (WSL2). **arm64: untested** (emulated; SCO's arm64 image lacks working Embedded Python).
- Docker with Compose v2, git, bash, curl; no sudo. 2 GB RAM, internet once.
- Disk: 4.3 GB of images, plus about 1 GB installed.
- Ports 52773 and 1972, or setup prints a command with free ones (`PACKLINE_WEB_PORT=8080 ./setup.sh`).

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Packline runs from Docker volumes: moving or deleting the clone does not stop it.
Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).
SCO admin pages: `superuser`, password `SYS`.

## Try it: Sam's morning in 8 steps

Figures from a plain `./setup.sh`; with `--live` the damp-air ones follow the live forecast.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   Card 2 reads "about 94% humidity inside, estimated at 12 °C set point"; Details say how: "outdoor dew point up to 11.1 °C at the 12 °C set point gives about 94% inside".
   Sam takes the precautions now and presses **Precautions taken** (noted in SCO); the card clears once the damp air passes.
2. **See why orders are late.** Card 3's Details: "The other 31 wait on Candy Canes (12 ct)",
   and are "94% likely in by Sat 12 Dec", counting every shipment.
   Under **More about this**, the overdue Cocoa Ridge shipment alone is "62% likely by Mon 14 Dec (could be 40 to 84%)".
   **Short on the shelf** reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tick off a task.** On card 4 (pull expired stock), tap **Done**. **Issues** opens on the open ones, most urgent first;
   **Show all 71, closed too** adds it. Of the 71 issues, 65 are SCO's own (one per lot or damp spell).
4. **Call a supplier.** Card 5 reads "3 suppliers to call". **Suppliers** lists Cocoa Ridge under "Chase today" (overdue
   shipment of a short item), then Prairie Crunch under "Review" (lowest on time), 14 orders to confirm.
   Tap **Call**, give PO 9c2e279b a new date, **Log the call**: "1 of 14 answered".
   **Call** again, **Rest on time as planned**: "14 of 14 answered", "2 suppliers to call", 72 issues.
5. **See the date in SCO.** The PO's `committedDeliveryDate` is the new date (commands below).
6. **Pick stock.** **Lots** opens on Gingerbread Cookies (PART004): the next lot stores can take expires 4 Jan.
   On **Pick plan**, type 150 in **Units to pick**, press **Plan the pick**: three lots, skipping one with exactly 21 days left.
7. **Check the weather.** **Weather** shows the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00, its method and why the line is 65%.
   **Inside sensors**: "None connected" until the **Own dataset** commands below send readings.
8. **See the week.** The **Warehouse dashboard** (menu) opens IRIS BI, no second sign-in: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders; 1,989 of 2,455 PO lines on time
   in full (Task 1's 81.0%). Damp hours: 21 on 15 Dec, 4 on 16 Dec. **Back to Packline** returns.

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
- **Arrival chances** count the supplier's past deliveries, evened out with all suppliers' when few (empirical Bayes,
  beta-binomial). Held-out Brier score: 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.
- **OTIF** (on time in full): PO lines due before Fri 11 Dec that came in full by the requested date.

## What data is real

- **Orders, stock, suppliers**: the contest's snapshot.
- **Weather**: **Recorded 10 Dec forecast** is a real National Weather Service forecast for the warehouse, issued 10 Dec,
  shown as this week; **Live (updated every hour)** uses today's: **Settings** panel (sidebar, or `#/settings`).
  With no damp spell ahead, the Plan says "No damp air forecast for the next 7 days".
- **Humidity inside**: estimated at the **chocolate room set point, 12 °C** (a setting) until a sensor sends readings,
  assuming outdoor air replaces it 1.5 times an hour (a US EPA average for commercial buildings). Damp: 65% for
  3 hours, the candy limit in the Global Cold Chain Alliance's storage manual.

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0): no second sign-in once you are signed in on Packline | `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |

`src/web` (built pages) is committed: no Node.js needed. UI kit: [shadcn/ui](https://ui.shadcn.com) (MIT).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds OTIF 81.0 to 82. | A raw count KPI; the pages divide. |
| One damp spell raised an issue per hour. | The cube marks only its first hour. |
| The Data Integration wizard cannot fetch from the web. | An HTTP business operation in the production does. |

## Own dataset and Community Idea

**Own dataset** (`docs/DATASET.md`): forecast, inside humidity and sensor readings as SCO custom objects. Three damp readings raise a zone's issue:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: Weather's "Hourly check" counts production errors by kind.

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
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

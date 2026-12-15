# Packline

**TL;DR** Packline gives Sam, who runs the CrunchCo warehouse, web pages inside InterSystems
Supply Chain Orchestrator (SCO). Each morning it shows what to do first: late orders, expiring stock,
supplier calls, damp air. Each task is an SCO issue; Done closes it.

![The plan page, served by SCO](docs/monday.png)

## Sam's Monday morning

Before Christmas, Sam has three worries: suppliers who ship late, stock that expires
before stores can take it, and damp air that softens candy and cookies.

Packline's **Plan** lists five tasks, most urgent first, each with one number, an owner and a next step:

1. **21,721 units to mark down this week**: too late for stores.
2. **About 94% humidity inside** (an estimate) from Tue 15 Dec: cover candy and cookies.
3. **82 store orders late**: ship the 51 that are ready; the other 31 wait on Candy Canes.
4. **5,091 expired units to pull**.
5. **3 suppliers to call**, Cocoa Ridge Chocolatiers first.

Sam works down the list. **Done** closes the task's SCO issue for everyone. A ship date from a call
goes into SCO's purchase order. When the damp air passes, SCO closes its issue itself.

## How it works

![Architecture](docs/architecture.png)

- SCO holds the contest's orders, stock and suppliers, plus a real forecast its Data Integration pipeline loads hourly.
- IRIS BI cubes count late deliveries, expiring lots and damp hours; SCO KPIs on them raise one
  SCO issue per lot or damp spell, and an SCO workflow (SOP) suggests responses.
- Embedded Python orders the day's tasks and words each issue plainly (fixed rules, no AI model).
- React pages, served by IRIS, send Done, calls and new dates back to SCO through its APIs.

## Install

- **x86-64 (amd64)**: Linux, an Intel Mac, or Windows (WSL2, Docker Desktop). **arm64: untested**, emulating amd64 (SCO's arm64 image lacks working Embedded Python).
- Docker with Compose v2, git, bash, curl; no sudo or Node.js. 6 GB disk, 2 GB RAM, internet once.
- Ports 52773 and 1972, or setup prints a command with free ones (`PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh`).

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (set in `packline.env`).
SCO's own APIs and admin pages: `superuser`, password `SYS`.

## Try it: Sam's morning in 8 steps

Figures from a plain `./setup.sh` (a recorded forecast). With `./setup.sh --live` only the damp-air figures move.

1. **Read the plan.** Cards 1 and 2 are High (mark-down, damp air).
   Card 2 reads "about 94% humidity inside, estimated at 12 °C set point"; Details: "estimated from forecast at the 12 °C set point".
   Its Done button waits: "Mark done from Tue 15 Dec".
2. **See why orders are late.** Open card 3's Details: "The other 31 wait on Candy Canes (12 ct)" and "94% likely in by Sat 12 Dec".
   Under **More about this**, the overdue Cocoa Ridge shipment counts as "40% likely by Sat 12 Dec (rough: 2 of 5 past late deliveries)".
   Under the cards, **Short on the shelf** reads "104 short now" and "4,530 on the way" for Candy Canes.
3. **Tick off a task.** On card 4 (pull expired stock), tap **Done**: **Issues** shows it closed.
   Of the 71 issues, 65 are SCO's own (one per lot or damp spell).
4. **Call a supplier.** **Suppliers** says "3 suppliers to call"; Prairie Crunch has 14 orders to confirm.
   Tap **Call**, give PO 9c2e279b a new date, **Log the call**: expect "1 of 14 answered".
   **Call** again, **Rest on time as planned**: expect "14 of 14 answered", "2 suppliers to call", 72 issues.
   Its row reads "Called: all 14 answered", beside "11 orders" still to ship.
5. **See the date in SCO.** The purchase order's `committedDeliveryDate` is the new date (commands below).
6. **Pick stock.** **Lots** opens on Gingerbread Cookies (PART004): the next lot stores can take expires 4 Jan.
   **Pick plan** for 150 takes three lots, skipping the lot with exactly 21 days left.
7. **Check the weather.** **Weather** opens on the damp spell, Tue 15 Dec 00:00 to Wed 16 Dec 06:00;
   **Inside sensors** reads "Sample data". Its SCO issue has three responses from SCO's workflow.
8. **See the week at a glance.** The **Warehouse dashboard** (menu) opens IRIS BI, no second sign-in: 21,721 to mark down this week,
   64,569 can't reach stores in time, 52.6% of stock, 82 late store orders; 1,989 of 2,455 PO lines on time
   in full (Task 1's 81.0%). Damp hours: 24 on 15 Dec, 6 on 16 Dec. **Back to Packline** returns.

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
- **Arrival chances** count the supplier's past deliveries: for "40% likely by Sat 12 Dec", 5 of its last 20 ran
  this late, and 2 of those had come by then. Under 8 such cases, the page says "rough".
- **OTIF** (on time in full): PO lines due before Fri 11 Dec that came in full by the requested date (81.0%).
- **Damp air**: 60% humidity or more inside for 3 hours.

## What data is real

- **Orders, stock, suppliers**: the contest's snapshot, which stops on Fri 11 Dec 2026, "today" on every page.
- **Weather**: real api.weather.gov data, **Live (updated every hour)** or **Recorded 10 Dec forecast**, chosen in the
  **Settings** panel (sidebar, or `#/settings`). With no damp spell ahead, the Plan says "No damp air forecast for the next 7 days".
- **Humidity inside**: forecast air at the **chocolate room set point, 12 °C** (a setting): an estimate.
- **Zone sensors**: a generated week, labelled "sample", raising no issue. Readings you send do (below).

## The four tasks

| Task | Try it | Code (KPIs in `kpi/`) |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | cube `PacklineSupplierOTIF`; KPI `SupplierOTIF` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `src/python/packline/lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: after setup, `"issuesRaised":0` and `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP`; KPI `WarehouseHumidityHigh` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0) | `src/dfi`; KPIs `StockExpiringRate`, `StockPackFirst` |

`src/web` (the built pages) is committed, so installs need no Node.js.
`src/ui/src/components/ui` is from [shadcn/ui](https://ui.shadcn.com) on Radix UI (both MIT; licence in that folder).

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounds percentage KPIs (82, not 81.0). | OTIF is a raw KPI from the cube. |
| SCO's KPI raised an issue per damp hour. | The cube marks each spell's first hour. |
| Tests ran beside the reviewer's data. | Each test uses its own records; the script checks nothing else changed. |

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a sample week in four zones. Three damp readings sent in a row raise that zone's issue
(12 hours with temperatures calibrate it: `src/python/packline/fit.py`):

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T08:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T09:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T10:00","humidity":72}]'
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # "issuesRaised":1
```

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's "Hourly check" fold counts the production's errors by kind.

## More on setup

Setup loads the data unjournaled, then turns journalling back on; rerunning is safe. `--stop`/`--start` keep
the data, `--reset` deletes it (`external/`), `--ipm` installs with IPM (`module.xml`), `--today` uses the real date.

## Tests

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # Python 3 with pytest; no Docker
./scripts/test-iris.sh                                    # ObjectScript
```

`test-iris.sh` checks it leaves every SCO issue and error count as it was. Optional, for the screens: Node.js 20.19+ and Playwright
(`cd src/ui && npm ci && npx playwright install --only-shell chromium`); then `./scripts/test-all.sh`.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | `src/python/packline/zones.py`, `docs/DATASET.md`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | Not claimed: `module.xml` works (`./setup.sh --ipm`); registry publishing pending | |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

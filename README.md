# Packline

**TL;DR** Packline gives Sam, CrunchCo's warehouse manager, one morning plan built on InterSystems Supply Chain
Orchestrator (SCO): stock, orders, suppliers and damp air, most urgent first.
`./setup.sh` takes about 3 minutes, after SCO's 4.3 GB image downloads once.

![The Plan page: five cards, most urgent first](docs/monday.png)
[Video](docs/packline-demo.mp4)

## Install

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh
```

- Runs on Linux, Mac (Intel or Apple silicon) or Windows (WSL2); CI tests Linux on x86-64 and arm64.
- Needs Docker Compose v2, git, bash, curl, 2 GB RAM and internet once; no sudo.
- Disk: the 4.3 GB image plus 1 GB free (setup peaks at 918 MB, 751 MB stays installed).
- Ports 52773 and 1972, local only (`PACKLINE_WEB_BIND=0.0.0.0` opens 52773). Busy? `PACKLINE_WEB_PORT=8080 ./setup.sh`.
- Stop: `./setup.sh --stop` (keeps the data). Remove: `./setup.sh --reset`.

## Quick start

1. Open **http://localhost:52773/packline/**.
2. Sign in as `sam`, password `packline-demo`.
3. **Plan for the day** shows five cards, most urgent first.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | [`docs/DATASET.md`](docs/DATASET.md): new table `ZoneReading`; lot numbers, bins | + |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772). `ProductionErrors.cls`, `src/python/packline/errstats.py` | + |
| IPM Package Deployment | [`packline` 1.0.1](https://pm.community.intersystems.com/packages/packline), published 20 Dec 2026: in namespace `SC`, `set ^Packline("WeatherAtSetup")="live"`, then `zpm "install packline"`. The first line is needed when our weather test service is not running. `./setup.sh --registry` does it all. Check: `zpm "list"` in namespace `SC` shows `packline 1.0.1` | + |
| Business Intelligence Visualization | [`bi/powerbi`](bi/powerbi/README.md), [screenshot](docs/powerbi.png) | + |
| Find a bug in Supply Chain Orchestrator | [#113](https://github.com/intersystems-community/sco-bug-reports/issues/113), [#114](https://github.com/intersystems-community/sco-bug-reports/issues/114) | + |
| Complete the Survey | Submitted 20 Dec 2026 | + |
| Video | [`docs/packline-demo.mp4`](docs/packline-demo.mp4) | + |
| First Article | [Inside SCO's REST Answers](https://community.intersystems.com/post/inside-scos-rest-answers) | + |
| Second Article | [Planning Sam's Morning](https://community.intersystems.com/post/planning-sams-morning-inside-intersystems-supply-chain-orchestrator) | + |
| Online Demo | [packline-9asmhb5m2z.agent37.app](https://packline-9asmhb5m2z.agent37.app/packline/) `sam`/`packline-demo` | + |

## Why: Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline.

- **82 store orders are late.** Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.
- **21,721 units to mark down this week.**
- **Damp air from Tuesday, worst case 94% humidity inside** (an estimate: no dehumidifier, outdoor air coming in). Sam has the chocolate room warmed to 18 °C.

On Monday 14 December, **See Mon 14 Dec** shows Monday's plan from Friday's data:

- 127 late store orders;
- 27,618 units to mark down that week;
- 13,483 expired units to pull;
- five suppliers to call, Prairie Crunch Snacks first.

## How it works

```mermaid
flowchart LR
  csv["Contest CSVs"] -->|setup.sh| t
  mock["weather-mock: forecast"] --> di
  subgraph sco["sco: SCO on IRIS"]
    di["Data Integration: Weather, Readings"] --> t[("SC_Data tables")]
    t --> cube["Cubes"] --> kpi["8 KPIs"] --> iss["Issues, SOPs"]
    t --> py["Embedded Python rules"]
  end
  iss --> web["webgateway: Packline pages, IRIS BI"]
  py --> web
  web -->|"Done, calls, orders"| t
```

- **Data in:** two SCO Data Integration pipelines, **Weather** and **Readings**, run in SCO's production beside its Bulk Upload. Each has a business service, a DTL and a BPL process.
- **Issues:** three KPIs raise SCO issues, three options each. A damp-air issue runs its SOP, a BPL process that finds the cause and asks Sam to pick an option.
- **Rules:** `board.py`, `packweek.py`, `forecast.py`, run as Embedded Python.

## Try it: Sam's morning in 8 steps

Start at step 1 right after a plain `./setup.sh` (not `--live`). Used the app already? `./setup.sh --fresh` puts the data back to the start.

1. **Read the Plan.** Cards, most urgent first: Late store orders, Expiring soon, Pull expired stock, Supplier calls, Damp air coming. The **Expiring soon** card is High and reads "21,721 units to mark down this week".
   - The **Damp air coming** card is marked Watch, the level below High: "Worst case 94% humidity inside", then "Warm the chocolate room to 18 °C: worst case 64%".
2. **Open Details on the Late store orders card**: "94% likely in by Sat 12 Dec", under "The other 31 wait on Candy Canes (12 ct)".
   - Below the cards, **Short on the shelf** says Candy Canes are "104 short now", with "4,530 on the way".
3. **Tap Done on the Pull expired stock card**, then **Issues** (under **More**), press **Show all** (the filter then reads All): the pull task shows Closed today.
   - Each row is a Plan card; SCO's lot issues are grouped by the week they expire.
4. **Open Suppliers and tap Call for Prairie Crunch Snacks**, whose on-time record is the worst. Cocoa Ridge is listed first because its Candy Canes are overdue.
   - In the sheet, open **10 more orders**. On the row "5 Dec PO ($450)", pick Thu 17 Dec in its **Date** list, then press **Log the call**: the sheet stays open and says "Saved in SCO. 1 of 14 answered."
   - Then **All others on time**, **Log the call**: the sheet closes and the row reads "Called: all 14 answered". The Plan's supplier card no longer lists Prairie Crunch.

   ![Call](docs/call.png)
5. **See the new date in SCO**: its REST API and SQL show `committedDeliveryDate` 2026-12-17.

   ```bash
   curl -s -u "superuser:$(cat .admin-password)" localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```
6. **Open Lots**: for Gingerbread Cookies the next lot expires 4 Jan, so stores take it until Sun 13 Dec.
   - Open **Pick plan**, type 150, press **Plan the pick**: it uses three lots and skips 5 older ones ("the newest has 21 days left").
   - For 500 it is 267 short, and two open orders due that day (390 units) cover it, so the page says to chase them, not to order more.
7. **Open Weather**: the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   - **Type in a meter reading**: Candy aisle, 40, **Save the reading**. **Readings inside** marks it "your meter reading".
   - The damp-air card keeps "Worst case 94%", adds "Measured: candy aisle 40%" (under the damp line), still due before Tue 15 Dec, 03:00.

   ![Weather](docs/weather.png)
8. Open **Warehouse dashboard** (IRIS BI) from the menu: no second sign-in; phones get their own version.
   - Stock: 64,569 can't reach stores in time, 52.6% of stock; of those, 21,721 to mark down this week.
   - Orders: 82 late store orders.
   - Suppliers: 1,989 of 2,455 PO lines on time in full (Task 1's 81.0%).
   - Damp hours: 21 on 15 Dec, 4 on 16 Dec.
   - **Back to Packline** returns.

   ![Dashboard](docs/dashboard.png)

## What the figures mean

- **Expiry** (stores take only lots with more than 21 days left):
  - **expired: 5,091 units**, to pull;
  - **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores;
  - **of those, 21,721 expire within 7 days**: mark them down this week.
- **On time in full**: a PO line due before Fri 11 Dec, in full by the requested date.
- **Humidity inside** is a worst-case estimate from the forecast at the chocolate room's 12 °C ([how](docs/DETAILS.md#humidity-inside)). Candy's damp line is 65% (GCCA). A damp reading (65% or more) replaces the estimate. The estimate alone raises only a Watch.

## The four tasks

| Task | SCO features | Try it | Code |
|---|---|---|---|
| 1 Supplier on-time KPI | Analytics cube, Business KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | `kpi/SupplierOTIF.json` |
| 2 Next-expiring lot API | SCO inventory data, IRIS REST API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | Data Integration, Business KPI, Issue Management | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP` |
| 4 Warehouse dashboard | Analytics cubes, Business KPIs, IRIS BI dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline) | `src/dfi` |

## Own dataset and Community Idea

**Own dataset**: three damp candy aisle readings. Run it on fresh data (`./setup.sh --fresh` first), as step 7 adds a reading:

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T05:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T06:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T07:00","humidity":72}]'
```

Then check:

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

The card turns High: "Measured 72% in the candy aisle", still warning "Ahead Tue 15 Dec, 03:00: worst case 94%".

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)** asks for a production's errors grouped by kind and counted. Status: "Community Opportunity" (live page, read 15 Dec 2026).
Packline does this for the production that loads the forecast (`errstats.py`); **For IT** shows the counts ([more](docs/DETAILS.md#community-idea)).

## Status

- **Weather**: a real forecast, recorded and moved onto the contest week; Live (**Settings**) uses today's ([details](docs/DETAILS.md#weather)).
- **Sample data** (labelled): readings inside, lot numbers, bins.
- **Apple silicon:** Docker pulls SCO's own arm64 image; CI installs and tests it on an arm64 machine (`.github/workflows/arm64.yml`).
- **IPM:** `./setup.sh --registry` installs the published package (`zpm "install packline"`); `--ipm`, from this folder. Check: setup's log shows `Activate SUCCESS`, and `zpm "list"` in `docker compose exec sco iris session IRIS -U SC` lists `packline 1.0.1`.

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounded 81.0% up to 82%. | `SupplierOTIF` reports the share as a number, not as SCO's percentage type. |
| One damp spell raised a new issue every hour. | The cube marks only its first hour. |
| SCO's Data Integration has no web source. | An HTTP step files it for the file source (`scripts/sco-data-integration.sh`). |
| SCO raises one issue per expiring lot (64). | Packline's Issues page groups them by expiry week. |
| SCO's arm64 image can't run `irispython -c "import iris"` (bug #41). | Packline runs its Python inside IRIS, which works there (checked in CI). |

## Tests

```bash
python3 -m venv .venv && .venv/bin/pip install pytest   # Ubuntu: needs python3-venv
./setup.sh --data-only && .venv/bin/python -m pytest -q tests      # no Docker, 20 s
./scripts/test-iris.sh                                    # stack running, 3-4 min
```

Both restore your data; the IRIS tests use `iris session -B`, so an open browser doesn't block them.

Optional screen checks (Node.js 20.19+, Playwright): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `scripts/test-all.sh`. `FULL=1 scripts/test-all.sh` also runs the README walk, a stop and start, and a crash check.

## More detail

[`docs/DETAILS.md`](docs/DETAILS.md): setup options, how the numbers are worked out, references.

## Contributing

Pull requests welcome.

# Packline

**TL;DR** Packline gives Sam, CrunchCo's warehouse manager, one morning plan inside InterSystems Supply Chain
Orchestrator (SCO): stock, orders, suppliers and damp air, most urgent first.
`./setup.sh` takes about 3 minutes, after SCO's 4.3 GB image downloads once.

![The Plan page: five cards, most urgent first](docs/monday.png)

## Install

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh
```

- Linux, Intel Mac or Windows (WSL2); Docker Compose v2, git, bash, curl; no sudo; 2 GB RAM; internet once.
- Disk: the 4.3 GB image plus 1 GB free (setup peaks at 918 MB, 751 MB stays installed).
- Ports 52773 and 1972, local only (`PACKLINE_WEB_BIND=0.0.0.0` opens 52773). Busy? `PACKLINE_WEB_PORT=8080 ./setup.sh`.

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
| IPM Package Deployment | [`packline` 1.0.0](https://pm.community.intersystems.com/packages/packline) on the registry | + |
| Business Intelligence Visualization | [`bi/powerbi`](bi/powerbi/README.md), [screenshot](docs/powerbi.png) | + |
| Find a bug in Supply Chain Orchestrator | [#113](https://github.com/intersystems-community/sco-bug-reports/issues/113), [#114](https://github.com/intersystems-community/sco-bug-reports/issues/114) | + |

## Why: Sam's morning

At 7:00 on Friday 11 December, Sam opens Packline.

- **82 store orders are late.** Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue.
- **21,721 units to mark down this week.** Sam marks them down.
- **Damp air from Tuesday, worst case 94% humidity inside** (an estimate: no dehumidifier, outdoor air coming in). Sam has the chocolate room warmed to 18 °C.

On Monday 14 December, Sam looks again. The data ends Friday, so **See Mon 14 Dec**
(below the cards) shows Monday's plan from it:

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

- **Data in:** SCO Data Integration pipelines **Weather** and **Readings** run in SCO's production beside its Bulk Upload: file source (business service), field mapping (DTL), process (BPL) saving the SCO object.
- **Issues:** three KPIs raise SCO issues, three options each.
- **Rules:** `board.py`, `packweek.py`, `forecast.py`, run as Embedded Python.

## Try it: Sam's morning in 8 steps

**First run `./setup.sh --fresh`**: it deletes Packline's data, then runs plain `./setup.sh`, not `--live`.

1. **Read the Plan.** Cards, most urgent first: Late store orders, Expiring soon, Pull expired stock, Supplier calls, Damp air coming. The **Expiring soon** card is High and reads "21,721 units to mark down this week".
   - The **Damp air coming** card is a Watch, one level below High: "Worst case 94% humidity inside", then "Warm the chocolate room to 18 °C: worst case 64%".
2. **Open Details on the Late store orders card**: "94% likely in by Sat 12 Dec", under "The other 31 wait on Candy Canes (12 ct)".
   - Below the cards, **Short on the shelf** says Candy Canes are "104 short now", with "4,530 on the way".
3. **Tap Done on the Pull expired stock card**, then **Issues** (under **More**), press **Show all** (the filter then reads All): the pull task shows Closed today.
   - Rows are the Plan's cards; SCO's lot issues come grouped by expiry week.
4. **On Suppliers, tap Call for Prairie Crunch Snacks**, worst on time (Cocoa Ridge comes first for its overdue Candy Canes).
   - In the sheet, open **10 more orders**, set the 5 Dec PO ($450) to 17 Dec 2026, press **Log the call**: the sheet stays open and says "Saved in SCO. 1 of 14 answered."
   - Then **All others on time**, **Log the call**: the sheet closes and the row reads "Called: all 14 answered".

   ![Call](docs/call.png)
5. **See the new date in SCO**: its REST API and SQL show `committedDeliveryDate` 2026-12-17.

   ```bash
   curl -s -u "superuser:$(cat .admin-password)" localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```
6. **Open Lots**: for Gingerbread Cookies the next lot expires 4 Jan, so stores take it until Sun 13 Dec.
   - **Pick plan** for 150 uses three lots and skips one with 21 days left.
   - For 500 it is 267 short, and two open orders due that day (390 units) cover it, so the page says to chase them, not to order more.
7. **Open Weather**: the damp spell, Tue 15 Dec 03:00 to Wed 16 Dec 04:00.
   - **Type in a meter reading**: Candy aisle, 40, **Save the reading**. **Readings inside** marks it "your meter reading".
   - The damp-air card keeps "Worst case 94%", adds "Measured: candy aisle 40%" (under the damp line), still due before Tue 15 Dec, 03:00.

   ![Weather](docs/weather.png)
8. Open **Warehouse dashboard** (IRIS BI) from the menu: no second sign-in; phones get a phone version.
   - Stock: 21,721 to mark down this week; 64,569 can't reach stores in time, 52.6% of stock.
   - Orders: 82 late store orders.
   - Suppliers: 1,989 of 2,455 PO lines on time in full (Task 1's 81.0%).
   - Damp hours: 21 on 15 Dec, 4 on 16 Dec.
   - **Back to Packline** returns.

   ![Dashboard](docs/dashboard.png)

## What the figures mean

- **Expiry** (the 21-day rule):
  - **expired: 5,091 units**, to pull;
  - **expire within 21 days: 64,569 units (52.6% of stock)**, too late for stores;
  - **of those, 21,721 expire within 7 days**: mark them down this week.
- **On time in full**: a PO line due before Fri 11 Dec, in full by the requested date.
- **Humidity inside** is an estimate from the forecast's outdoor air at the chocolate room's 12 °C (Callebaut: 12 to 18 °C). Candy's damp line is 65% (GCCA).
  - It is the worst case: no dehumidifier, outdoor air coming in 1.5 times an hour (EPA commercial mean); at 18 °C the same air is 64%, so the card says to warm the room.
  - A damp reading (65% or more) replaces the estimate. The estimate alone raises only a Watch.
  - Checked against 3,290 measured hours of a real building ([UCI](https://doi.org/10.24432/C5VC8G)), it was 0.6 points low in the empty room, typically within 5. Rooms with people read up to 15 higher (people add water).

## The four tasks

| Task | Try it | Code |
|---|---|---|
| 1 Supplier on-time KPI | `curl -u sam:packline-demo localhost:52773/packline/kpis` | `kpi/SupplierOTIF.json` |
| 2 Next-expiring lot API | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` | `src/cls/Packline/Lots.cls`, `lots.py` |
| 3 Humidity alerts | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`: `"issuesRaised":0`, `"dampIssuesOpen":1` | `src/di`, `Packline.DampAirSOP` |
| 4 Warehouse dashboard | [the dashboard](http://localhost:52773/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline) (if asked: `sam`, `packline-demo`) | `src/dfi` |

## Own dataset and Community Idea

**Own dataset** (fresh install): three damp candy aisle readings,

```bash
curl -u sam:packline-demo -H 'Content-Type: application/json' localhost:52773/packline/zones/readings -d '[{"zone":"CANDY","time":"2026-12-11T05:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T06:00","humidity":72},{"zone":"CANDY","time":"2026-12-11T07:00","humidity":72}]'
```

or as a file (**Sensor files** on **Weather**; loads in 10 s):

```bash
printf 'zone,time,humidity\nCANDY,2026-12-11 05:00,72\nCANDY,2026-12-11 06:00,72\nCANDY,2026-12-11 07:00,72\n' > readings.csv
docker compose cp readings.csv sco:/external/readings-in/
```

Then check:

```bash
curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check     # issuesRaised 1
```

Either way, the card turns High: "Measured 72% in the candy aisle", still warning "Ahead Tue 15 Dec, 03:00: worst case 94%". Its issue and **Weather** say act now. The dashboard adds 3 damp hours on 11 Dec.

**Community Idea: [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)** asks for an "error stats" view of a production:
its errors grouped by kind and counted, so nobody has to read them one by one. Status: "Community Opportunity" (live page, read 15 Dec 2026).

Packline builds that view for the production that loads Sam's forecast (`errstats.py`), and **For IT** shows the counts by kind.
For Sam, Weather says "Working" when the damp-air warning is current, or "Not working" when it rests on an older forecast.
When it says "Not working", press **Check the forecast now**.

## Status

- **Weather**: a real National Weather Service forecast issued 10 Dec for the warehouse,
  moved onto the contest week, as the contest data ends Fri 11 Dec. Live uses today's forecast, chosen in
  the **Settings** panel (sidebar, or `#/settings`). With no damp spell ahead the Plan says "No damp air forecast for the next 7 days".
- **Sample data** (labelled): readings inside, lot numbers, bins.
- **Known limits:** x86-64 only; Apple silicon emulation is untested ([SCO bug #41](https://github.com/intersystems-community/sco-bug-reports/issues/41) breaks Embedded Python in SCO's arm64 image). `./setup.sh --ipm` installs the IPM package.

## Challenges and how they were solved

| Challenge | How it was solved |
|---|---|
| SCO rounded 81.0% up to 82%. | `SupplierOTIF` is a plain-number KPI. |
| One damp spell raised an issue an hour. | The cube marks only its first hour. |
| SCO's Data Integration has no web source. | An HTTP step files it for the file source (`scripts/sco-data-integration.sh`). |

## Setup options

- Setup loads the data unjournaled, then turns journalling back on. `--stop`/`--start` keep the data; `--reset` deletes it; `--today` uses the server's date; `--live`, today's forecast.
- Setup copies the code: after any code change, run `./setup.sh` again (for `src/ui`, first `npm ci && npm run build` there, Node.js 20.19+).

## Tests

```bash
python3 -m venv .venv && .venv/bin/pip install pytest   # Ubuntu: needs python3-venv
./setup.sh --data-only && .venv/bin/python -m pytest -q tests      # no Docker, 20 s
./scripts/test-iris.sh                                    # stack running, 3-4 min
```

Both restore your data (`iris session -B`: open browsers don't block).

Optional screen checks (Node.js 20.19+, Playwright, 550 MB): `cd src/ui && npm ci && npx playwright install --only-shell chromium`, then `scripts/test-all.sh`.

<details>
<summary>How the numbers are worked out</summary>

- **Arrival chances:** a supplier's past deliveries in by each day; with few, pulled towards all suppliers' average (empirical Bayes).
  Error on held-back deliveries (Brier score, lower is better): 0.264 to 0.173 for overdue shipments, 0.056 unchanged otherwise.

</details>

## References

- [Contest data](https://github.com/isc-chlangle/sc-developer-contest-setup) (commit 90f15b9); [`docs/DATASET.md`](docs/DATASET.md).
- [SCO 2026.1 documentation](https://docs.intersystems.com/supplychain20261/csp/docbook/DocBook.UI.Page.cls).
- [NWS API](https://www.weather.gov/documentation/services-web-api); [UCI Appliances Energy Prediction](https://doi.org/10.24432/C5VC8G) (Candanedo 2017, CC BY 4.0: `tests/fixtures/uci-appliances-energy-hourly.csv`); [GCCA candy storage](https://www.gcca.org/system/files/Candy_4_0.pdf); [EPA air exchange](https://www.epa.gov/sites/default/files/2015-09/documents/efh-chapter19.pdf).

## Contributing

Pull requests welcome.

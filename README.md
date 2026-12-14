# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows each morning what to do first: late store orders, expired stock,
supplier calls, damp air and stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

You need:

- Docker with Compose v2, git, bash and curl, on Linux or macOS (Windows WSL2 untested).
- **An amd64 (Intel or AMD) machine.** SCO's arm64 image has no working Embedded Python;
  Docker Desktop's Rosetta emulation on Apple silicon is untested.
- **About 6 GB of free disk**, 2 GB of RAM for Docker, free ports 52773 and 1972, internet on the first run. No sudo.
- **No Node.js**: the pages are built in `src/web`.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

If the container cannot reach api.weather.gov, setup says so and uses a forecast recorded on
10 Dec.

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (from
`packline.env`), a user with only Packline's rights. SCO's admin pages need `superuser`, password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The data stops on Fri 11 Dec 2026, so "today" is that Friday. **Plan** shows cards in
the order to act on them: what to do, who does it and **Next**, the first step. **Details** holds
the numbers. **Done** closes its SCO issue. A red **High** badge: a manager decides.

**The mark-down card leads with this week's job:** "Mark down the 21,721 units that expire by
Fri 18 Dec." Sam prices those 17 lots down. Its Details
give the whole: 52.6% of stock can't go to stores.

## A 5-minute walk for reviewers

After a fresh `./setup.sh`:

1. **Plan**: card 1 reads "82 store orders are late". **Short on the shelf** below reads
   "104 short now", "4,530 on the way" and "94% likely in by Sat 12 Dec". Card 1's Details count
   the overdue Cocoa Ridge shipment at only 40% by Saturday.
2. On card 2 (pull expired stock), tap **Done**. It stays done after a reload: SCO closed its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed there too. Of the 72 issues, 66 are SCO's own: its KPIs
   raise one per lot to mark down or pick first, and one per damp spell.
4. **Suppliers**: on Prairie Crunch Snacks, tap **Call**. Give PO 9c2e279b a new date and tap
   **Log the call**. The call stays open, as the card asked about 11 POs and 3 overdue shipments: the
   row says "1 of 14 answered". Call again, tap **The rest on time as planned** and log it: the card,
   the menu and `GET /packline/board` drop from 3 calls to 2. By curl:
   `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`,
   then the same with `-d '{"rest":"onTime"}'`.
5. **Check that date in SCO.** The call's reply gives the full id, with the SQL and API path:

   ```bash
   curl -s -u sam:packline-demo localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid = '9c2e279b-358d-4d10-88ce-0f309e8a6ee4'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004). Its next lot to ship expires 4 Jan. **Pick plan**
   for 150 takes three lots and skips the lot with exactly 21 days left.
7. **Weather**: the recorded forecast has damp air from Tuesday morning. On **Issues**, the damp-air
   issue lists three responses SCO's workflow wrote.
8. The **IRIS BI dashboard** in the menu opens without a second sign-in.

## How it works

![CSV files load into SCO's data model; cubes and KPIs feed SCO issues; the weather service bulk-uploads the forecast; Packline's REST API serves the pages](docs/architecture.png)

IRIS BI cubes back the Business KPIs. SCO's KPI engine raises an issue per lot from two of them and
one per damp spell from a third; Packline raises one per card and call. A BPL analyses each damp-air
issue; an hourly service loads the forecast.
The rules are one Embedded Python package, `src/python/packline`. IRIS serves the React pages (`src/ui`).

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cubes `PacklineSupplierOTIF`, `PacklineSupplierDelivery`; KPIs `kpi/SupplierOTIF.json`, `kpi/LateSupplierDeliveries.json` | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` behind `GET /packline/lots/next` | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService`; `Packline.DampAirSOP`; cubes `PacklineDampAir` (`src/cube/DampAir.cls`), `PacklineHumidity`; issue KPI `WarehouseHumidityHigh`, KPI `OutdoorHumidityHigh` | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`, then `curl -u sam:packline-demo localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages; IRIS BI dashboard (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **OTIF** (on time in full, KPI `SupplierOTIF`) is the one supplier figure, by PO line. A line due
  before Fri 11 Dec counts when deliveries by its PO's requested date carried its whole quantity. 1,989 of 2,455 lines did; 419 came late and 47 are not in
  yet. **Overdue** counts from the same date.
- **Who to call**: a supplier holding an overdue delivery of a short item, or a Poor or Very poor one owing orders this week.
- **Short on the shelf**: store orders due in 7 days against the stock that can ship.
- **Mark-down**: a lot with 21 days or fewer left cannot go to a store, nor into gift baskets.
  **Settings** can let this week's baskets take lots with over 14 days left.
- **When a short part arrives** (`cover.py`): each delivery due counts as often as its supplier's last
  20 deliveries came on time (an overdue one, as often as theirs that late got in). Pages show the first
  day the gap is 90% likely covered.
- **Damp air** means three hours in a row at 60% humidity or more inside. Hours ahead come from the
  forecast, outdoor air warmed to 15 °C; past and current hours use a zone's sensor reading where it
  has one (sample data standing in for real sensors). SCO's KPI `WarehouseHumidityHigh` raises one
  issue per spell: the forecast's Tuesday spell and the candy aisle's on 9 Dec.

## Design decisions

- **The 21-day boundary is a setting.** Whether exactly 21 days left is "within 3 weeks" is
  unanswered; by default such a lot does not ship.
- **No AI model.** Every number is a count from the data.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): a generated week of hourly humidity in four zones, in SCO's
custom object `ZoneReading`. Their candy-aisle damp spell is an SCO issue.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## More on setup

`setup.sh` checks the CSV files against `scripts/dataset.sha256` and is safe to rerun. `--offline`
forces the recorded forecast.

`./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`); the
install fetches and checks the dataset itself. To check it, run
`printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC`, which lists `packline 1.0.0`.

Setup turns off journalling for the SC database, so loading the data does not fill the disk.
To turn it back on:

```bash
echo 'do ##class(Config.Databases).Get("SC",.d) set db=##class(SYS.Database).%OpenId(d("Directory")),db.GlobalJournalState=3 do db.%Save() halt' | docker compose exec -T sco iris session IRIS -U %SYS
```

`docker compose --profile offline down` stops Packline, `./setup.sh` starts it again, and
`./setup.sh --reset` deletes the IRIS data in `external/`.

## Tests

The tests need Python 3 and pytest; screen checks also need Node.js 20.19+,
`cd src/ui && npm ci` and `npx playwright install --only-shell chromium` (about 550 MB).

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 150 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript tests in the container
./scripts/test-all.sh                                     # both, plus screen checks
./scripts/test-all.sh --quick                             # pytest and one API call per page
```

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml`; `./setup.sh --ipm` installs it from the repo folder; `zpm "list"` shows `packline 1.0.0`. Not yet in the registry | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

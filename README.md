# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

You need:

- Docker with Compose v2, git, bash, curl. Linux or macOS; Windows WSL2 untested.
- **An amd64 (Intel or AMD) machine.** SCO's arm64 image has no working Embedded Python, which
  Packline's rules run in, so the stack is pinned to amd64. On Apple silicon, turn on Docker
  Desktop's Rosetta emulation for amd64 (Settings, General); setup then runs emulated and slower.
  Not tested.
- **About 6 GB of free disk**, 2 GB of RAM for Docker, ports 52773 and 1972 free, internet on the first run. No sudo.
- **No Node.js**: the built web pages are committed in `src/web`. Node is needed only to change the UI.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (demo values,
set in `packline.env`). Setup makes this user with a role that can use Packline and nothing else
in IRIS. The image's admin, `superuser`/`SYS`, stays for the IRIS BI dashboard and SCO's own pages.

![The plan page, served by SCO](docs/monday.png)

> Tested from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The data stops on Fri 11 Dec 2026, so "today" on every page is that Friday.
**Plan** shows up to six cards, in the order to act: a headline, who acts, and **Next**, the one
thing to do first. **Details** holds the reasons and numbers. **Done** closes the card's SCO issue.
A red **High** badge means a manager should decide.

**The mark-down card is large on purpose.** About half the stock has 21 days or fewer left, so
no store will take it. The card says the rule it uses and, beside it, the size under the other
setting: 53% if baskets follow the stores' rule (the default), 48% if baskets may take lots with
over 14 days left.

## A 5-minute walk for reviewers

After a fresh `./setup.sh`:

1. **Plan**: card 1 reads "82 store orders are late". **Short on the shelf** below reads
   "104 short now", "4,380 on the way", "91% likely in today".
2. On card 2 (pull 5,091 expired units), tap **Done**: "1 of 6 done". Reload: it stays done (closed in SCO).
3. **Issues**: it is closed; SCO raised one issue per lot to mark down (54) and to pick first (10).
4. **Suppliers**: on Prairie Crunch Snacks tap **Call**: 11 purchase orders (3,203 units) owed by Fri 18 Dec.
   Give PO 9c2e279b a new date, tap **Log the call**: the row says "Called".
5. **Check that date in SCO.** Pages show an id's first 8 characters; use the full id, or
   `%STARTSWITH` in SQL (`uid = '9c2e279b'` finds nothing):

   ```bash
   curl -s -u sam:packline-demo localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid %%STARTSWITH '9c2e279b'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave. (A shipment's new date is its `updatedEta`.)
6. **Lots**: pick Gingerbread Cookies (PART004). The next lot is 93 units expiring 4 Jan; it ships until
   Sun 13 Dec. **Pick plan** for 150 takes three lots and skips the 1 January lot, which has exactly 21 days left.
7. **Weather** (recorded forecast): damp air from Tue 06:00. On **Issues**, the damp-air issue lists three
   responses from SCO's workflow.
8. **IRIS BI dashboard** (menu; sign in as `superuser`): Golden Oven Bakery has 186 deliveries on time, 106 late.

## How it works

![CSV files load into SCO's data model; cubes and KPIs feed SCO issues; the weather service bulk-uploads the forecast; Packline's REST API serves the pages](docs/architecture.png)

Six IRIS BI cubes back eight Business KPIs in SCO. SCO raises one issue per lot; Packline
raises one per card, call and damp spell; a BPL analyses the damp-air issue. An hourly business
service bulk-uploads the forecast into the custom object `WeatherReading`. The rules are one Python
package, `src/python/packline`, run as Embedded Python; the pages are React (`src/ui`), served by IRIS.

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService`; `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`, then `curl -u sam:packline-demo localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages; IRIS BI dashboard (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **On time**: arrived by the PO's date (KPI `SupplierOnTimeRate`: 1,381 of 1,667).
- **Who to call**: an overdue delivery of a short item, or a Poor or Very poor supplier owing orders this week.
- **Short on the shelf**: store orders due in 7 days against stock that can ship.
- **Mark-down**: a lot with 21 days or fewer left cannot go to a store. Baskets go to stores too, so
  by default they follow the same rule: the data has no shorter one, and its store deliveries take
  2 to 4 days. **Settings** can let this week's baskets take lots with over 14 days left first.
- **Lateness forecast**: from each supplier's last 20 deliveries.
- **When a short part arrives** (`cover.py`): each delivery due this week counts with its supplier's
  chance of being on time. The first day the gap is 90% likely covered is the date every page shows.
  If none is, it says what to order and from whom.
- **Damp air**: three hours at 60% humidity or more, as the air would be inside at 15 °C.

## Design decisions

- **Damp air from the dew point, not outdoor humidity.** December air at 85% outdoors is 29 to 45% inside at
  15 °C, so an outdoor threshold raises alarms nobody can act on.
- **The 21-day boundary is a setting.** The task does not say if exactly 21 days left counts as
  "within 3 weeks" (asked, not answered). By default such a lot does not ship; **Settings** can change
  that, and every count follows.
- **One today.** A live forecast is moved to Fri 11 Dec by whole days and says its real date.
- **No AI model.** Every number is a count.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): sample sensor data, a generated week of hourly humidity in four
warehouse zones, made because the contest data has none; in SCO's custom object `ZoneReading`, labelled as sample data.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## More on setup

`setup.sh` checks the CSV files against `scripts/dataset.sha256`, uses the recorded forecast if
live weather fails (or with `--offline`), and is safe to run again.

`./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`). To check:
`printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.
It is not yet in the IPM registry.

`docker compose --profile offline down` stops Packline; `./setup.sh` restarts it.
`./setup.sh --reset` deletes the IRIS data in `external/`.

## Tests

Python 3 and pytest. The screen checks need Node.js 20.19 or later, `cd src/ui && npm ci` and
`npx playwright install --only-shell chromium` (about 550 MB together).

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 139 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after their install)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

The ObjectScript tests put back what they touch.

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Zone sensor readings: `src/python/packline/zones.py`, card `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml` is an IPM module; `./setup.sh --ipm` installs it with IPM from the repo folder, and `zpm "list"` shows `packline 1.0.0`. Not yet published to the registry | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

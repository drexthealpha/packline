# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air, stock to sell off. Each task is an SCO issue; ticking it off closes it.

## Install

You need:

- Docker with Compose v2, git, bash, curl. Linux or macOS; Windows WSL2 untested.
- **An amd64 (Intel or AMD) machine.** SCO's arm64 image has no working Embedded Python, which
  Packline's rules run in, so the stack is pinned to amd64. On Apple silicon, turn on Docker
  Desktop's Rosetta emulation (Settings, General); slower, and not tested.
- **About 6 GB of free disk**, 2 GB of RAM for Docker, ports 52773 and 1972 free, internet on the first run. No sudo.
- **No Node.js**: the built pages are committed in `src/web`.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (demo values,
set in `packline.env`). Setup makes this user with a role that can use Packline and view its IRIS BI
dashboard, and nothing else in IRIS. SCO's admin pages need the image's admin, `superuser`/`SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The contest data stops on Fri 11 Dec 2026, so "today" on every page is that Friday.
**Plan** shows a few cards in the order to act. Each says what to do, who does it, and **Next**:
the one thing to do first. **Details** holds the reasons and the numbers. **Done** closes the
card's SCO issue. A red **High** badge means a manager should decide.

**The mark-down card is large on purpose.** Its first line names the rule and the share of stock
it catches: "21-day rule: 53% of stock can't go to stores." Under **Details**, it shows how many
units expire within 7 days (21,721) and the share if gift baskets may take lots with over 14 days left (48%).

## A 5-minute walk for reviewers

After a fresh `./setup.sh`:

1. **Plan**: card 1 reads "82 store orders are late". **Short on the shelf** below reads
   "104 short now", "4,380 on the way", "91% likely in today".
2. On card 2 (pull expired stock), tap **Done**. Reload: it stays done, because SCO closed its issue.
   By curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: it is closed there. Of the 71 issues, 64 are SCO's own, one per lot to mark down or
   pick first: an SCO KPI issue belongs to one stock record, and SCO closes each when its lot is gone.
   The page groups them by expiry week.
4. **Suppliers**: on Prairie Crunch Snacks tap **Call**. Give PO 9c2e279b a new date and tap
   **Log the call**: the row says "Called". By curl:
   `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`
5. **Check that date in SCO.** Pages show an id's first 8 characters; use the full id, or
   `%STARTSWITH` in SQL (`uid = '9c2e279b'` finds nothing):

   ```bash
   curl -s -u sam:packline-demo localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid %%STARTSWITH '9c2e279b'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004). The next lot to ship expires 4 Jan. **Pick plan**
   for 150 takes three lots and skips the lot with exactly 21 days left. The data has no lot
   numbers, so the plan says to find each lot by item, expiry date and quantity.
7. **Weather** (recorded forecast): damp air from Tuesday morning. On **Issues**, the damp-air issue
   lists three responses written by SCO's workflow.
8. **IRIS BI dashboard** (menu): it opens without a second sign-in and shows on-time and late deliveries per supplier.

## How it works

![CSV files load into SCO's data model; cubes and KPIs feed SCO issues; the weather service bulk-uploads the forecast; Packline's REST API serves the pages](docs/architecture.png)

IRIS BI cubes back Packline's Business KPIs in SCO. SCO raises an issue per lot from them; Packline
raises one per card, call and damp spell, and a business process (BPL) analyses the damp-air issue.
An hourly service loads the forecast into SCO. The rules are one Python package,
`src/python/packline`, run as Embedded Python; the pages are React (`src/ui`), served by IRIS.

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService`; `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`, then `curl -u sam:packline-demo localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages; IRIS BI dashboard (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **On time**: arrived by the date on the purchase order (KPI `SupplierOnTimeRate`).
- **Who to call**: an overdue delivery of a short item, or a Poor or Very poor supplier owing orders this week.
- **Short on the shelf**: store orders due in 7 days against stock that can ship.
- **Mark-down**: a lot with 21 days or fewer left cannot go to a store, baskets included (the data
  gives no other rule). **Settings** can let this week's baskets take lots with over 14 days left.
- **Lateness forecast**: from each supplier's last 20 deliveries.
- **When a short part arrives** (`cover.py`): each delivery due this week counts with its supplier's
  chance of being on time. Pages show the first day the gap is 90% likely covered; if there is
  none, they say what to order and from whom.
- **Damp air**: three hours at 60% humidity or more, as the air would be inside at 15 °C.

## Design decisions

- **Damp air from the dew point, not outdoor humidity.** Damp December air outdoors is far drier
  once warmed inside, so an outdoor threshold raises alarms nobody can act on.
- **The 21-day boundary is a setting.** The task does not say if exactly 21 days left counts as
  "within 3 weeks" (asked, not answered). By default such a lot does not ship; **Settings** can change
  that, and every count follows.
- **One today.** A live forecast is moved to Fri 11 Dec by whole days and says its real date.
- **No AI model.** Every number is a count.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`): sample sensor data, a generated week of hourly humidity in four
warehouse zones, made because the contest data has none; in SCO's custom object `ZoneReading`. The Weather
page shows them as a check only: the plan's damp-air card comes from the forecast alone.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## More on setup

`setup.sh` checks the CSV files against `scripts/dataset.sha256`, uses the recorded forecast if
live weather fails (or with `--offline`), and can be run again.

`./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`). To check:
`printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC` lists `packline 1.0.0`.

`docker compose --profile offline down` stops Packline; `./setup.sh` restarts it.
`./setup.sh --reset` deletes the IRIS data in `external/`.

## Tests

Python 3 and pytest. The screen checks need Node.js 20.19 or later, `cd src/ui && npm ci` and
`npx playwright install --only-shell chromium` (about 550 MB together).

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 141 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript unit tests in the running container
./scripts/test-all.sh                                     # both, plus screen checks (after their install)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Sample zone sensor readings (generated): `src/python/packline/zones.py`, card `docs/DATASET.md`, `Zones.cls`; Weather page | + |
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

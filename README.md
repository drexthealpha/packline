# Packline

**TL;DR** Packline is a set of web pages for Sam, who runs the CrunchCo warehouse. It runs inside InterSystems
Supply Chain Orchestrator (SCO) and shows Sam each morning what to do first: late store orders, expired stock,
supplier calls, damp air and stock to sell off. Each task is an SCO issue, and ticking it off closes the issue.

## Install

You need:

- Docker with Compose v2, git, bash and curl, on Linux or macOS (Windows WSL2 is untested).
- **An amd64 (Intel or AMD) machine.** SCO's arm64 image has no working Embedded Python, so the
  stack is pinned to amd64. On Apple silicon, turn on Docker Desktop's Rosetta emulation
  (Settings, General), which is slower and untested.
- **About 6 GB of free disk**, 2 GB of RAM for Docker, free ports 52773 and 1972, and internet on the first run. No sudo is needed.
- **No Node.js**, because the built pages are committed in `src/web`.

```bash
git clone https://github.com/drexthealpha/packline.git
cd packline
./setup.sh          # about 2 minutes once the images are pulled
```

Open **http://localhost:52773/packline/** and sign in as `sam`, password `packline-demo` (demo values
from `packline.env`). Setup gives this user only what Packline and its IRIS BI
dashboard need. SCO's admin pages need the image's admin, `superuser`, with password `SYS`.

![The plan page, served by SCO](docs/monday.png)

> Tested from a fresh clone on Linux (Docker 29), SCO Community Edition 2026.1-1.7.3.

## How to read the Plan page

The contest data stops on Fri 11 Dec 2026, so "today" on every page is that Friday.
**Plan** shows a few cards in the order to act on them. Each card says what to do, who does it,
and **Next**, the one thing to do first. **Details** holds the reasons and the numbers. **Done**
closes the card's SCO issue. A red **High** badge means a manager should decide.

**The mark-down card is large on purpose.** Its first line names the rule and the share of stock
it catches: "21-day rule: 53% of stock can't go to stores." The second line says why it is
so high: nearly all stock in the contest data expires within 90 days.

## A 5-minute walk for reviewers

After a fresh `./setup.sh`:

1. **Plan**: card 1 reads "82 store orders are late". **Short on the shelf** below reads
   "104 short now", "4,380 on the way" and "91% likely in today".
2. On card 2 (pull expired stock), tap **Done**. It stays done after a reload, because SCO closed its issue.
   To do it by curl: `curl -u sam:packline-demo -X POST localhost:52773/packline/issues/DO-2026-12-11-pull/done`
3. **Issues**: the pull issue is closed there too. Of the 71 issues, 64 are SCO's own: its stock KPIs
   raise one for each lot to mark down or pick first. The page groups them by expiry week.
4. **Suppliers**: on Prairie Crunch Snacks, tap **Call**. Give PO 9c2e279b a new date and tap
   **Log the call**. The row then says "Called". To do it by curl:
   `curl -u sam:packline-demo -d '{"ref":"9c2e279b","date":"2026-12-17"}' -H 'Content-Type: application/json' localhost:52773/packline/suppliers/SUP-0005/call`
5. **Check that date in SCO.** Pages show only the first 8 characters of an id. Use the full id, or
   `%STARTSWITH` in SQL, because `uid = '9c2e279b'` finds nothing:

   ```bash
   curl -s -u sam:packline-demo localhost:52773/api/SC/scdata/v1/purchaseorders/9c2e279b-358d-4d10-88ce-0f309e8a6ee4
   printf "SELECT uid, committedDeliveryDate FROM SC_Data.PurchaseOrder WHERE uid %%STARTSWITH '9c2e279b'\nquit\n" | docker compose exec -T sco iris sql IRIS -U SC
   ```

   Both show `committedDeliveryDate` as the date you gave.
6. **Lots** opens on Gingerbread Cookies (PART004). Its next lot to ship expires 4 Jan. **Pick plan**
   for 150 takes three lots and skips the lot with exactly 21 days left. The data has no lot
   numbers, so the plan says to find each lot by item, expiry date and quantity.
7. **Weather**: the recorded forecast has damp air from Tuesday morning. On **Issues**, the damp-air
   issue lists three responses that SCO's workflow wrote.
8. The **IRIS BI dashboard**, in the menu, opens without a second sign-in. It shows on-time and late deliveries per supplier.

## How it works

![CSV files load into SCO's data model; cubes and KPIs feed SCO issues; the weather service bulk-uploads the forecast; Packline's REST API serves the pages](docs/architecture.png)

IRIS BI cubes back Packline's Business KPIs in SCO, and SCO raises an issue for each lot from them.
Packline raises one issue for each card, call and damp spell. A business process (BPL) analyses the
damp-air issue, and an hourly service loads the forecast into SCO. The rules are one Embedded Python
package, `src/python/packline`, and IRIS serves the React pages (`src/ui`).

## The four tasks

| Task | Where | Try it |
|---|---|---|
| 1 Supplier on-time KPI | cube `PacklineSupplierDelivery`, KPIs `kpi/SupplierOnTimeRate.json`, `kpi/LateSupplierDeliveries.json` | `curl -u sam:packline-demo localhost:52773/packline/kpis` |
| 2 Next-expiring lot API | `Packline.Lots` (SQL) behind `GET /packline/lots/next` | `curl -u sam:packline-demo 'localhost:52773/packline/lots/next?item=PART004&qty=150'` |
| 3 Humidity alerts | `Packline.HumidityService`; `Packline.DampAirSOP`; cube `PacklineHumidity`, KPIs `WarehouseHumidityHigh`, `OutdoorHumidityHigh` | `curl -u sam:packline-demo -X POST localhost:52773/packline/humidity/check`, then `curl -u sam:packline-demo localhost:52773/api/SC/scdata/v1/issues` |
| 4 Warehouse dashboard | cubes `PacklineStock`, `PacklineStoreOrders`, `PacklineRevenue`; KPIs `StockExpiringRate`, `StockPackFirst`, `LateStoreOrders`, `RevenueByBasket`; the pages; IRIS BI dashboard (`src/dfi`) | [the BI dashboard](http://localhost:52773/csp/packline-bi/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Packline/Warehouse.dashboard) |

How the numbers are worked out:

- **On time** means arriving by the date on the purchase order (KPI `SupplierOnTimeRate`).
- **Who to call**: a supplier with an overdue delivery of a short item, or a Poor or Very poor one that owes orders this week.
- **Short on the shelf** compares store orders due in 7 days with the stock that can ship.
- **Mark-down**: a lot with 21 days or fewer left cannot go to a store, and gift baskets follow the same
  rule. **Settings** can let this week's baskets take lots with over 14 days left.
- The **lateness forecast** uses a supplier's last 20 deliveries.
- **When a short part arrives** (`cover.py`): each delivery due this week counts with its supplier's
  chance of being on time. Pages show the first day the gap is 90% likely to be covered, or else
  what to order and from whom.
- **Damp air** means three hours at 60% humidity or more, once the outdoor air is warmed to 15 °C inside.

## Design decisions

- **Damp air from the dew point, not outdoor humidity.** Damp December air outdoors is far drier
  once warmed inside, so an outdoor threshold raises alarms nobody can act on.
- **The 21-day boundary is a setting.** The task does not say if exactly 21 days left is
  "within 3 weeks", and the organisers did not answer. By default such a lot does not ship, and
  **Settings** can change that.
- **No AI model.** Every number on the pages is a count from the data.

## Own dataset and Community Idea

**Zone sensors** (`docs/DATASET.md`) are sample data: a generated week of hourly humidity in four
warehouse zones, made because the contest data has none. They are stored in SCO's custom object
`ZoneReading`. The Weather page shows them only as a check, and the plan's damp-air card uses the forecast alone.

**[Ideas DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772)**: the Weather page's **Hourly checks**
box counts the production's errors by kind, so Sam sees why a weather check failed.

## More on setup

`setup.sh` checks the CSV files against `scripts/dataset.sha256`, and it is safe to run again. It
uses the recorded forecast if live weather fails, or with `--offline`.

`./setup.sh --ipm` installs Packline with IPM from the repo folder (`module.xml`). To check it, run
`printf 'zpm "list"\nhalt\n' | docker compose exec -T sco iris session IRIS -U SC`, which lists `packline 1.0.0`.

`docker compose --profile offline down` stops Packline, `./setup.sh` starts it again, and
`./setup.sh --reset` deletes the IRIS data in `external/`.

## Tests

The tests need Python 3 and pytest. The screen checks also need Node.js 20.19 or later,
`cd src/ui && npm ci` and `npx playwright install --only-shell chromium` (about 550 MB).

```bash
./setup.sh --data-only && python3 -m pytest -q tests      # 141 tests, no Docker needed
./scripts/test-iris.sh                                    # ObjectScript tests in the running container     
./scripts/test-all.sh                                     # both, plus screen checks (after their install)
./scripts/test-all.sh --quick                             # a quick pass: pytest and one API call per page
```

## Bonus Table

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | Generated zone sensor readings: `src/python/packline/zones.py`, `docs/DATASET.md`, `Zones.cls`; Weather page | + |
| Business Intelligence Visualization | | |
| Embedded Python | `src/cls/Packline/Board.cls`, `Humidity.cls`, `src/python/packline` | + |
| Docker Container Usage | `docker-compose.yml`, `setup.sh` | + |
| IPM Package Deployment | `module.xml`; `./setup.sh --ipm` installs it from the repo folder, and `zpm "list"` shows `packline 1.0.0`. Not yet in the registry | + |
| Online Demo | | |
| Implement an InterSystems Community Idea | [DPI-I-772](https://ideas.intersystems.com/ideas/DPI-I-772): `ProductionErrors.cls`, `src/python/packline/errstats.py`; Weather page, Hourly checks | + |
| Find a Bug in Supply Chain Orchestrator | | |
| Complete the Survey | | |
| First Article on Developer Community | | |
| Second Article on Developer Community | | |
| Video | | |

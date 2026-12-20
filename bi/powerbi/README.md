# Packline in Power BI

Whom should Sam call first? One page, live from Packline's API on SCO.

![The report](../../docs/powerbi.png)

## Open it

1. Start Packline: `./setup.sh` in the repo's root. http://localhost:52773/packline/ must open.
2. Install Power BI Desktop: `winget install -e --id Microsoft.PowerBI`
3. Open `Packline.pbix` (or `Packline.pbip`, the same report as text files).

## Refresh

1. **Home > Refresh.**
2. First time only: if Power BI asks how to sign in to `http://localhost:52773/packline`, choose **Anonymous**, then **Connect**. The queries send the demo sign-in (`sam` / `packline-demo`) themselves, as Basic auth.
3. First time only: if it asks for **Privacy levels**, choose **Organizational** for `http://localhost:52773/`, then **Save**. Supplier IDs from one Packline URL go into the next.

Slow PC: a refresh can take several minutes. When Packline is too busy to answer (500 to 504), the report asks again every 30 seconds, up to 5 tries.

Another port: **Home > Transform data > Edit parameters**, then change `BaseUrl`.

## Use it

1. **Call first** names the supplier to phone, in Packline's own call order.
2. Pick a supplier in **Supplier**, or click its bar.
3. The table lists its late shipments and open POs, most days late first.

## What it reads

| Table | URL (GET) | Fields |
|---|---|---|
| Suppliers | `http://localhost:52773/packline/board` | `suppliers`: `name`, `supplierId`, `otifPct`, `standing`, `callRank`, `callWhy`, `called` |
| Shipments and orders | `http://localhost:52773/packline/suppliers/<supplierId>`, once per `supplierId` in `/board` | `overdueInTransit`, `openPOs` |
| KPIs | `http://localhost:52773/packline/kpis` | `kpis`: `name`, `label`, `value` |

- **Call first** is the lowest `callRank` among suppliers not called today: the one Packline's Suppliers page names first.
- **Days late** is `daysLate` for a shipment. For an open PO it is the days past its due date, 0 if not due yet.
- The report only reads: nothing is written to SCO. Calls logged in Packline show after a refresh.

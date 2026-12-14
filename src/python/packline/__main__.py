"""python3 -m packline board  --data DIR | --iris URL  [--asof 2026-12-11] [--weather FILE.json] [--day21-ships] [--baskets-near-dated]
python3 -m packline lot ITEM --data DIR [--asof ...] [--min-days 21]
python3 -m packline remap SRC DST
python3 -m packline zones --out DIR    (Packline's own dataset, docs/DATASET.md)

DIR holds remapped CSV files (python3 -m packline remap dataset data/sc)."""
import argparse
import json
import sys

from . import board, csvdata, lots, plain, remap, scdata, weather, zones


def render(b):
    out = [f"Packline board, as of {b['asof']}", "", "Do first:"]
    out += [f"  {i}. {a}" for i, a in enumerate(b["actions"], 1)] or ["  nothing urgent"]
    out += ["", "Suppliers, worst first: OTIF (PO lines on time in full) and standing:"]
    for s in b["suppliers"]:
        out.append(f"  {s['name']:28} {plain.pct(s['otifPct']) if s['otifPct'] is not None else 'n/a':>6} {s['standing']:9} {s['linesOtif']}/{s['linesDue']} lines  "
                   f"{s['lateDeliveries']:3} late, avg {s['avgDaysLate']} d late, "
                   f"{s['inTransit']} in transit, {s['openPOsDueSoon']} POs owed <=7 d")
    e = b["expiring"]
    out += ["", f"Stock: {e['unitsOnHand']:.0f} units, {plain.pct(e['pctExpired'])} expired, "
                f"{plain.pct(e['pctExpiring'])} expiring within {e['windowDays']} days"]
    out.append(f"Late store orders: {b['lateSalesOrders']['count']} "
               f"(${b['lateSalesOrders']['unshipped']:,.2f} still unshipped)")
    out += ["", f"Parts short on the shelf for store orders shipping within {b['week']['days']} days:"]
    for r in b["week"]["short"]:
        out.append(f"  {r['name']:34} need {r['need']:.0f}, shippable {r['shippable']:.0f}, "
                   f"arriving {r['arriving']:.0f} ({r['inTransit']:.0f} in transit), short {r['shortfall']:.0f}")
    out += ["", "Stock by days to expiry: " + ", ".join(f"{x['band']} {x['units']:.0f}" for x in b["expiring"]["bands"])]
    out += ["", "Pack next (oldest lot that can still ship):"]
    for p in b["nextLots"]:
        lot = p["lot"]
        where = f"lot {lot['lotId'][:8]} exp {lot['expirationDate']} qty {lot['quantity']:.0f}" if lot else "NO SHIPPABLE LOT"
        out.append(f"  {p['productId']} {p['name']:34} {where}")
    out += ["", f"Revenue booked: ${b['revenue']['total']:,.2f} (shipped: ${b['revenue']['shipped']:,.2f})"]
    for r in b["revenue"]["products"]:
        out.append(f"  {r['name']:34} ${r['revenue']:>12,.2f}")
    return "\n".join(out)


def write_html(res, path):
    """The screens as one file that opens without a server: the built app from src/web with
    its styles inlined, every script chunk inlined through an import map (each chunk as a
    data: URL, imports between chunks renamed to bare names the map knows), and the board
    data embedded as window.BOARD."""
    import base64
    import os
    import re
    web = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "web")

    def read(rel):
        with open(os.path.join(web, rel), encoding="utf-8") as f:
            return f.read()

    def bare(js):
        # "./lots-abc.js" between two chunks -> "packline-asset/lots-abc.js"
        return re.sub(r'(["\'`])\./([A-Za-z0-9._-]+\.js)\1', r'\1packline-asset/\2\1', js)

    html = read("index.html")
    html = re.sub(r'<link rel="stylesheet"[^>]*href="\./([^"]+)"[^>]*>',
                  lambda m: "<style>" + read(m.group(1)) + "</style>", html)
    chunks = sorted(n for n in os.listdir(os.path.join(web, "assets")) if n.endswith(".js"))
    imports = {f"packline-asset/{n}": "data:text/javascript;base64,"
               + base64.b64encode(bare(read("assets/" + n)).encode("utf-8")).decode("ascii")
               for n in chunks}
    importmap = '<script type="importmap">' + json.dumps({"imports": imports}) + "</script>"
    html = re.sub(r'<script type="module"[^>]*src="\./assets/([^"]+)"[^>]*></script>',
                  lambda m: importmap + f'<script type="module">import "packline-asset/{m.group(1)}";</script>', html)
    data = json.dumps(res).replace("</", "<\\/")
    html = html.replace("</head>", "<script>window.BOARD = " + data + ";</script>\n</head>", 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(html)


def main(argv=None):
    ap = argparse.ArgumentParser(prog="packline")
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("board")
    src = b.add_mutually_exclusive_group(required=True)
    src.add_argument("--data", help="folder of remapped CSV files")
    src.add_argument("--iris", help="SQLAlchemy URL, e.g. iris://superuser:SYS@localhost:1972/SC")
    b.add_argument("--asof", default=board.SNAPSHOT)
    b.add_argument("--weather")
    b.add_argument("--threshold", type=int, default=weather.DEFAULT_THRESHOLD)
    b.add_argument("--json", action="store_true")
    b.add_argument("--html", metavar="FILE", help="write the Monday screen as one offline HTML file")
    b.add_argument("--day21-ships", action="store_true",
                   help="let a lot with exactly 21 days left still ship (default: it is skipped)")
    b.add_argument("--baskets-near-dated", action="store_true",
                   help="let this week's baskets take lots with over 14 days left (default: the stores' rule)")
    lot = sub.add_parser("lot")
    lot.add_argument("item")
    lot.add_argument("--data", required=True)
    lot.add_argument("--asof", default=board.SNAPSHOT)
    lot.add_argument("--min-days", type=int, default=board.SHIP_WINDOW_DAYS)
    lot.add_argument("--qty", type=float, help="plan a pick of this many units across lots")
    rm = sub.add_parser("remap")
    rm.add_argument("src")
    rm.add_argument("dst")
    zn = sub.add_parser("zones", help="write the zone sensor readings (seeded) as CSV")
    zn.add_argument("--out", required=True)
    zn.add_argument("--seed", type=int, default=zones.SEED)
    a = ap.parse_args(argv)

    if a.cmd == "zones":
        rows = zones.generate(a.seed)
        print("wrote", zones.write_csv(a.out, rows), f"({len(rows)} rows)")
        return 0

    if a.cmd == "remap":
        for name, (table, n) in remap.remap_dir(a.src, a.dst).items():
            print(f"{name:26} -> SC_Data.{table:20} {n:6} rows")
        return 0
    data = scdata.load_url(a.iris) if getattr(a, "iris", None) else csvdata.load(a.data)
    if a.cmd == "lot":
        if a.qty:
            res = lots.pick_plan(data["productInventory"], a.item, a.qty, a.asof, a.min_days)
        else:
            res = board.next_lot(data["productInventory"], a.item, a.asof, a.min_days)
        print(json.dumps(res, indent=2))
        return 0
    hum = None
    if a.weather:
        with open(a.weather) as f:
            hum = weather.summary(weather.readings(json.load(f)), a.threshold)
    res = board.monday_board(data, a.asof, hum, window=lots.window_for(a.day21_ships),
                             basket_near_dated=a.baskets_near_dated)
    if a.html:
        # The supplier sheets work offline too: one detail per supplier, embedded.
        res["supplierDetails"] = {s["supplierId"]: board.supplier_detail(data, s["supplierId"], a.asof)
                                  for s in res["suppliers"]}
        write_html(res, a.html)
        print("wrote", a.html)
    else:
        print(json.dumps(res, indent=2) if a.json else render(res))
    return 0


if __name__ == "__main__":
    sys.exit(main())

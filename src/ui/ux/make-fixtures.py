"""Write the API answers the screens need, as JSON files, so the UX checks and the
screenshots run without the SCO container.

Each answer is made by the same `packline` code that Packline.API calls inside IRIS
(Packline.Board, Packline.Humidity, Packline.Lots), on the contest CSV files and the NWS
forecast recorded on 10 Dec 2026, replayed as the stack's recorded mode replays it: against
the contest's week (mock/weather_mock.py), the warehouse hour at Fri 11 Dec, 07:00.

    python3 src/ui/ux/make-fixtures.py        (needs ./setup.sh --data-only once)
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(HERE)))
sys.path.insert(0, os.path.join(ROOT, "src", "python"))

from packline import alerts, board, csvdata, fit, lots, packweek, plain, remap, samples, weather, zones, errstats  # noqa: E402

plain.THIS_YEAR = 2026   # the dates as Sam read them that week

ASOF = "2026-12-11"
MONDAY = "2026-12-14"
NOW = weather.CONTEST_NOW
OUT = os.path.join(HERE, "fixtures")


# GET /bi/tables on a fresh stack, 20 Dec 2026 (the dashboard's four pivots, as rows).
BI_TABLES = json.loads(r'''{"tables": [{"name": "LateOrdersByStore", "title": "Late store orders: the 5 stores with the most", "columns": ["Late orders", "Order value $"], "rows": [{"label": "Riverbend Pharmacy", "values": [14, 1299.73]}, {"label": "Hilltop General Store", "values": [12, 1404.73]}, {"label": "Giftly Online", "values": [12, 1034.78]}, {"label": "Evergreen Grocers", "values": [9, 809.84]}, {"label": "Northpoint Foods", "values": [8, 799.85]}]}, {"name": "RevenueByBasket", "title": "Revenue booked by basket", "columns": ["Revenue $", "Baskets"], "rows": [{"label": "Winter Wonderland Grand Basket", "values": [79641.15, 885]}, {"label": "Chocolate Deluxe Basket", "values": [53091.15, 885]}, {"label": "Office Party Sharing Tray", "values": [50370.84, 916]}, {"label": "Nutcracker Nut Sampler", "values": [43991.2, 880]}, {"label": "Gingerbread House Kit Basket", "values": [38781.38, 862]}, {"label": "Classic Holiday Cookie Basket", "values": [38510.37, 963]}, {"label": "Peppermint Lovers Basket", "values": [31491, 900]}, {"label": "Fireside Snack Box", "values": [26091.3, 870]}]}, {"name": "HumidityByDay", "title": "Peak humidity inside by day", "columns": ["Measured peak %", "Peak humidity inside %"], "rows": [{"label": "Dec 11 2026", "values": [null, 53]}, {"label": "Dec 12 2026", "values": [null, 55]}, {"label": "Dec 13 2026", "values": [null, 43]}, {"label": "Dec 14 2026", "values": [null, 57]}, {"label": "Dec 15 2026", "values": [null, 94]}, {"label": "Dec 16 2026", "values": [null, 80]}, {"label": "Dec 17 2026", "values": [null, 41]}]}, {"name": "DampHoursByDay", "title": "Damp hours by day", "columns": ["Damp hours"], "rows": [{"label": "Dec 11 2026", "values": [0]}, {"label": "Dec 12 2026", "values": [0]}, {"label": "Dec 13 2026", "values": [0]}, {"label": "Dec 14 2026", "values": [0]}, {"label": "Dec 15 2026", "values": [21]}, {"label": "Dec 16 2026", "values": [4]}, {"label": "Dec 17 2026", "values": [0]}]}]}''')



def sco_view(b):
    """What Packline.Board adds on the stack, read back from SCO: the eight Business KPIs
    (worked out here from the same counts) and each line's issues, all open."""
    sup = b["suppliers"]
    due = sum(s["linesDue"] for s in sup)
    otif = sum(s["linesOtif"] for s in sup)
    missed = due - otif      # LatePOLines: the PO lines due that were not on time in full
    # SCO's issue KPI WarehouseHumidityHigh counts the damp spells open: ahead, and measured.
    damp = (len(b["humidity"]["spells"]) + len(b["humidity"].get("measured") or ())) if b.get("humidity") else 0
    pack = next(x["units"] for x in b["expiring"]["bands"] if x["band"] == "pack first")
    b["kpis"] = [
        # A raw KPI: SCO's value is the share to one decimal (1,989 of 2,455 lines: "81.0").
        {"name": "SupplierOTIF", "label": "Supplier PO lines on time in full",
         "value": f"{100 * otif / due:.1f}", "raw": otif, "base": due,
         "watching": 90, "warning": 80, "valueType": "raw"},
        {"name": "LatePOLines", "label": "PO lines missed (late or not in)", "value": missed,
         "watching": 250, "warning": 500, "valueType": "raw"},
        {"name": "StockExpiringRate", "label": "Stock that can't reach stores in time",
         "value": round(b["expiring"]["pctExpiring"]), "raw": b["expiring"]["unitsExpiring"],
         "base": b["expiring"]["unitsOnHand"], "watching": 10, "warning": 25, "valueType": "percentage"},
        {"name": "StockPackFirst", "label": "Stock to ship first (30 days or less left)",
         "value": round(100 * pack / b["expiring"]["unitsOnHand"]), "raw": pack,
         "base": b["expiring"]["unitsOnHand"], "watching": 5, "warning": 15, "valueType": "percentage"},
        {"name": "LateStoreOrders", "label": "Late store orders", "value": b["lateSalesOrders"]["count"],
         "watching": 20, "warning": 50, "valueType": "raw"},
        {"name": "RevenueByBasket", "label": "Revenue booked by basket", "value": round(b["revenue"]["total"]),
         "watching": 0, "warning": 0, "valueType": "raw"},
        {"name": "WarehouseHumidityHigh", "label": "Damp-air spells open", "value": damp,
         "watching": 1, "warning": 2, "valueType": "raw"},
        {"name": "OutdoorHumidityHigh", "label": "Outdoor humidity 85% or more (hours)",
         "value": b["humidity"]["outdoor"]["hours"], "watching": 1, "warning": 169, "valueType": "raw"},
    ]
    for k in b["kpis"]:      # Packline.SCO.Kpis: the exact share beside SCO's rounded value
        if k["name"] == "SupplierOTIF":
            k["exact"] = float(k["value"])
            k["valueIs"] = "SCO's value: the share of PO lines on time in full, one decimal"
        elif k.get("base"):
            k["scoValue"], k["value"] = k["value"], round(100 * k["raw"] / k["base"], 1)
            k["exact"] = k["value"]
            k["valueIs"] = "the share to one decimal (raw / base), as every page shows it; scoValue is SCO's own whole-number rounding"
    b["revenue"]["source"] = "SCO KPI RevenueByBasket"
    for s in sup:
        s["otifSource"] = "SCO KPI SupplierOTIF"
        s["lastCall"] = None
    for a in b["actionItems"]:
        a["status"], a["note"] = "open", None


def main():
    sc = os.path.join(ROOT, "data", "sc")
    if not os.path.exists(os.path.join(sc, "salesOrders.csv")):
        remap.remap_dir(os.path.join(ROOT, "data", "dataset"), sc)
    data = csvdata.load(sc)
    import importlib.util
    spec = importlib.util.spec_from_file_location("weather_mock", os.path.join(ROOT, "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    recorded = mock.shifted(mock.load(mock.HOURLY))      # what the offline mock answers
    # Packline.Humidity.Rows: each hour at the chocolate room set point (only readings a sensor
    # sent calibrate a zone, and a fresh install has none).
    setting = weather.WAREHOUSE_TEMP_C
    fits = fit.zone_fits([])
    inside = fit.typical_c(fits, setting)
    rows = fit.apply(weather.readings(recorded), fits, setting)
    issued = recorded["properties"].get("generatedAt")
    t = weather.DEFAULT_THRESHOLD
    since = NOW[:11] + "00:00"
    fit_view = {"zones": fits, "fitted": fit.any_fitted(fits), "settingC": setting, "lines": fit.lines(fits, setting)}

    hum = weather.summary(rows, t, since=since, inside_c=inside)
    hum["state"] = alerts.state_at(rows, NOW, t)
    hum["now"] = NOW
    hum.update(source="mock", issuedAt=issued)
    # What SCO's KPI WarehouseHumidityHigh raises (Packline.Humidity.Feed and WordIssues): one
    # issue per damp spell, on the record of its first hour; the zone sensors' spells too.
    view = zones.recorded_view(rows, NOW, t)
    keys, damp_uid = view["keys"], view["uids"]
    hum.update(spells=view["spells"], measured=view["measured"], basis=weather.basis_line(inside, fit_view["fitted"]),
               fit=fit_view)
    b = board.monday_board(data, ASOF, hum)
    sco_view(b)
    b["today"] = ASOF             # Packline.Board adds the server's today (Packline.Today)
    out = {"board": b}
    # The board after Prairie Crunch's call is logged, as GET /board answers it on the stack
    # (Packline.Board runs board.calls_logged on SCO's statuses): the fixture server gives this
    # answer once that call issue is closed, so the page shows the server's count, not its own.
    called = json.loads(json.dumps(b))
    for a in called["actionItems"]:
        if a["uid"] == "DO-2026-12-11-call-SUP-0005":
            a["status"] = "closed"
    out["board@closed:DO-2026-12-11-call-SUP-0005"] = board.calls_logged(called)
    out["humidity"] = {"location": weather.HOME, "threshold": t, "now": NOW,
                       "rule": weather.rule(t, inside), "source": "mock", "issuedAt": issued, "fit": fit_view,
                       "outdoor": weather.outdoor_high(rows, since, threshold=t),
                       "state": alerts.state_at(rows, NOW, t), "readings": rows,
                       "basis": hum["basis"], "spells": hum["spells"], "measured": hum["measured"],
                       "worstCase": weather.estimate_line() if hum["spells"] else None,
                       "step": (weather.warm_step(hum["spells"][0], t, inside) or weather.DAMP_STEP) if hum["spells"] else None}
    for s in b["suppliers"]:
        out[f"suppliers/{s['supplierId']}"] = dict(board.supplier_detail(data, s["supplierId"], ASOF), answers={})

    inv = data["productInventory"]
    for p in b["nextLots"]:
        item = p["productId"]
        # The lot API's own answer (Packline.Lots.Next calls packline.lots.next_answer).
        out[f"lots/next?item={item}"] = lots.next_answer(inv, item, ASOF, name=p["name"])
        for qty in (150, 500):
            ans = lots.next_answer(inv, item, ASOF, qty=qty, name=p["name"])
            if ans["shortfall"]:      # Packline.Board.ArrivalsJson on the stack
                ans["arrivals"] = board.arrivals_for(data, item, ASOF, ans["shortfall"])
            out[f"lots/next?item={item}&qty={qty}&minDays=21"] = ans

    issues = []
    for a in reversed(b["actionItems"]):
        if not (a["uid"] or "").startswith("DO-"):
            continue      # points at the damp-spell or SCO's mark-down issues below
        body = board.action_issue(a)
        issues.append({"uid": a["uid"], "kind": "doFirst",
                       "description": json.loads(body["issueData"]).get("text", body["description"]),
                       "severity": body["severity"], "objectType": body["impactedObjectType"],
                       "objectId": body["impactedObjectId"], "trigger": "PacklineDoFirst", "status": "open",
                       "note": "", "closed": "", "owner": a["owner"], "nextStep": a["nextStep"]})
    for k in reversed(keys):
        w = zones.spell_issue(k, inside)
        d = json.loads(w["issueData"])
        issues.append({"uid": damp_uid[k["key"]], "kind": "damp", "description": w["description"],
                       "severity": w["severity"], "objectType": "InsideHumidity", "objectId": k["key"],
                       "trigger": "WarehouseHumidityHigh", "status": "open", "note": "", "closed": "",
                       "owner": d["owner"], "nextStep": d["nextStep"]})
    # No outdoor watch issues: the setting is off by default (outdoor air in winter is dry inside).
    # What SCO's KPI task raises for its two lot KPIs (issueKpi): one issue per lot, each worded
    # by Packline.LotIssues (packline.lots.kpi_issue), as Packline.API.Issues returns them.
    names = {p["productId"]: p["name"] for p in b["nextLots"]}
    for i, lot in enumerate(reversed(lots.reached_alert(inv, ASOF))):
        w = lots.kpi_issue("StockPackFirst", lot, names.get(lot["productId"]))
        d = json.loads(w["issueData"])
        issues.append({"uid": f"KPI-PF-{i + 1:04d}", "kind": "packFirst", "description": w["description"],
                       "severity": 3, "objectType": "ProductInventory", "objectId": lot["lotId"],
                       "trigger": "StockPackFirst", "status": "open", "note": "", "closed": "",
                       "owner": d["owner"], "nextStep": d["nextStep"], "productId": lot["productId"],
                       "quantity": lot["quantity"], "expirationDate": lot["expirationDate"]})
    for i, lot in enumerate(b["expiring"]["markdown"]):
        w = lots.kpi_issue("StockExpiringRate", lot, lot["name"])
        d = json.loads(w["issueData"])
        issues.append({"uid": f"KPI-{i + 1:04d}", "kind": "kpi", "description": w["description"],
                       "severity": 2, "objectType": "ProductInventory", "objectId": lot["lotId"],
                       "trigger": "StockExpiringRate", "status": "open", "note": "", "closed": "",
                       "owner": d["owner"], "nextStep": d["nextStep"], "productId": lot["productId"],
                       "quantity": lot["quantity"], "expirationDate": lot["expirationDate"]})
    for a in b["actionItems"]:      # Packline.Board fills in SCO's mark-down issues on the stack
        if a["kind"] == "expiring":
            a["uids"] = [f"KPI-{i + 1:04d}" for i in range(len(b["expiring"]["markdown"]))]
            a["uid"] = a["uids"][0] if a["uids"] else None
    out["issues"] = {"count": len(issues), "issues": issues}
    out["humidity/check"] = weather.check_reply({"open": sum(1 for i in issues if i["kind"] == "damp" and i["status"] == "open")})
    # Packline.Zones.Json on a fresh stack: no real reading yet, Packline's generated sample
    # readings (sample-data/zone-readings.csv, loaded by setup) shown apart.
    sample = samples.zone_rows(samples.read_csv(os.path.join(ROOT, "sample-data", "zone-readings.csv")), zones.LOCATION)
    out["zones"] = zones.summary(sample, t, estimate=rows)
    # Packline.ProductionErrors.Json on the stack: two failed forecast fetches (the weather
    # source unreachable) and SCO's warning from the image, as the event log keeps them.
    fetch = ("ERROR #5002: ObjectScript error: <PYTHON EXCEPTION> *<class 'urllib.error.URLError'>: "
             "<urlopen error [Errno -2] Name or service not known>")
    out["production/errors"] = dict(errstats.stats([
        {"component": "Packline.HumidityService", "type": "error", "text": fetch, "time": "2026-12-10 11:00:12"},
        {"component": "Packline.HumidityService", "type": "error", "text": fetch, "time": "2026-12-10 12:00:12"},
        {"component": "Ens.ScheduleService", "type": "warning", "time": "2026-12-09 13:41:51",
         "text": "1 open user transaction found; committing before EnQueue(1)"}], 9, 0, 7,
        fetched="2026-12-10T13:00:05Z"),     # the next hour's fetch came in: put right
        production="SC.Core.BP.SCDefaultProduction")
    out["kpis"] = {"kpis": b["kpis"]}
    # Packline.API.BiTiles on the stack: the BI dashboard's KPI (Packline.KPI.Warehouse.%OnLoadKPI).
    wk = (b["expiring"].get("summary") or {}).get("weeks") or [{}]
    tiles = [("UnitsLate", "Units that can't reach stores in time", "#,#", b["expiring"]["unitsExpiring"]),
             ("MarkDownWeek", "Of those, to mark down this week", "#,#", wk[0].get("units", 0) if wk[0].get("days") == "1-7" else 0),
             ("PctExpiring", "% stock that can't reach stores in time", "#.#", b["expiring"]["pctExpiring"]),
             ("PctExpired", "% stock expired", "#.#", b["expiring"]["pctExpired"]),
             ("LateStoreOrders", "Late store orders", "#", b["lateSalesOrders"]["count"]),
             ("PartsShort", "Parts short this week", "#", len(b["week"]["short"])),
             ("WorstOTIF", "Worst on time in full so far %", "#.#", b["suppliers"][0]["otifPct"]),
             ("Revenue", "Revenue booked", "$#,#", b["revenue"]["total"]),
             ("RevenueShipped", "Revenue shipped", "$#,#", b["revenue"]["shipped"])]
    out["bi"] = {"kpi": "Packline/Warehouse", "caption": "Warehouse today",
                 "tiles": [dict({"name": n, "label": l, "format": f, "value": v},
                                **({"who": b["suppliers"][0]["name"]} if n == "WorstOTIF" else {})) for n, l, f, v in tiles]}
    # GET /bi/tables runs the IRIS BI dashboard's own pivots inside IRIS (Packline.API.BiTables),
    # so it has no Python twin here: these rows were read from a fresh stack on 20 Dec 2026.
    out["bi/tables"] = BI_TABLES
    # The Monday preview (Plan, "See Monday"): GET /board?asof=2026-12-14, Friday's data aged
    # three days; Packline.Board leaves SCO out of another day (no KPIs, no issue statuses).
    monday = board.monday_board(data, MONDAY, json.loads(json.dumps(hum)))
    monday["kpis"], monday["today"] = None, ASOF
    out[f"board?asof={MONDAY}"] = monday
    # The what-if on Orders (Packline.Board.WhatIfJson): the arrivals to choose from, and the
    # answer for the one a delay breaks (one and two days late) and for one it does not.
    choices = packweek.whatif_choices(data, ASOF)
    out["week/whatif"] = {"asof": ASOF, "choices": choices}
    hit = next(c for c in choices if c["breaksAfter"])
    calm = next(c for c in choices if c["breaksAfter"] is None)
    for c, n in ((hit, 1), (hit, 2), (calm, 1)):
        out[f"week/whatif?arrival={c['id']}&days={n}"] = packweek.whatif(data, ASOF, c["id"], n)
    # "Check everything" on For IT (Packline.Check.Json), as a fresh install answers it.
    sup = b["suppliers"]
    due, otif = sum(x["linesDue"] for x in sup), sum(x["linesOtif"] for x in sup)
    gb = out["lots/next?item=PART004&qty=150&minDays=21"]
    skipped = [x for x in gb["skipped"] if x.get("reason") != "no stock"]
    spells = len(hum["spells"])
    out["check"] = {"today": ASOF, "passed": 4, "of": 4, "checks": [
        {"task": 1, "title": "Supplier on time", "ok": True,
         "said": f"SCO's on-time figure is {100 * otif / due:.1f}%: {plain.num(otif)} of {plain.num(due)} order lines came on time and in full."},
        {"task": 2, "title": "Next lot to ship", "ok": True,
         "said": f"Next Gingerbread Cookies lot: {plain.day(gb['lot']['expirationDate'])}, {gb['lot']['daysLeft']} days left. "
                 f"{len(skipped)} lots with 21 days or fewer were skipped."},
        {"task": 3, "title": "Damp air alerts", "ok": True,
         "said": f"{plain.num(len(rows))} forecast hours came in. Damp spells ahead: {spells}, with an open SCO issue: {spells}."},
        {"task": 4, "title": "Warehouse dashboard", "ok": True,
         "said": f"The dashboard is there. Its {plain.num(b['expiring']['unitsExpiring'])} units too late for stores and "
                 f"{plain.num(b['lateSalesOrders']['count'])} late orders match SCO."}]}
    out["settings"] = {"setPointC": weather.WAREHOUSE_TEMP_C, "humidityThreshold": t, "outdoorIssue": False,
                       "day21Ships": False, "basketNearDated": False, "forecast": "recorded"}   # GET and POST /settings

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "api.json"), "w", encoding="utf-8") as f:
        json.dump({"_about": __doc__.strip().splitlines()[0], "routes": out}, f,
                  separators=(",", ":"), sort_keys=True)
    print(f"wrote {len(out)} answers to {os.path.relpath(os.path.join(OUT, 'api.json'), ROOT)}")


if __name__ == "__main__":
    main()

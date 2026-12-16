/// "Check everything" (GET /packline/check, the button on For IT): one check per contest task,
/// each run against the live install, each a pass or a fail with what it found in plain words.
///   1 SCO's supplier on-time KPI equals the share its cube counts (on time in full / due)
///   2 the next-lot answer for Gingerbread Cookies skips every lot too close to expiry and
///     plans a pick of 150 from lots that can still ship
///   3 the forecast came in through the weather pipeline, and every damp spell ahead has an
///     open SCO issue
///   4 the IRIS BI dashboard is there, and its stock and late-order tiles equal SCO's KPIs
Class Packline.Check
{

ClassMethod Json() As %String [ Language = python ]
{
    import iris, json
    from packline import plain, weather, zones

    today = iris.cls("Packline.Today").Date()
    sco = iris.cls("Packline.SCO")
    out = []

    def run(task, title, fn):
        try:
            ok, said = fn()
        except Exception as exc:          # a check that cannot run is a fail, with why
            ok, said = False, "Could not check: " + str(exc)[:200]
        out.append({"task": task, "title": title, "ok": bool(ok), "said": said})

    def kpi_rows():
        return {k["name"]: k for k in json.loads(sco.Kpis()._ToJSON())}

    def task1():
        v = json.loads(sco.KpiValue("SupplierOTIF")._ToJSON())["values"][0]["value"]
        counts = json.loads(sco.SupplierOTIF()._ToJSON()).values()
        due, otif = sum(c["due"] for c in counts), sum(c["otif"] for c in counts)
        mine = round(100.0 * otif / due, 1) if due else None
        ok = mine is not None and abs(float(v) - mine) < 0.05
        return ok, (f"SCO's on-time figure is {float(v):.1f}%: {plain.num(otif)} of {plain.num(due)} order lines came on time and in full."
                    if ok else f"SCO's on-time figure {v} differs from the count, {mine}%.")

    def task2():
        window = int(iris.cls("Packline.Lots").Window())
        a = json.loads(iris.cls("Packline.Lots").NextJson("PART004", today, window, 150))
        lot = a.get("lot")
        from datetime import date
        left = lambda iso: (date.fromisoformat(iso[:10]) - date.fromisoformat(today[:10])).days
        late = [l for l in a.get("plan", []) if left(l["expirationDate"]) <= window]
        skipped = [l for l in a.get("skipped", []) if l.get("reason") != "no stock"]
        ok = bool(lot) and lot["daysLeft"] > window and not late and all((l.get("daysLeft") or 0) <= window for l in skipped)
        if not lot:
            return False, "No lot of Gingerbread Cookies can ship."
        return ok, (f"Next Gingerbread Cookies lot: {plain.day(lot['expirationDate'])}, {lot['daysLeft']} days left. "
                    f"{len(skipped)} lots with {window} days or fewer were skipped.")

    def task3():
        hum = iris.cls("Packline.Humidity")
        rows = json.loads(hum.Rows())
        spells = weather.spells_ahead(rows, int(hum.Threshold()), hum.Now())
        issues = [i for i in json.loads(hum.Issues()) if i.get("zoneId") in (None, zones.ESTIMATE) and i["status"] == "open"]
        raised = [s for s in spells if weather.issue_of(s, issues)]
        ok = bool(rows) and len(raised) == len(spells)
        return ok, (f"{plain.num(len(rows))} forecast hours came in. Damp spells ahead: {len(spells)}, "
                    f"with an open SCO issue: {len(raised)}.")

    def task4():
        there = iris.cls("%DeepSee.UserLibrary.Utils")._FolderItemExists("Packline/Warehouse.dashboard")
        k = kpi_rows()
        b = json.loads(iris.cls("Packline.Board").Json(today, 0))
        stock_ok = int(k["StockExpiringRate"]["raw"]) == int(b["expiring"]["unitsExpiring"])
        late_ok = int(float(k["LateStoreOrders"]["value"])) == int(b["lateSalesOrders"]["count"])
        ok = bool(there) and stock_ok and late_ok
        return ok, (("The dashboard is there. " if there else "The dashboard is missing. ")
                    + f"Its {plain.num(b['expiring']['unitsExpiring'])} units too late for stores and "
                    + f"{plain.num(b['lateSalesOrders']['count'])} late orders " + ("match SCO." if stock_ok and late_ok else "differ from SCO."))

    run(1, "Supplier on time", task1)
    run(2, "Next lot to ship", task2)
    run(3, "Damp air alerts", task3)
    run(4, "Warehouse dashboard", task4)
    return json.dumps({"today": today, "passed": sum(r["ok"] for r in out), "of": len(out), "checks": out})
}

}

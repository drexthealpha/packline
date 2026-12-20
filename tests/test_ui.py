"""The screens in src/ui: every control is a shadcn/ui component, every installed
component is used, and the committed build in src/web is the one the source makes."""
import hashlib
import json
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UI = os.path.join(ROOT, "src", "ui")
SRC = os.path.join(UI, "src")
KIT = os.path.join(SRC, "components", "ui")
WEB = os.path.join(ROOT, "src", "web")
TOP = ["index.html", "package.json", "package-lock.json", "vite.config.ts", "tsconfig.json", "components.json"]


def _files(top, exts=(".ts", ".tsx")):
    for d, dirs, names in os.walk(top):
        dirs[:] = [x for x in dirs if x != "node_modules"]
        for n in names:
            if n.endswith(exts):
                yield os.path.join(d, n)


def _app_files():
    """Pages, layout and helpers: everything outside components/ui."""
    return [p for p in _files(SRC) if not p.startswith(KIT + os.sep)]


def test_no_raw_form_controls_outside_the_kit():
    raw = re.compile(r"<(button|input|select|textarea)\b")
    found = []
    for p in _app_files():
        for i, line in enumerate(open(p, encoding="utf-8"), 1):
            if raw.search(line):
                found.append(f"{os.path.relpath(p, ROOT)}:{i}: {line.strip()}")
    assert not found, "use the shadcn/ui component instead:\n" + "\n".join(found)


def test_every_installed_component_is_used():
    used = "\n".join(open(p, encoding="utf-8").read() for p in _app_files())
    kit = sorted(n[:-4] for n in os.listdir(KIT) if n.endswith(".tsx"))
    assert len(kit) >= 20
    # A kit part another kit part builds on counts as used (the command menu's window is the
    # kit's dialog).
    inner = {n: open(os.path.join(KIT, n + ".tsx"), encoding="utf-8").read() for n in kit}
    unused = [n for n in kit if f'"@/components/ui/{n}"' not in used
              and not any(f'"@/components/ui/{n}"' in inner[m] and f'"@/components/ui/{m}"' in used for m in kit if m != n)]
    assert not unused, f"installed but no page imports them: {unused}"


def _source_hash():
    names = [os.path.join(UI, f) for f in TOP] + list(_files(SRC, ("",)))
    rel = sorted(os.path.relpath(p, UI).replace(os.sep, "/") for p in names)
    h = hashlib.sha256()
    for f in rel:
        text = open(os.path.join(UI, f), encoding="utf-8").read().replace("\r\n", "\n")
        h.update((f + "\0" + text + "\0").encode("utf-8"))
    return h.hexdigest(), len(rel)


def test_committed_build_is_up_to_date_with_the_source():
    stamp = json.load(open(os.path.join(WEB, "build-stamp.json"), encoding="utf-8"))
    digest, n = _source_hash()
    assert (stamp["sha256"], stamp["files"]) == (digest, n), \
        "src/ui changed since the last build: cd src/ui && npm run build, then commit src/web"


def test_built_page_loads_only_files_that_exist():
    html = open(os.path.join(WEB, "index.html"), encoding="utf-8").read()
    refs = re.findall(r'(?:src|href)="\./([^"]+)"', html)
    assert any(r.endswith(".js") for r in refs) and any(r.endswith(".css") for r in refs)
    for r in refs:
        assert os.path.exists(os.path.join(WEB, r)), r
    # IRIS serves only names Packline.API's Asset route accepts.
    for r in refs:
        assert re.fullmatch(r"assets/[A-Za-z0-9._-]+\.(js|css)", r), r


def test_ux_fixtures_are_what_the_code_answers(data, weather_payload):
    """npm run check:ux and the screenshots use recorded API answers (src/ui/ux/fixtures);
    they must still be what packline computes, so the checks test today's screens."""
    import importlib.util
    from packline import alerts, board, weather
    routes = json.load(open(os.path.join(UI, "ux", "fixtures", "api.json"), encoding="utf-8"))["routes"]
    # The recorded weather as the stack replays it: the contest's week, now Fri 11 Dec 07:00.
    spec = importlib.util.spec_from_file_location("weather_mock", os.path.join(ROOT, "mock", "weather_mock.py"))
    mock = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mock)
    recorded = mock.shifted(weather_payload)
    # Each hour at the chocolate room set point, as Packline.Humidity.Rows: a fresh install has
    # no sensor readings, so no calibration.
    from packline import fit, zones
    fits = fit.zone_fits([])
    inside = fit.typical_c(fits, weather.WAREHOUSE_TEMP_C)
    rows = fit.apply(weather.readings(recorded), fits, weather.WAREHOUSE_TEMP_C)
    now = weather.CONTEST_NOW
    hum = weather.summary(rows, since=now[:11] + "00:00", inside_c=inside)
    hum["state"] = alerts.state_at(rows, now, weather.DEFAULT_THRESHOLD)
    hum["now"] = now
    hum.update(source="mock", issuedAt=recorded["properties"]["generatedAt"])
    view = zones.recorded_view(rows, now)
    hum.update(spells=view["spells"], measured=view["measured"], basis=weather.basis_line(inside, False),
               fit={"zones": fits, "fitted": False, "settingC": weather.WAREHOUSE_TEMP_C,
                    "lines": fit.lines(fits, weather.WAREHOUSE_TEMP_C)})
    fresh = json.loads(json.dumps(board.monday_board(data, "2026-12-11", hum)))
    # What the stack adds from SCO (KPI values, issue status, last call) is left out here.
    got = json.loads(json.dumps(routes["board"]))
    got.pop("kpis")
    assert got.pop("today") == "2026-12-11"      # Packline.Today, added by Packline.Board
    got["revenue"].pop("source")
    for s in got["suppliers"] + fresh["suppliers"]:
        s.pop("otifSource"), s.pop("lastCall", None)
    for a in got["actionItems"]:
        a.pop("status"), a.pop("note")
        if a["kind"] == "expiring":     # SCO's mark-down issue uids, filled in on the stack
            a.update(uid=None, uids=[])
    assert got == fresh, "run: npm run fixtures (in src/ui)"
    assert [k["name"] for k in routes["board"]["kpis"]] == [
        "SupplierOTIF", "LatePOLines", "StockExpiringRate", "StockPackFirst", "LateStoreOrders",
        "RevenueByBasket", "WarehouseHumidityHigh", "OutdoorHumidityHigh"]
    kpi_files = sorted(f[:-5] for f in os.listdir(os.path.join(ROOT, "kpi")))
    assert kpi_files == sorted(k["name"] for k in routes["board"]["kpis"])
    assert {"humidity", "issues", "suppliers/SUP-0005", "lots/next?item=PART004", "zones"} <= set(routes)
    from packline import samples, zones
    # A fresh stack: no real reading, the generated sample readings shown apart.
    sample = samples.zone_rows(samples.read_csv(os.path.join(ROOT, "sample-data", "zone-readings.csv")), zones.LOCATION)
    assert routes["zones"] == json.loads(json.dumps(zones.summary(sample, estimate=rows))), "run: npm run fixtures (in src/ui)"
    errs = routes["production/errors"]
    assert errs["errors"] == sum(g["count"] for g in errs["groups"] if g["type"] == "error")
    for issue in routes["issues"]["issues"]:
        # SCO keeps 128 characters; a longer "Do first" line is shown whole from issueData.
        assert issue["kind"] == "doFirst" or len(issue["description"]) <= 128
        assert not re.search(r"\d{4}-\d\d-\d\d", issue["description"]) and "…" not in issue["description"]


def test_supplier_card_and_menu_share_one_call_count(data):
    """Card 3 and the menu's Suppliers count both read the server's count of the calls still
    open (GET /board: board.calls_logged on SCO's statuses, the card's callsLeft); the page
    recounts nothing, so any client of the API reads the same "Call 2" after a call."""
    from packline import board
    api = open(os.path.join(UI, "src", "lib", "api.ts"), encoding="utf-8").read()
    side = open(os.path.join(UI, "src", "components", "app-sidebar.tsx"), encoding="utf-8").read()
    plan = open(os.path.join(UI, "src", "pages", "monday.tsx"), encoding="utf-8").read()
    assert '"/suppliers": callsLeft(b)' in side
    assert "callFace" not in api + plan and "openCalls" not in api + plan + side
    b = board.monday_board(data, "2026-12-11")
    card = next(c for c in b["cards"] if c["kind"] == "suppliers")
    assert [c["member"] for c in card["calls"]] == [i for i in card["members"] if b["actionItems"][i]["kind"] == "call"]
    assert card["calls"][0]["nextStep"] == card["nextStep"] and card["callsLeft"] == 3
    # The fixture the screen checks use after Prairie's call is the server's own answer.
    routes = json.load(open(os.path.join(UI, "ux", "fixtures", "api.json"), encoding="utf-8"))["routes"]
    after = next(c for c in routes["board@closed:DO-2026-12-11-call-SUP-0005"]["cards"] if c["kind"] == "suppliers")
    assert after["headline"] == "Call 2 suppliers today, Cocoa Ridge Chocolatiers first." and after["callsLeft"] == 2


def test_bi_dashboard_sizes_the_score_rows_to_their_content():
    """The IRIS BI dashboard's score cards take only the rows their one line of numbers needs:
    4 of 24 grid rows for Stock today (it holds Back to Packline too), 3 for the call-first card
    and the revenue totals, so the four tables (suppliers, revenue, stock by days left, late
    orders by store: the last three on SCO's KPI cubes) get the rows they need and the charts
    the rest; every column of widgets fills the grid exactly. The two columns are balanced (late
    orders and revenue on the left, suppliers and stock on the right) so that at 1366 x 800 every
    table shows all its rows and both charts keep their axis labels, with no scrolling."""
    import re
    xml = open(os.path.join(ROOT, "src", "dfi", "Packline", "Warehouse.dashboard.xml")).read()
    rows = int(re.search(r'gridRows="(\d+)"', xml).group(1))
    w = {m.group(1): (m.group(2), int(m.group(3)), int(m.group(4)), int(m.group(5)))
         for m in re.finditer(r'<widget name="(\w+)" type="(\w+)".*?homeRowL="(\d+)" homeColL="(\d+)" colSpanL="\d+" rowSpanL="(\d+)"', xml)}
    w = {k: (t, row, span) for k, (t, row, col, span) in w.items()}
    assert rows == 24
    assert all(span == (4 if name == "Today" else 3) for name, (t, row, span) in w.items() if t == "scoreCardWidget")
    assert (w["Suppliers"][2], w["Revenue"][2], w["Stock"][2], w["LateOrders"][2]) == (7, 8, 5, 6)
    for col in (("Today", "LateOrders", "Revenue", "Humidity"), ("Calls", "Suppliers", "RevenueTotal", "Stock", "DampHours")):
        at = 0
        for name in col:
            assert w[name][1] == at, name
            at += w[name][2]
        assert at == rows


def test_bi_charts_carry_overrides_the_viewer_applies():
    """IRIS BI looks a pivot widget's chart override up by the widget's subtypeClass (the Zen
    chart class: lineChart, barChart for a column chart), so a widget without it shows the
    stock chart: legend on, default colours. Each chart names its class three times alike,
    hides the legend (legendPos none and the legend override) and uses Packline's colours;
    each table and score row has its own style override."""
    import re
    xml = open(os.path.join(ROOT, "src", "dfi", "Packline", "Warehouse.dashboard.xml")).read()
    charts = re.findall(r'<widget name="(\w+)" type="pivot" subtype="(\w+)" subtypeClass="(\w*)".*?</widget>', xml, re.S)
    widgets = {m.group(1): m.group(0) for m in re.finditer(r'<widget name="(\w+)".*?</widget>', xml, re.S)}
    seen = 0
    for name, subtype, cls in charts:
        body = widgets[name]
        if subtype == "pivot":
            assert "_type:'pivotTable'" in body, name
            continue
        seen += 1
        assert cls == {"columnChart": "barChart"}.get(subtype, subtype), name
        assert f'<override name="{cls}">' in body and f"_type:'{cls}'" in body, name
        if name == "Humidity":
            # Two lines, measured (real readings) first, then the estimate. The widget's title names
            # them by colour; no legend box, so at 1366 x 800 the chart keeps its axis labels
            # (a legend above or beside the plot took their room).
            assert "orange your readings, green worst case" in body and "legendVisible:'false'" in body, name
            assert "seriesColorsOverride:'#c66c00,#1f744f'" in body, name
            assert '<property name="legendPos">none</property>' in body, name
            continue
        assert '<property name="legendPos">none</property>' in body, name
        assert "{hidden:true,_type:'chartLegend'}" in body, name
        assert re.search(r"seriesColorsOverride:'#(1f744f|c66c00)'", body), name
    assert (seen, len(charts)) == (2, 6)
    # The tables of Task 4 read SCO's KPI cubes, not a SQL or hand-filled KPI.
    for pivot, cube in (("SupplierOnTime", "PacklineSupplierOTIF"), ("RevenueByBasket", "PacklineRevenue"),
                        ("StockByExpiry", "PacklineStock"), ("LateOrdersByStore", "PacklineStoreOrders")):
        assert f'dataSource="Packline/{pivot}.pivot"' in xml
        src = open(os.path.join(ROOT, "src", "dfi", "Packline", f"{pivot}.pivot.xml")).read()
        assert f'cubeName="{cube}"' in src, pivot
    assert xml.count("_type:'scoreCard'") == 3
    # "On time in full % 59.4" read like the overall 81.0; it is the worst supplier's,
    # and says so beside its name. No resize handles, as on the Packline pages.
    assert 'label="Worst supplier so far"' in xml and 'label="Its on time %"' in xml
    assert 'canResize="false" canModify="false"' in xml


def test_bi_supplier_table_gives_otif_rates_next_to_the_counts():
    """Task 1's rate on the dashboard's supplier table: per supplier the PO lines on time in
    full, missed, their total and OTIF % (the cube's otifPct, the KPI's measure), with an All
    suppliers row (1,989 of 2,455: 81.0). Only due lines count (the KPI's condition), and the
    pivot sums no column, so the % is never added up."""
    xml = open(os.path.join(ROOT, "src", "dfi", "Packline", "SupplierOnTime.pivot.xml")).read()
    assert 'rowTotals="false" columnTotals="false"' in xml
    assert '<filter spec="[due].[H1].[flag].&amp;[Yes]"' in xml
    cols = re.findall(r'<columnLevel spec="[^"]*" text="([^"]+)"', xml)
    assert cols == ["On time in full", "Missed", "Total", "% on time in full"]
    assert "[Measures].[otifPct]" in xml and "[supplier].[All supplier]" in xml
    # Worst supplier first: the rows sorted by OTIF %, lowest at the top.
    assert 'orderEnabled="true" orderExpression="[Measures].[otifPct]" orderDirection="BASC"' in xml
    kpi = json.load(open(os.path.join(ROOT, "kpi", "SupplierOTIF.json")))["deepseeKpiSpec"]
    assert kpi["kpiMeasure"] == "otifPct" and kpi["kpiConditions"] == ["[due].[H1].[flag].&[Yes]"]


# Words a warehouse manager should never meet on a page: command-line flags, setup commands,
# HTTP verbs, "API", and camelCase field names (removalDate, warehouseTempC).
DEV_WORDS = re.compile(r"(?<![\w/-])--[a-z]|\b[Ss]et ?point\b|\./setup|setup\.sh|packline\.env|\bcurl\b|\b(?:GET|POST|API)\b|\b[a-z]+[A-Z][A-Za-z]*\b")
# The API's own notes for developers, never shown on a page: the KPI answer's note, the lot
# answer's date glossary, and the raw error texts behind the plain one ("said").
API_NOTES = {"valueIs", "dates"}
RAW_ERRORS = {"example", "kind", "label"}


def test_page_text_has_no_command_or_field_words():
    """Every sentence the server writes for a page (the recorded answers: cards, Details, issue
    texts, the damp-air and lot lines) is in plain words. npm run check:ux checks the rendered
    pages, tooltips included, with the same pattern (ux/laws.mjs, U2 R19)."""
    routes = json.load(open(os.path.join(UI, "ux", "fixtures", "api.json"), encoding="utf-8"))["routes"]
    bad = []

    def walk(o, path):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in API_NOTES or (path[:1] == ["production/errors"] and k in RAW_ERRORS):
                    continue
                walk(v, path + [k])
        elif isinstance(o, list):
            for v in o:
                walk(v, path)
        elif isinstance(o, str) and " " in o and DEV_WORDS.search(o):
            bad.append(f"{'.'.join(path)}: {o[:100]}")
    walk(routes, [])
    assert not bad, "\n".join(bad[:20])
    laws = open(os.path.join(UI, "ux", "laws.mjs"), encoding="utf-8").read()
    assert "U2 R19" in laws and "DEV_WORDS" in laws


def test_every_screen_has_a_word_budget():
    """The screen checks hold each screen and state Sam sees to a word budget (all its visible
    text, data included): every state they visit has one, so a new screen cannot skip it."""
    import re
    states = open(os.path.join(UI, "ux", "states.mjs"), encoding="utf-8").read()
    laws = open(os.path.join(UI, "ux", "laws.mjs"), encoding="utf-8").read()
    names = re.findall(r'^  \{ name: "([\w-]+)"|^    name: "([\w-]+)"', states, re.M)
    names = [a or b for a, b in names]
    budget = dict(re.findall(r'^  "([\w-]+)": (\d+),$', laws.split("const WORD_BUDGET = {", 1)[1].split("}", 1)[0], re.M))
    assert names and set(names) <= set(budget), set(names) - set(budget)
    assert 'check("C", "Every screen within its word budget' in laws


def test_worst_case_label_is_the_same_on_the_card_and_weather():
    """The estimate of humidity inside is labelled a worst case wherever its number is shown, in
    one set of words (weather.estimate_line): the damp card (its why line beside the "Worst case"
    face), and the Weather page, beside the spell (the humidity answer's worstCase, from
    Packline.Humidity), whose peak column says "worst case"."""
    from packline import weather
    page = open(os.path.join(UI, "src", "pages", "weather.tsx"), encoding="utf-8").read()
    cls = open(os.path.join(ROOT, "src", "cls", "Packline", "Humidity.cls"), encoding="utf-8").read()
    routes = json.load(open(os.path.join(UI, "ux", "fixtures", "api.json"), encoding="utf-8"))["routes"]
    assert '"worstCase": weather.estimate_line() if spells else None' in cls
    assert routes["humidity"]["worstCase"] == weather.estimate_line()
    assert weather.estimate_line().startswith("Worst case: ") and "reading replaces it" in weather.estimate_line()
    assert "{h.worstCase}" in page and "Peak, worst case" in page and "Peak, estimate" not in page


def test_phone_dashboard_has_the_dashboards_tables():
    """Task 4 on a phone: #/warehouse shows the IRIS BI dashboard's tables and charts too (late
    orders by store, revenue by basket, humidity and damp hours by day), read from the
    dashboard's own pivots through GET /bi/tables, not worked out a second way."""
    api = open(os.path.join(ROOT, "src", "cls", "Packline", "API.cls"), encoding="utf-8").read()
    assert '<Route Url="/bi/tables" Method="GET" Call="BiTables"/>' in api
    for pivot in ("LateOrdersByStore", "RevenueByBasket", "HumidityByDay", "DampHoursByDay"):
        assert f'"{pivot}"' in api
        assert os.path.exists(os.path.join(ROOT, "src", "dfi", "Packline", f"{pivot}.pivot.xml"))
    assert "%GetMDXFromPivot" in api
    page = open(os.path.join(ROOT, "src", "ui", "src", "pages", "warehouse.tsx"), encoding="utf-8").read()
    assert '"bi/tables"' in page

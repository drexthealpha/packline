"""What the docs say about how Packline runs is what the files do: the containers, the platform,
the way to and from the IRIS BI dashboard."""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _read(*path):
    return open(os.path.join(ROOT, *path), encoding="utf-8").read()


def _services():
    """The service names under docker-compose.yml's services: (two-space indented keys)."""
    compose = _read("docker-compose.yml").split("\nservices:\n", 1)[1].split("\nvolumes:\n", 1)[0]
    return re.findall(r"^  ([a-z][\w-]*):\s*$", compose, re.M)


def test_the_app_runs_from_volumes_not_the_clone():
    """Nothing a running container reads is bind-mounted from the clone: SCO, the web gateway and
    the weather mock read Docker volumes, which setup.sh fills (copy_in) and --reset deletes, so
    moving or deleting the clone does not stop Packline."""
    compose = _read("docker-compose.yml")
    mounts = re.findall(r"^      - (\S+):(/\S+)", compose, re.M)
    assert mounts and all(not src.startswith((".", "/")) for src, _ in mounts), mounts
    named = compose.split("\nvolumes:\n", 1)[1]
    assert all(re.search(rf"^  {src}:\s*$", named, re.M) for src, _ in mounts)
    setup = _read("setup.sh")
    assert "copy_in" in setup and "down -v" in setup.split('if [ "$MODE" = "--reset" ]', 1)[1].split("\nfi\n", 1)[0]


def test_architecture_picture_names_every_container_compose_runs():
    """docs/architecture.svg (the source of architecture.png) names each compose service as a
    container, says how many there are, and claims no single container."""
    svg = _read("docs", "architecture.svg")
    services = _services()
    assert services == ["sco", "webgateway", "weather-mock"]
    words = {1: "one", 2: "two", 3: "three", 4: "four"}
    assert f"runs {words[len(services)]} containers: {', '.join(services[:-1])} and {services[-1]}" in svg
    for s in services:
        assert f">Container {s}" in svg, s
    assert not re.search(r"one (Docker )?container", svg, re.I)
    # The PNG the README shows is rendered from this SVG at 1.5x (rsvg-convert -z 1.5, as the
    # SVG says): its size follows the SVG's, so a re-drawn SVG without a re-render shows here.
    import struct
    with open(os.path.join(ROOT, "docs", "architecture.png"), "rb") as f:
        w, h = struct.unpack(">II", f.read(24)[16:24])
    sw, sh = map(int, re.search(r'<svg[^>]* width="(\d+)" height="(\d+)"', svg).groups())
    assert (w, h) == (round(sw * 1.5), round(sh * 1.5))
    assert "rsvg-convert -z 1.5" in svg
    # The README draws the same architecture as a Mermaid diagram: each container compose runs
    # is named in it, with its data flow (contest CSVs, Data Integration, KPIs, the pages and BI).
    readme = _read("README.md")
    diagram = readme.split("```mermaid", 1)[1].split("```", 1)[0]
    for s in services:
        assert f'"{s}: ' in diagram, s
    for part in ("Contest CSVs", "Data Integration", "SC_Data tables", "KPIs", "Issues", "IRIS BI"):
        assert part in diagram, part


def test_platform_statement_agrees_with_compose():
    """One statement about arm64: compose asks for the amd64 image on every host, and both the
    README's platform line and compose's comment say arm64 hosts are untested under emulation.
    Neither says arm64 works or is "Not supported" while the other says it is emulated."""
    compose = _read("docker-compose.yml")
    readme = _read("README.md")
    assert re.search(r"^    platform: linux/amd64$", compose, re.M)
    # The comment block right above the platform line.
    lines = compose.splitlines()
    at = lines.index("    platform: linux/amd64")
    block = []
    while lines[at - 1 - len(block)].strip().startswith("#"):
        block.insert(0, lines[at - 1 - len(block)].strip("# "))
    comment = " ".join(block)
    line = next(l for l in readme.splitlines() if "arm64" in l)
    for text in (comment, line):
        assert "untested" in text and "emulat" in text, text
        assert "Embedded Python" in text, text
    assert "Not supported" not in readme and "x86-64" in readme
    assert not re.search(r"arm64[^.\n]*\bworks\b", readme + compose)


def test_bi_dashboard_has_a_way_back_and_the_apps_name():
    """The IRIS BI dashboard reads as part of Packline: its tab title follows the pages'
    "<page> · Packline", a "Back to Packline" button in its first widget returns to the Plan,
    and the pages open it in the same tab without IRIS's portal bar, under one label."""
    xml = _read("src", "dfi", "Packline", "Warehouse.dashboard.xml")
    assert 'title="Warehouse dashboard · Packline"' in xml
    first = re.search(r'<widget name="Today".*?</widget>', xml, re.S).group(0)
    assert 'showToolbar="true"' in first
    assert re.search(r'<control name="BackToPackline" action="navigate" target="" targetProperty="/packline/" '
                     r'location="widget"[^>]*label="Back to Packline"', first)
    api = _read("src", "ui", "src", "lib", "api.ts")
    url = re.search(r'export const BI_DASHBOARD = "([^"]+)"', api).group(1)
    assert "DASHBOARD=Packline/Warehouse.dashboard" in url and "EMBED=1" in url
    for page in (("components", "app-sidebar.tsx"), ("pages", "monday.tsx")):
        src = _read("src", "ui", "src", *page)
        # The menu opens the phone page (#/warehouse) on a phone, the IRIS BI dashboard otherwise.
        link = re.search(r"<a href=\{(?:mobile \? \"#/warehouse\" : )?BI_DASHBOARD\}[^>]*>", src).group(0)
        assert "_blank" not in link, page
        assert "Warehouse dashboard" in src, page
    readme = _read("README.md")
    assert "**Warehouse dashboard**" in readme and "**Back to Packline**" in readme


def test_dashboard_opens_in_packlines_quiet_viewer():
    """Leaving IRIS's dashboard viewer logged one console error per pivot: each pivot's unload
    handler asks the server to drop its last result, the browser refuses the request while the
    page is being left, and Zen reports the failed HyperEvent in a blocked alert. Packline opens
    the dashboard in Packline.BI.Viewer, IRIS's viewer with one change: a server-call error
    while the page is being left is dropped; at any other time it is shown as before."""
    cls = _read("src/cls/Packline/BI/Viewer.cls")
    assert "Extends %DeepSee.UserPortal.DashboardViewer" in cls
    assert "packlineLeaving = true" in cls and "invokeSuper('onServerMethodError', arguments)" in cls
    # Opening it logged one more per chart: Chrome refuses the empty unload handler IRIS's chart
    # page puts on each chart's svg. The charts draw through Packline.BI.SVGPage, without it.
    assert 'c.svgPage = "Packline.BI.SVGPage"' in cls
    svg = _read("src/cls/Packline/BI/SVGPage.cls")
    assert "Extends %ZEN.SVGComponent.svgPage" in svg and '$replace(%PacklineOut, "onunload=""zenUnload();""", "")' in svg
    api = _read("src/ui/src/lib/api.ts")
    assert 'BI_DASHBOARD = "/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard' in api
    for f in ("README.md", "setup.sh", "tests/iris/Packline/Test/SignIn.cls"):
        assert "DashboardViewer.zen" not in _read(f), f


def test_scripts_keep_unix_line_endings():
    """A Windows clone with autocrlf, then run from WSL2, must still get LF in setup.sh and the
    other files the containers read: .gitattributes forces it."""
    attrs = _read(".gitattributes")
    for pattern in ("*.sh", "*.py", "*.cls", "*.xml", "*.csv", "*.env"):
        assert f"{pattern} text eol=lf" in attrs, pattern


def test_dashboard_axis_titles_fit_their_charts():
    """The humidity chart's y-axis title was cut off ("% inside (shaded: dan"), being
    longer than the chart is tall. Axis titles stay a few characters; what the shading means
    goes in the widget's title, which has the chart's whole width."""
    import re
    dash = open(os.path.join(ROOT, "src", "dfi", "Packline", "Warehouse.dashboard.xml"), encoding="utf-8").read()
    titles = re.findall(r"yAxisList:\[\{[^\]]*?title:'([^']*)'", dash)
    assert titles and all(len(t) <= 12 for t in titles), titles
    assert 'title="Peak humidity inside: orange your readings, green worst case (shaded: damp)"' in dash


def test_setup_rerun_replaces_no_class_under_a_running_job():
    """Reviewers rerun ./setup.sh (one rerun came 16 s after the first). A rerun recompiled every class,
    some under a running SOP ("CLASS DOES NOT EXIST ... Packline.ExpiringLotSOP.Thread1") or a
    running service (a "recompiled" warning). Now setup compiles only changed classes ("u"),
    each persistent class carries its storage in the source (else the compiler's storage made
    it differ on every load, so it was always recompiled), SCO's tasks are held first
    (Setup.Settle), and CI and FULL=1 test-all rerun setup and check for new production errors."""
    setup = _read("setup.sh")
    assert '$system.OBJ.LoadDir("/opt/packline/src/cls", "cku", , 1)' in setup
    assert setup.index("Packline.Setup).Settle()") < setup.index('LoadDir("/opt/packline/src/cls"')
    cls = _read("src", "cls", "Packline", "Setup.cls")
    assert '"ck-d")' not in cls and cls.count('"cku-d")') >= 4 and "ClassMethod Settle()" in cls
    persistent = re.compile(r"^Class [\w.]+ Extends \(?[^\n]*(%Persistent|Ens\.Request|Ens\.Response|Ens\.BusinessProcessBPL)|ClassType = persistent", re.M)
    for d in ("cls", "di"):
        for dp, _, fs in os.walk(os.path.join(ROOT, "src", d)):
            for f in fs:
                if f.endswith(".cls"):
                    s = open(os.path.join(dp, f), encoding="utf-8").read()
                    if persistent.search(s):
                        assert re.search(r"^Storage \w+", s, re.M), f
    ci = _read(".github", "workflows", "ci.yml")
    i = ci.index("run: ./setup.sh\n")
    assert "./setup.sh\n          ./scripts/production-errors.sh check" in ci[i:i + 400]
    assert "== 1b ./setup.sh again" in _read("scripts", "test-all.sh")
    assert "IsError = 1" in _read("scripts", "production-errors.sh") and "failed production messages" in _read("scripts", "test-iris.sh")


def test_cubes_the_kpis_read_are_never_rebuilt_during_a_kpi_run():
    """./setup.sh --ipm stopped 1 time in 2 inside SCO's KPI task ("SQLCODE -51 ...
    LITERAL (1) found", here also "<INVALID OREF>ExtractDrillThroughSelect"): the hourly
    service, started a moment before, rebuilt PacklineDampAir while setup's run of the task
    queried it. Every cube build goes through Packline.LotIssues.BuildCube, which takes the
    KPI task's own lock (^Packline("KpiTask"), as RunKpiTask does)."""
    cls_dir = os.path.join(ROOT, "src", "cls", "Packline")
    hits = []
    for base, _, files in os.walk(cls_dir):
        for f in files:
            text = open(os.path.join(base, f), encoding="utf-8").read()
            if "%BuildCube(" in text:
                hits.append(os.path.relpath(os.path.join(base, f), cls_dir))
    assert hits == ["LotIssues.cls"], hits
    lot = _read("src/cls/Packline/LotIssues.cls")
    build = lot.split("ClassMethod BuildCube(", 1)[1].split("\n}\n", 1)[0]
    run = lot.split("ClassMethod RunKpiTask(", 1)[1].split("\n}\n", 1)[0]
    assert 'lock +^Packline("KpiTask")' in build and 'lock -^Packline("KpiTask")' in build
    assert 'lock +^Packline("KpiTask")' in run
    assert 'LotIssues).BuildCube("PacklineDampAir")' in _read("src/cls/Packline/Humidity.cls")


def test_bi_dashboard_on_a_phone_opens_its_phone_page():
    """The IRIS BI dashboard is laid out for a laptop (a phone draws it at about 40%). On a phone
    its viewer opens Packline's phone page of the same figures (#/warehouse), which links back
    with FULL=1; the menu's link goes there too on a phone."""
    viewer = _read("src", "cls", "Packline", "BI", "Viewer.cls")
    assert "window.screen.width < 768" in viewer and "location.replace('/packline/#/warehouse')" in viewer
    assert "indexOf('FULL=1') < 0" in viewer
    app = _read("src", "ui", "src", "App.tsx")
    assert '<Route path="/warehouse" element={<WarehousePage />} />' in app
    page = _read("src", "ui", "src", "pages", "warehouse.tsx")
    assert "<BiTiles always />" in page and "${BI_DASHBOARD}&FULL=1" in page
    side = _read("src", "ui", "src", "components", "app-sidebar.tsx")
    assert 'href={mobile ? "#/warehouse" : BI_DASHBOARD}' in side


def test_a_meter_reading_reaches_the_dashboard_at_once():
    """Saving a meter reading rechecks the damp air from the stored forecast (Humidity.Recheck);
    the recheck rebuilds the humidity cube the dashboard's chart reads, so the reading's orange
    point is there when the dashboard opens next."""
    cls = _read("src", "cls", "Packline", "Humidity.cls")
    recheck = cls.split("ClassMethod Recheck(", 1)[1].split("\nClassMethod ", 1)[0]
    assert 'BuildCube("PacklineHumidity")' in recheck
    main = _read("src", "ui", "src", "main.tsx")
    assert '"NOBORDER", "NOMODIFY", "NOTITLE", "WORKLISTS"' in main and "history.replaceState" in main
    assert "getItem('packline.theme')" in _read("src", "cls", "Packline", "BI", "Viewer.cls")


def test_each_sco_bug_has_its_report_and_repro():
    """Each SCO bug found while building Packline has a report (ISSUE.md: product, what happens,
    expected, steps, result) and a runnable repro.sh, for the Find a Bug bonus."""
    base = os.path.join(ROOT, "bugs")
    names = sorted(os.listdir(base))
    assert names == ["custom-object-duplicate-attribute-says-exists", "kpi-task-twice-closes-issues",
                     "kpi-value-calculated-member-is-text", "percentage-kpi-rounds-up"]
    for n in names:
        issue = _read("bugs", n, "ISSUE.md")
        for part in ("**Product:**", "**What happens:**", "**Expected:**", "**Steps to reproduce**", "**Result, "):
            assert part in issue, (n, part)
        assert os.access(os.path.join(base, n, "repro.sh"), os.X_OK)

"""The README's promises hold: commands, paths and numbers it names exist and match."""
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
README = open(os.path.join(ROOT, "README.md"), encoding="utf-8").read()
# Setup options, the method and the references live in docs/DETAILS.md, linked from the README.
DETAILS = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
WALK = "## Try it: Sam's morning in 8 steps"


def _story():
    """The morning itself: the Why section up to Monday's paragraph."""
    return README.split("## Why: Sam's morning", 1)[1].split("\n## ", 1)[0].split("\n\nOn Monday 14 December", 1)[0]


def test_readme_first_screen_then_walk_then_depth():
    """A judge's first screen (published README studies, RULES-UPDATE's 5 minutes): what Packline
    does, a picture, the install commands and a quick start of 5 lines or fewer with what to
    expect; then why (Sam's morning), how it works (one picture) and the walk; the rest after the walk.
    How it works keeps its diagram (Mermaid, drawn by GitHub) and 3 to 6 lines."""
    # The Bonus Table right after the quick start: the kick-off webinar asked for it
    # "preferably at the top" (RULES-UPDATE).
    order = [README.index(h) for h in ("**TL;DR**", "docs/monday.png", "## Install", "## Quick start", "## Bonus Table",
                                       "## Why: Sam's morning", "## How it works", WALK, "## Status",
                                       "## More detail", "## Contributing")]
    assert order == sorted(order)
    quick = README.split("## Quick start", 1)[1].split("\n## ", 1)[0].strip().splitlines()
    assert len(quick) <= 5 and "packline-demo" in quick[1] and "five cards" in quick[-1]
    assert len(README[:README.index("## Quick start")].splitlines()) + len(quick) <= 50
    how = README.split("## How it works", 1)[1].split("\n## ", 1)[0]
    assert "```mermaid" in how and 3 <= len([l for l in how.splitlines() if l.startswith("- ")]) <= 6
    assert "curl -" not in README.split(WALK, 1)[0]


def test_story_is_one_morning_with_few_real_numbers():
    """The story is Sam's one morning: the hour and day the recorded install replays, three
    things from the Plan, each number the one a decision rests on and each the Plan's own.
    At most 4 numbers beside the hour and the day."""
    from packline import weather
    story = re.sub(r"\s*\n\s*", " ", _story()).strip()
    cards = {c["kind"]: c for c in _routes()["board"]["cards"]}
    assert weather.CONTEST_NOW == "2026-12-11T07:00" and story.startswith("At 7:00 on Friday 11 December, Sam opens Packline.")
    nums = re.findall(r"\d[\d,.]*", story.replace("At 7:00 on Friday 11 December", ""))
    assert len(nums) <= 4, nums
    assert f"**{cards['expiring']['figure']['value']} {cards['expiring']['figure']['label']}.**" in story
    damp = cards["damp"]
    from datetime import date
    assert date.fromisoformat(damp["startsOn"]).strftime("%A") == "Tuesday" and "Damp air from Tuesday" in story
    assert f"{damp['figure']['value']} humidity inside" in story and damp["figure"]["label"].startswith("humidity inside")
    assert f"**{cards['late']['figure']['value']} store orders are late.**" in story
    first = cards["suppliers"]["lines"][0]
    assert first["name"] == "Cocoa Ridge Chocolatiers" and "Candy Canes" in first["text"] and "overdue" in first["text"]
    assert "Sam calls Cocoa Ridge Chocolatiers, whose Candy Canes shipment is overdue." in story


def test_tldr_says_what_for_whom_and_the_command():
    tldr = README.split("**TL;DR**", 1)[1].split("\n\n", 1)[0]
    assert "Sam" in tldr and "`./setup.sh`" in tldr and len(tldr.splitlines()) <= 3


def test_tldr_first_and_short():
    assert README.splitlines()[2].startswith("**TL;DR**")
    # RULES-UPDATE line 59 (Ramon Kolb): "a good first impression in about 5 minutes": the TL;DR,
    # install and walk come first; the whole README stays under 1,700 words, written in whole
    # sentences (terse, cryptic steps are hard to follow: judges asked for the SCO terms to be
    # explained and for each task's SCO features, which take words; the model details live in
    # docs/DETAILS.md).
    assert len(README.split()) <= 1700


def test_bonus_table_has_the_required_columns():
    assert "| Bonus Title | Proof | Added |" in README


def test_named_files_exist():
    for path in re.findall(r"`((?:src|kpi|scripts|tests|mock)/[^`*\s]+)`", README):
        assert os.path.exists(os.path.join(ROOT, path)), path
    for path in ("setup.sh", "docker-compose.yml"):
        assert os.path.exists(os.path.join(ROOT, path))


def test_no_test_count_to_drift():
    """The README names no count of tests, which would drift as tests are added."""
    assert not re.search(r"\b\d+ tests\b", README)


def test_walk_says_how_to_get_its_weather_figures():
    """The walk's figures come from a plain ./setup.sh (the recorded forecast is the default),
    and it says what --live changes. The setup default is the recorded forecast too."""
    walk = README.split(WALK, 1)[1].split("\n1. ", 1)[0]
    assert "plain `./setup.sh`" in walk and "--live" in walk
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    assert "WEATHER_MODE=recorded" in setup and "--live) WEATHER_MODE=live" in setup
    # One command for the fresh install the walk needs: --reset, then setup with no option.
    assert "`./setup.sh --fresh`" in walk and '"$0" --reset' in setup and 'exec "$0"' in setup


def test_challenges_section_per_the_organisers():
    """RULES-UPDATE section 4: share the challenges and how you solved them."""
    part = README.split("## Challenges and how they were solved", 1)[1].split("\n## ", 1)[0]
    rows = [l for l in part.splitlines() if l.startswith("| ") and not l.startswith("| Challenge")]
    assert 3 <= len(rows) <= 5


def test_sensor_feed_is_documented_and_routed():
    api = open(os.path.join(ROOT, "src", "cls", "Packline", "API.cls")).read()
    assert '<Route Url="/zones/readings" Method="POST"' in api and "/packline/zones/readings" in README


def test_routes_in_readme_exist_in_the_api():
    api = open(os.path.join(ROOT, "src", "cls", "Packline", "API.cls")).read()
    for route in ("/lots/next", "/humidity/check", "/board"):
        assert f'Url="{route}"' in api


def test_setup_modes_documented():
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    for mode in ("--data-only", "--live", "--today", "--ipm", "--stop", "--start", "--reset"):
        assert mode in setup and mode in README + DETAILS


def test_clone_and_open_steps_work_as_written():
    """No placeholder in the commands a reviewer pastes, and no macOS-only `open`."""
    block = README.split("```bash", 1)[1].split("```", 1)[0]
    assert "<" not in block and not re.search(r"^\s*open ", block, re.M)
    assert re.search(r"git clone https://\S+\.git", block)
    for img in re.findall(r"!\[[^\]]*\]\(([^)]+)\)", README):
        assert os.path.exists(os.path.join(ROOT, img)), img


def test_bonus_table_points_only_at_files_that_exist():
    table = README.split("## Bonus Table", 1)[1].split("\n## ", 1)[0]
    for path in re.findall(r"`([^`]+\.(?:cls|yml|sh|py|xml|json))`", table):
        name = path if "/" in path else os.path.join("src", "cls", "Packline", path)
        assert os.path.exists(os.path.join(ROOT, name)) or os.path.exists(os.path.join(ROOT, path)), path


def test_new_date_check_names_a_real_po(dataset):
    """The README's check for a call's new date reads a PO that is in the contest data, is
    Prairie Crunch's and still open, by its full id in both the curl and the SQL (the call's
    reply gives that full id, so no prefix search is needed)."""
    import csv
    uid = re.search(r"scdata/v1/purchaseorders/([0-9a-f-]{36})", README).group(1)
    assert f"WHERE uid = '{uid}'" in README and "%STARTSWITH" not in README
    rows = [r for r in csv.DictReader(open(os.path.join(dataset, "purchaseOrders.csv"))) if r["ID"] == uid]
    assert len(rows) == 1 and rows[0]["SupplierId"] == "SUP-0005" and rows[0]["Status"] in ("Open", "PartialShip")
    # The call's reply carries the full id with the SQL and API path that read the date back.
    sco = open(os.path.join(ROOT, "src", "cls", "Packline", "SCO.cls")).read()
    assert '"sql":("SELECT uid, "_field_" FROM SC_Data."_obj_" WHERE uid = \'"_uid_"\'")' in sco


def test_sign_in_user_comes_from_packline_env():
    """The README's sign-in is the user packline.env names, which setup reads; the admin
    login is kept for SCO's admin pages only."""
    env = dict(l.split("=", 1) for l in open(os.path.join(ROOT, "packline.env")).read().splitlines()
               if l and not l.startswith("#"))
    assert env["PACKLINE_USER"] == "sam" and env["PACKLINE_PASSWORD"]
    assert f"`{env['PACKLINE_USER']}`, password `{env['PACKLINE_PASSWORD']}`" in README
    assert "packline.env" in open(os.path.join(ROOT, "setup.sh")).read()
    assert '"packline.env"' in open(os.path.join(ROOT, "src", "cls", "Packline", "Setup.cls")).read()


def test_issue_words_stay_true_after_the_reviewer_acts():
    """Step 3 quotes no count that changes as the reviewer acts (a Done, a reading): the button is
    "Show all", said without its count; the rows are the Plan's cards, and SCO's many lot issues
    (one per lot from the stock KPIs StockExpiringRate and StockPackFirst) come grouped by expiry
    week, on day one (the screen fixtures) and after the walk's few added issues."""
    import json
    issues = json.load(open(os.path.join(ROOT, "src", "ui", "ux", "fixtures", "api.json")))["routes"]["issues"]
    step = re.sub(r"\s*\n\s*", " ", README.split("\n3. ", 1)[1].split("\n4. ", 1)[0])
    assert "press **Show all** (the filter then reads All)" in step
    assert "Each row is a Plan card; SCO's lot issues are grouped by the week they expire." in step
    own = sum(1 for i in issues["issues"] if i["kind"] in ("kpi", "packFirst"))
    assert own > (issues["count"] + 10) / 2


def _routes():
    import json
    return json.load(open(os.path.join(ROOT, "src", "ui", "ux", "fixtures", "api.json"), encoding="utf-8"))["routes"]


def _card_text(c):
    """Everything a card shows: its face (number and words), headline, next step, rule,
    Details lines and the arrival-chance tables' labels."""
    face = " ".join(x for x in (c["figure"].get("qualifier"), c["figure"]["value"], c["figure"]["label"]) if x) if c.get("figure") else ""
    parts = [face, c["headline"],
             c["nextStep"], c.get("rule") or "", *c["details"]]
    parts += [t["label"] + ". " + t["basis"] for t in c.get("oddsTables") or ()]
    parts += [line["text"] for line in c.get("lines") or ()]
    return " | ".join(parts)


def _clause(text, start):
    """The text after a card mention up to the end of its sentence (". " outside quotes)."""
    inside, i = False, start
    while i < len(text):
        ch = text[i]
        if ch == '"':
            inside = not inside
        elif not inside and text.startswith(". ", i):
            return text[start:i]
        i += 1
    return text[start:]


def _card_titles():
    """The cards' titles as the Plan shows them (monday.tsx KIND labels, and "Damp air now"
    once a zone reads damp), by kind."""
    src = open(os.path.join(ROOT, "src", "ui", "src", "pages", "monday.tsx"), encoding="utf-8").read()
    kinds = dict(re.findall(r'^  (\w+): \{ icon: \w+, label: "([^"]+)"', src, re.M))
    assert 'c.kind === "damp" && c.actNow ? "Damp air now"' in src
    return {label: kind for kind, label in kinds.items()} | {"Damp air now": "damp"}


def test_every_card_reference_is_what_the_plan_shows():
    """The walk names cards by title, never by number (a number moves once a reading comes in).
    Each "**Title** card" or "the Title card" in the README is a title the Plan shows, and each
    quote in its sentence is on that card as the stack shows it (the screen fixtures, which
    test_ui keeps equal to the code): face, why line, Details; "is High" and "is a Watch" are
    its severity. A mention with nothing to check fails, so no pointer can drift."""
    cards = {c["kind"]: c for c in _routes()["board"]["cards"]}
    titles = _card_titles()
    text = re.sub(r"\s*\n\s*", " ", README)
    assert not re.search(r"\b[Cc]ards? \d", text), "cards are named by title, not number"
    bad, seen = [], 0
    for m in re.finditer(r"(?:\*\*([A-Z][\w ]+)\*\* card|the ([A-Z][\w ]+?) card)\b", text):
        title = m.group(1) or m.group(2)
        if title not in titles:
            bad.append(f'"{title}" is no card title the Plan shows')
            continue
        card, seen = cards[titles[title]], seen + 1
        clause = _clause(text, m.end())
        where, checks = f'"{m.group(0)}{clause[:50]}"', 0
        shown = _card_text(card) + " | " + (card.get("why") or "")
        for q in re.findall(r'"([^"]+)"', clause):
            checks += 1
            if q not in shown:
                bad.append(f'{where}: "{q}" is not on the {title} card')
        if re.match(r"\s*(are|is) High\b", clause):
            checks += 1
            if card["severity"] != 1:
                bad.append(f"{where}: not High")
        if re.match(r"\s*is a Watch\b", clause):
            checks += 1
            if card["severity"] != 2:
                bad.append(f"{where}: not a Watch")
        if "Done on " in text[max(0, m.start() - 14):m.start()]:
            checks += 1     # a Done button there today: no card for a later day (the damp air's)
            if card.get("startsOn"):
                bad.append(f"{where}: this card has no Done before its day")
        if not checks:
            bad.append(f"{where}: nothing to check it against (quote the card, or say its severity)")
    assert seen >= 3 and not bad, "\n".join(bad)


def test_expiry_figures_are_said_once_and_match_the_card_and_dashboard():
    """The README defines the expiry figures once, under "What the figures mean", in the words the
    mark-down card's Details use, and the dashboard step repeats the same numbers at one decimal."""
    routes = _routes()
    card = next(c for c in routes["board"]["cards"] if c["kind"] == "expiring")
    tiles = {t["name"]: t["value"] for t in routes["bi"]["tiles"]}
    words = README.split("## What the figures mean", 1)[1].split("\n## ", 1)[0]
    words = re.sub(r"\s*\n\s*(- )?", " ", words).replace("**", "")
    expired = int(routes["board"]["expiring"]["unitsExpired"])
    want = (f"expired: {expired:,} units, to pull; expire within 21 days: {tiles['UnitsLate']:,.0f} units "
            f"({tiles['PctExpiring']:.1f}% of stock), too late for stores; of those, {tiles['MarkDownWeek']:,.0f} "
            "expire within 7 days: mark them down this week")
    assert want in words
    assert card["figures"][0] == (f"Expired: {expired:,} units, to pull. Expire within 21 days: {tiles['UnitsLate']:,.0f} units "
                                  f"({tiles['PctExpiring']:.1f}% of stock), too late for stores. Of those, "
                                  f"{tiles['MarkDownWeek']:,.0f} expire within 7 days: mark them down this week.")
    assert card["headline"] == f"{tiles['MarkDownWeek']:,.0f} units to mark down this week."
    # One precision: the KPI answer's value is the share to one decimal, as the pages show it.
    k = next(k for k in routes["kpis"]["kpis"] if k["name"] == "StockExpiringRate")
    assert k["value"] == tiles["PctExpiring"] == 52.6 and k["scoValue"] == 53
    assert "53%" not in README and "Short on the shelf" in README.split(WALK, 1)[1]


def test_walk_step_1_numbers_are_the_boards(data):
    """Step 2 of the walk: the Short on the shelf row it quotes is the board's on the contest
    data, and the Cocoa Ridge chance it quotes is that arrival's, one plain line (card 3's Details,
    under More about this); its range is in the table there, not in the README."""
    from packline import board, plain
    b = board.monday_board(data, "2026-12-11")
    text = re.sub(r"\s*\n\s*", " ", README)
    r = b["week"]["short"][0]
    assert f'{r["name"].split(" (")[0]} are "{plain.num(r["gap"])} short now", with "{plain.num(r["arriving"])} on the way"' in text
    cocoa = next(a for a in r["coverPlan"]["arrivals"] if a.get("odds"))
    # One plain line for Sam; the range the chance could be in stays in the table under Details.
    assert cocoa["oddsShort"] == f'{cocoa["chance"]}% likely by Mon 14 Dec' and "could be" not in text
    assert cocoa["oddsRows"][1] == {"day": "2026-12-12", "pct": 35, "low": 15, "high": 59, "came": 2, "of": 5}
    # "What the figures mean" names the method and its held-out scores (tests/test_forecast.py).
    assert "empirical Bayes" in DETAILS and "0.264 to 0.173" in DETAILS and "0.056 unchanged" in DETAILS
    assert f'"{r["when"]}"' in text


def test_setup_turns_journalling_back_on():
    """setup.sh turns the SC database's journal off (2) before the data load and keeps the
    state it had; after the load, it gives that state back (3, journalled, by default). The
    README says so."""
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    off = re.search(r'set:db.GlobalJournalState\'=2 \^\|"SC"\|Packline\("JournalWas"\) = db.GlobalJournalState set db.GlobalJournalState = 2', setup)
    on = re.search(r'db.GlobalJournalState = \$get\(\^\|"SC"\|Packline\("JournalWas"\), 3\)', setup)
    assert off and on and off.start() < setup.index("Installing Packline") < on.start()
    assert "Setup loads the data unjournaled, then turns journalling back on" in DETAILS


def test_ports_can_be_overridden_with_todays_defaults():
    """PACKLINE_WEB_PORT and PACKLINE_SUPERSERVER_PORT move the two host ports; left unset they
    are 52773 and 1972, as before. setup.sh checks and prints the same ports."""
    compose = open(os.path.join(ROOT, "docker-compose.yml")).read()
    # Both ports are open to this computer only (the demo sign-in is public); the web port opens
    # to a network only when PACKLINE_WEB_BIND asks for it. The README says "local only".
    assert '"${PACKLINE_WEB_BIND:-127.0.0.1}:${PACKLINE_WEB_PORT:-52773}:80"' in compose
    assert '"127.0.0.1:${PACKLINE_SUPERSERVER_PORT:-1972}:1972"' in compose
    published = re.findall(r'^\s*- "([^"]+:\d+)"\s*$', compose, re.M)
    assert published and all(p.startswith(("127.0.0.1:", "${PACKLINE_WEB_BIND:-127.0.0.1}:")) for p in published), published
    assert "local only" in README and "PACKLINE_WEB_BIND=0.0.0.0" in README
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    assert "WEB_PORT=${PACKLINE_WEB_PORT:-52773}" in setup and "SS_PORT=${PACKLINE_SUPERSERVER_PORT:-1972}" in setup
    assert "BASE=http://localhost:$WEB_PORT" in setup and "PACKLINE_WEB_PORT" in README


def test_walk_step_8_figures_are_the_dashboards():
    """Step 8: the figures the reviewer checks on the IRIS BI dashboard are the ones it shows on
    the stack: the KPI tiles (Packline/Warehouse, as GET /bi and the screen fixtures give them),
    the supplier table's totals (the OTIF KPI's lines) and the damp hours per day of the spell."""
    import json
    from datetime import datetime, timedelta
    routes = json.load(open(os.path.join(ROOT, "src", "ui", "ux", "fixtures", "api.json")))["routes"]
    tiles = {t["name"]: t["value"] for t in routes["bi"]["tiles"]}
    step = README.split("\n8. ", 1)[1].split("\n## ", 1)[0].replace("\n   ", " ")
    assert f"{tiles['MarkDownWeek']:,.0f} to mark down this week" in step
    assert f"{tiles['UnitsLate']:,.0f} can't reach stores in time" in step
    assert f"{tiles['PctExpiring']:.1f}% of stock" in step and f"{tiles['LateStoreOrders']} late store orders" in step
    sup = routes["board"]["suppliers"]
    otif, due = sum(s["linesOtif"] for s in sup), sum(s["linesDue"] for s in sup)
    assert f"{otif:,} of {due:,} PO lines on time in full (Task 1's {100 * otif / due:.1f}%)" in step
    spell = routes["board"]["humidity"]["spells"][0]
    start = datetime.fromisoformat(spell["start"])
    per_day = {}
    for h in range(spell["hours"]):
        d = start + timedelta(hours=h)
        per_day[d.day] = per_day.get(d.day, 0) + 1
    assert "Damp hours: " + ", ".join(f"{n} on {d} Dec" for d, n in sorted(per_day.items())) in step
    assert "**Back to Packline**" in step


def test_settings_is_called_a_panel_as_it_opens():
    """Settings opens as a side panel (settings-sheet.tsx), and #/settings opens that panel
    over the plan (app-sidebar.tsx; ux/nav.mjs checks it in a browser): the README says
    panel, never page."""
    assert "Settings** page" not in README and "Settings page" not in README
    details = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
    assert "**Settings** panel (sidebar, or `#/settings`)" in README + details
    side = open(os.path.join(ROOT, "src", "ui", "src", "components", "app-sidebar.tsx")).read()
    assert 'pathname !== "/settings"' in side and "setSettings(true)" in side


def test_task_3_expected_result_is_what_the_check_answers():
    """Task 3's "Try it" right after setup raises nothing new: the README gives the answer's
    counts, which are check_reply's on the issues setup leaves (the screen fixtures)."""
    import json
    routes = json.load(open(os.path.join(ROOT, "src", "ui", "ux", "fixtures", "api.json")))["routes"]
    reply = routes["humidity/check"]
    row = next(l for l in README.splitlines() if l.startswith("| 3 Humidity alerts"))
    assert f'`"issuesRaised":{reply["issuesRaised"]}`' in row and f'`"dampIssuesOpen":{reply["dampIssuesOpen"]}`' in row
    assert reply["dampIssuesOpen"] == sum(1 for i in routes["issues"]["issues"] if i["kind"] == "damp" and i["status"] == "open")


ESTIMATE = "estimated from forecast at the chocolate room's 12 °C"


def test_damp_card_face_is_quoted_as_an_estimate_at_the_room_temperature():
    """The damp card's figure is a model of the forecast at the chocolate room's temperature, not
    a reading: the plan shows it as one, a Watch (one level under High), and the README quotes
    that face exactly. Its Details say in one plain line what the estimate assumes and that a
    reading replaces it, and the README says the same."""
    from packline import weather
    damp = next(c for c in _routes()["board"]["cards"] if c["kind"] == "damp")
    face = f"{damp['figure']['qualifier']} {damp['figure']['value']} {damp['figure']['label']}"
    assert face == "Worst case 94% humidity inside the 12 °C chocolate room"
    assert damp["severity"] == 2 and damp["why"] == weather.estimate_why() and damp["figure"]["qualifier"] == "Worst case"
    text = re.sub(r"\s*\n\s*", " ", README)
    assert (f'The **Damp air coming** card is marked Watch, the level below High: "{damp["figure"]["qualifier"]} '
            f'{damp["figure"]["value"]} humidity inside", then "{damp["nextStep"].split(", under")[0]}"') in text
    # The action is the one that moves the number (weather.warm_step), said in the README too.
    assert damp["nextStep"] == "Warm the chocolate room to 18 °C: worst case 64%, under the damp line."
    details = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
    assert "at 18 °C the same air is 64%" in details and "warmed to 18 °C" in _story()
    # Where the estimate first appears (Sam's morning) it says what it assumes; "What the figures
    # mean" says a reading replaces it and that alone it is a Watch.
    assert "worst case 94% humidity inside** (an estimate: no dehumidifier, outdoor air coming in)" in _story()
    assert "A damp reading (65% or more) replaces the estimate. The estimate alone raises only a Watch." in text


def test_no_statistics_words_before_the_method_section():
    """A reviewer reads the README's first parts without knowing the code: the statistics
    words, and "set point", wait for the method section ("How the numbers are worked out")."""
    head = README.lower()
    assert "## How the numbers are worked out" in DETAILS
    for word in ("brier", "beta-binomial", "empirical bayes", "set point", "magnus"):
        assert word not in head, word


def test_install_states_the_measured_disk_figures():
    """The disk line gives setup's peak and the installed size, measured on a fresh clone, and
    setup checks the free space first with the same peak (NEED_MB, with a margin)."""
    install = README.split("## Install", 1)[1].split("\n## ", 1)[0]
    m = re.search(r"peaks at (\d+) MB.*?(\d+) MB stays installed", re.sub(r"\s*\n\s*", " ", install))
    assert m, "the disk line names the measured peak and installed size"
    peak, installed = int(m.group(1)), int(m.group(2))
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    need = int(re.search(r"NEED_MB=(\d+)", setup).group(1))
    assert installed < peak < need <= peak + 150


def test_live_forecast_is_a_setting_and_the_flag_only_for_reviewers():
    """Sam switches the forecast in Settings; the setup flag appears only in the reviewer
    steps and the setup notes, never in the story or "What data is real". With no damp spell the Plan says so (weather.no_damp_note)."""
    head = README.split(WALK, 1)[0]
    details = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
    real = README.split("## Status", 1)[1].split("\n## ", 1)[0] + details.split("## Weather", 1)[1].split("\n## ", 1)[0]
    assert "--live" not in head and "--live" not in real
    assert "Settings" in real and "No damp air forecast for the next 7 days" in real
    sheet = open(os.path.join(ROOT, "src", "ui", "src", "components", "settings-sheet.tsx")).read()
    assert "Live (updated every hour)" in sheet and "Recorded 10 Dec forecast (for the demo)" in sheet


def test_screen_tests_are_optional():
    tests = README.split("## Tests", 1)[1].split("\n## ", 1)[0]
    assert "Optional" in tests and "Playwright" in tests and "no Docker" in tests


def test_community_idea_says_how_it_helps_sam():
    """RULES-UPDATE section 2: link the idea and show how it helps Sam. The README says the
    status as read on the live page, with the day, and the two plain states Sam reads on the
    Weather page, which are errstats.weather_check's own first words; step 7's "your meter
    reading" is the words the Weather page puts beside a typed-in reading."""
    from packline import errstats, zones
    part = re.sub(r"\s*\n\s*", " ", README.split("## Own dataset and Community Idea", 1)[1].split("\n## ", 1)[0])
    assert "https://ideas.intersystems.com/ideas/DPI-I-772" in part
    assert 'Status: "Community Opportunity" (live page, read 15 Dec 2026)' in part
    assert "**For IT**" in part
    details = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
    assert 'Weather says "Working" when the damp-air warning is current, or "Not working" when it rests on an older forecast' in details
    assert "**Check the forecast now**" in details
    fail = {"component": errstats.WEATHER_SERVICE, "type": "error", "text": "x", "time": "2026-12-10 11:00:00"}
    assert errstats.weather_check([], None)["text"].startswith("Working:")
    assert errstats.weather_check([fail], None)["text"].startswith("Not working:")
    assert f'marks it "{zones.SOURCE_WORDS["meter"]}"' in re.sub(r"\s*\n\s*", " ", README)


def test_readme_says_why_the_forecast_is_the_contest_week():
    """The recorded forecast's hours are moved onto the contest week because the contest data
    ends Fri 11 Dec, and Live uses today's forecast: said in the README, not only in the mock."""
    details = open(os.path.join(ROOT, "docs", "DETAILS.md"), encoding="utf-8").read()
    real = re.sub(r"\s*\n\s*", " ", details.split("## Weather", 1)[1].split("\n## ", 1)[0])
    assert "the contest data ends Fri 11 Dec" in real and "issued 10 Dec for the warehouse" in real
    assert "moved onto the contest week" in real and "uses today's forecast" in real


def test_journal_files_go_only_when_iris_no_longer_needs_them():
    """After an unclean stop IRIS replays its journal back to the oldest file it still needs
    (%SYS.Journal.File RequiredForRecovery). Deleting files by name (PurgeOne, which checks
    nothing) left it without one and in single-user mode, so setup only asks IRIS to purge
    (PurgeAll keeps what recovery and rollback need), and scripts/test-restart.sh kills the
    container and checks a logged call is still there after ./setup.sh --start (FULL=1)."""
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    cls = open(os.path.join(ROOT, "src", "cls", "Packline", "Setup.cls")).read()
    assert "PurgeOne" not in setup.replace("(PurgeOne", "") and "PurgeOne(" not in cls
    assert "%SYS.Journal.File).PurgeAll()" in setup and "%SYS.Journal.File).PurgeAll()" in cls
    restart = open(os.path.join(ROOT, "scripts", "test-restart.sh")).read()
    assert "docker kill -s KILL" in restart and "./setup.sh --start" in restart
    assert "./scripts/test-restart.sh" in open(os.path.join(ROOT, "scripts", "test-all.sh")).read()
    assert os.access(os.path.join(ROOT, "scripts", "test-restart.sh"), os.X_OK)


def test_start_says_what_to_do_when_iris_cannot_recover():
    """When IRIS cannot finish its recovery it stops in single-user mode and the container
    exits; --start then says so in plain words, stops the containers and names the fix."""
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    start = setup.split('if [ "$MODE" = "--start" ]', 1)[1].split("\nfi\n", 1)[0]
    assert 'grep -q "single user mode"' in start and "docker compose --profile offline stop" in start
    assert "could not finish its recovery after an unclean stop" in start
    assert "./setup.sh --reset, then ./setup.sh" in start and "start || start_failed" in start


def test_one_browser_holds_one_web_connection():
    """Packline's page and the IRIS BI dashboard share one session cookie path, so a signed-in
    browser holds 1 of Community Edition's 8 web connections (measured: 2 before)."""
    cls = open(os.path.join(ROOT, "src", "cls", "Packline", "Setup.cls")).read()
    assert 'Parameter COOKIEPATH = "/";' in cls and cls.count('props("CookiePath") = ..#COOKIEPATH') == 2


def test_iris_tests_never_wait_for_web_connections():
    """test-iris.sh runs every IRIS terminal session as an emergency one (iris session -B), which
    takes none of Community Edition's 8 connections: it never waits for signed-in browsers, and
    the README has no sign-out step. At the limit the checks that need one more connection skip
    (with $$$AssertSkipped, and only when all 8 are in use); the run says how many."""
    runner = open(os.path.join(ROOT, "scripts", "test-iris.sh")).read()
    assert "iris session IRIS -U" not in runner and runner.count("iris session IRIS -B -U") >= 3
    assert "waited" not in runner and "sleep" not in runner
    assert "Skipped $skipped check(s)" in runner and "Live data untouched" in runner
    tests = README.split("## Tests", 1)[1].split("\n## ", 1)[0]
    assert "sign out" not in tests.lower() and "16 minutes" not in tests and "`iris session -B`" in tests
    iris = os.path.join(ROOT, "tests", "iris", "Packline", "Test")
    skips = sum(open(os.path.join(iris, f)).read().count("$$$AssertSkipped(") for f in os.listdir(iris))
    assert skips == 3 and "AllConnectionsInUse()" in open(os.path.join(iris, "Case.cls")).read()


def test_web_sessions_let_go_of_community_editions_connections():
    """SCO Community Edition allows 8 connections, and each signed-in browser holds one until
    its session ends: a reviewer's headless runs once used them all, and a setup rerun then
    waited 5 minutes and stopped with "namespace SC did not appear". Packline's two web
    applications end a session 3 minutes after its last request; an open page (or its
    dashboard) keeps it with a request a minute; setup says plainly when the limit is the cause."""
    cls = open(os.path.join(ROOT, "src", "cls", "Packline", "Setup.cls")).read()
    assert "Parameter SESSIONTIMEOUT = 180;" in cls and cls.count('props("Timeout") = ..#SESSIONTIMEOUT') == 2
    api = open(os.path.join(ROOT, "src", "ui", "src", "lib", "api.ts")).read()
    assert 'fetch("me", { credentials: "same-origin" })' in api and "60_000" in api
    assert "'/packline/me'" in open(os.path.join(ROOT, "src", "cls", "Packline", "BI", "Viewer.cls")).read()
    setup = open(os.path.join(ROOT, "setup.sh")).read()
    assert '*"LICENSE LIMIT"*' in setup and "SCO Community Edition's 8 connections are all in use" in setup


def test_data_integration_is_said_plainly_and_shown_by_the_script():
    """Say in a line what SCO's Data Integration does in Packline. The two
    pipelines run in SCO's own production, beside SCO's Bulk Upload, and are the parts SCO's
    Data Integration deploys; the forecast's HTTP fetch is the one step its sources lack.
    scripts/sco-data-integration.sh shows each claim on the running stack."""
    how = README.split("## How it works", 1)[1].split("\n## ", 1)[0]
    line = next(l for l in how.splitlines() if l.startswith("- **Data in:**"))
    for w in ("**Weather**", "**Readings**", "SCO's production", "Bulk Upload", "business service", "DTL", "BPL"):
        assert w in line, w
    assert "hand-built" not in README.lower() and "not in the image" not in README
    script = open(os.path.join(ROOT, "scripts", "sco-data-integration.sh")).read()
    assert '"Bulk Upload"' in script and "PRODUCTION " in script and '"Packline.Integration."' in script
    for part in ("Message", "BS", "DTL", "BP", "BO"):
        assert os.path.isdir(os.path.join(ROOT, "src", "di", "Packline", "Integration", part)), part


def test_the_monday_paragraph_quotes_the_monday_preview(data):
    """The README's Monday paragraph quotes See Mon 14 Dec's plan, from the same code."""
    from packline import board
    b = board.monday_board(data, "2026-12-14")
    cards = {c["kind"]: c for c in b["cards"]}
    assert cards["late"]["figure"]["value"] == "127" and cards["expiring"]["figure"]["value"] == "27,618"
    assert cards["pull"]["figure"]["value"] == "13,483" and cards["suppliers"]["figure"]["value"] == "5"
    assert "Prairie Crunch Snacks first" in cards["suppliers"]["headline"]
    assert ("- 127 late store orders;\n- 27,618 units to mark down that week;\n- 13,483 expired units to pull;\n"
            "- five suppliers to call, Prairie Crunch Snacks first.") in README

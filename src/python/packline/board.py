"""Sam's Monday board: the numbers behind the three problems, and the plan's cards.

The parts live in their own modules (common, suppliers, orders, stock, issues); this one
puts them together (monday_board) and writes the plan's lines and cards. Every function takes plain lists of dicts keyed by SC_Data column names, so the
same code runs on the remapped CSV files (tests, `python3 -m packline`) and on
rows read from SC_Data inside IRIS (Packline.Board, Embedded Python).
"""
from datetime import timedelta

from . import cover, lots, markdown, packweek, plain, scorecard, stock
from .dates import to_date
from .weather import no_damp_note, warm_step
# The board's parts, by topic. Everything they define is still reachable as board.<name>.
from .common import (DAMP_MORE, DAMP_STEP, DEHUMIDIFIER_NOTE, DEHUMIDIFIER_STEP, ESTIMATED, NEXT_STEP, WORST_CASE, kpi_level, OPEN_SALES_STATUSES, OWNER, SHIP_WINDOW_DAYS, SNAPSHOT,  # noqa: F401
                     _g, po_name, po_names, ship_ref, split_first)
from .issues import (LABEL, SCO_DESCRIPTION, SCO_ISSUE_DATA, SEVERITY, action_issue, action_uid,  # noqa: F401
                     damp_severity, damp_uid, fit, line_issues, sco_description)
from .orders import (apply_revenue, hold_ups, late_sales_orders, late_step, revenue_by_product,  # noqa: F401
                     unshipped_value)
from .stock import (arrivals_for, basket_step, expiring_inventory, expiring_next_step,  # noqa: F401
                    expiring_text, markdown_details, markdown_face, markdown_face_step, markdown_first_step, markdown_headline,
                    markdown_context, markdown_options, markdown_options_line, markdown_rule, markdown_summary, markdown_value_line,
                    markdown_reach, markdown_why, next_lot, this_week)
from .suppliers import (CALL_GROUPS, CALL_ORDER, CALL_RULE, CALL_STANDINGS, apply_otif, call_group, call_step, call_text, call_why,  # noqa: F401
                        chase_advice, chase_by_supplier, chase_line, chase_overdue, overdue_shipments,
                        owed_pos, owed_text, supplier_detail, supplier_scorecard)


def short_text(r, days, by):
    """The card 1 sentence: how many are short on the shelf for the orders due by `by` (the
    end of the week), whether what is due by then covers it (the shortfall maths:
    r["shortfall"]), and the one overdue arrival to chase, by its PO with the carrier and
    shipment id (ship_ref), or its supplier and PO. It fits SCO's 128-character description. Due and overdue as packweek.days_overdue counts them; the due
    date, need, stock and what arrives are in the "Short on the shelf" table."""
    head = f"{plain.num(r['gap'])} {r['name']} short now"
    if r["shortfall"]:
        out = f"{head}; {plain.num(r['shortfall'])} not covered by what is due by {plain.day(by)}: order now."
    elif cover.when(r.get("coverPlan") or {}):
        out = f"{head}; {cover.when(r['coverPlan'])}."
    else:
        out = f"{head}, covered by {plain.day(by)}."
    late = [c for c in r["cover"] if c["overdue"]]
    if late:
        c = late[0]
        ago = plain.count(c["daysOverdue"], "day")
        # The supplier is named in the next step (short_next_step), the date in the table.
        if c["kind"] == "shipment":
            out += f" Chase {ship_ref(c)}, {ago} late."
        else:
            out += f" Chase {c['supplier']} on {ship_ref(c)}, {ago} late."
    return out


def _arrivals(rows):
    """'160 from Cocoa Ridge due Sat 12 Dec and 151 from Cocoa Ridge due Sun 13 Dec'."""
    parts = [f"{plain.num(c['quantity'])} from {c['supplier']} due {plain.day(c['date'])}" for c in rows]
    return ", ".join(parts[:-1]) + (" and " if len(parts) > 1 else "") + parts[-1]


def short_next_step(r):
    """The "Short this week" line's next step, with the fallback worked out from the data
    (packweek.reorder): chase what is overdue; if that fails, the on-time arrivals from
    suppliers that are not Poor or Very poor that cover the gap, and a backup order for
    what they leave short (the same number as reorder.quantity); the other overdue
    arrivals of the part to chase as well; and the best source for more."""
    ro = r.get("reorder")
    if not ro:
        return NEXT_STEP["short"]
    chase = any(c["overdue"] for c in r["cover"])
    src = (f"{ro['supplier']} ({plain.pct(ro['onTimePct'])} on time "
           f"{'for this part' if ro.get('onTimeFor') == 'part' else 'overall'}, about "
           f"{plain.count(ro['leadDays'], 'day')})") if ro.get("supplierId") else None
    late = next((c for c in r["cover"] if c["overdue"]), None)
    out = ""
    who = (late or {}).get("supplier") or "the supplier"
    if late and late["kind"] == "shipment":
        # FedEx or the supplier knows it by the PO and the tracking number, not SCO's id.
        carrier = late.get("carrier") or "carrier"
        out = (f"Ask {who} for a firm date and track it with {carrier} ({late['tracking']}). "
               if late.get("tracking") else
               f"Ask {who} for a firm date and the {carrier} tracking number (SCO has none). ")
    elif late:
        out = f"Chase {who} for a firm date. "
    covers = ro.get("covers") or []
    if ro["quantity"] > 0:
        if chase and covers:
            out += f"If it fails, {_arrivals(covers)} cover {plain.num(r['gap'] - ro['quantity'])}: "
        elif chase:
            sk = ro.get("skipped")
            why = (f" ({plain.num(sk['quantity'])} from {sk['supplier']}, a {sk['standing']} supplier, "
                   f"is not counted on)") if sk and sk.get("standing") else ""
            out += f"If it fails, nothing you can count on arrives by {plain.day(ro['by'])}{why}: "
        out += f"{'order a backup of' if chase else 'Order'} {plain.num(ro['quantity'])}"
        out += f" now from {src}." if src else " now."
    elif covers:
        out += f"If it fails, {_arrivals(covers)} cover it: no extra order needed."
    more = ro.get("chase") or []
    if more:
        late = ", ".join(f"{plain.num(c['quantity'])} from {c['supplier']} on {ship_ref(c)} "
                         f"(due {plain.day(c['date'])})"
                         for c in more[:3])
        out += f" Also chase {late}" + (f" and {len(more) - 3} more." if len(more) > 3 else ".")
    return out.strip()


# The plan's order (plan_order): high severity first, by the same rule as each line's SCO
# issue (1 high, 2 normal); within a severity, today's jobs in this order, then the damp air
# still to come.
PRIORITY = {"short": 0, "late": 1, "pull": 2, "call": 3, "chase": 4, "expiring": 5, "damp": 6}


def plan_order(item):
    """Sort key of a "Do first" line: its SCO severity, then PRIORITY (a stable sort keeps the
    calls in call order)."""
    return (item["severity"], PRIORITY[item["kind"]])


def covered_text(r, by, called=(), waiting=0):
    """The plan's info line for a part short on the shelf that this week's arrivals cover:
    not a card, since nothing needs ordering. It tells the same story as the late-orders card
    (the orders that wait on the part) and the call card (its one late delivery, chased on
    that call): short now, on the way, so no extra order."""
    held = f" and {plain.count(waiting, 'late store order')} wait on them" if waiting else ""
    out = f"{plain.num(r['gap'])} {r['name']} short now{held}; covered by deliveries due by {plain.day(by)}, so no extra order."
    if r.get("coverPlan"):
        out = f"{plain.num(r['gap'])} {r['name']} short now{held}; {cover.text(r['coverPlan'])}."
    late = next((c for c in r["cover"] if c["overdue"]), None)
    if late:
        # The PO and tracking numbers are in the table and on the supplier sheet, not here.
        where = "ask for a firm date on that call" if late.get("supplierId") in called else "chase it"
        out += (f" One delivery on the way, from {late['supplier']}, is "
                f"{plain.count(late['daysOverdue'], 'day')} late: {where}.")
    return out


def plan_cards(items, ctx):
    """The plan page's cards, from the "Do first" lines (each line stays one SCO issue): a short
    headline, who acts, one next step, and the rest behind a click (details, lines). The calls
    and the overdue shipments are one card: one round of phone calls. members: the indexes of
    the lines a card stands for; it is done when all of them are."""
    cards, sup = [], None
    for i, a in enumerate(items):
        k = a["kind"]
        first, rest = split_first(a["nextStep"])
        card = {"kind": k, "ref": a["ref"], "owner": a["owner"], "members": [i], "severity": a["severity"],
                "headline": a["text"], "nextStep": first, "details": [rest] if rest else [], "lines": []}
        if k in ("call", "chase"):
            if sup is None:
                sup = dict(card, kind="suppliers", ref=None, owner="Sam", members=[], details=[], calls=[], rule=CALL_RULE,
                           groups=CALL_GROUPS)
                cards.append(sup)
            sup["members"].append(i)
            sup["severity"] = min(sup["severity"], a["severity"])
            if k == "call":
                s = ctx["suppliers"][a["ref"]]
                sup["calls"].append(dict(s, member=i))
                # One short line per supplier; the full reasons are on its call sheet.
                # Each under the reason it is called for (call_group), chase today first.
                sup["lines"].append({"supplierId": s["supplierId"], "name": s["name"], "group": s.get("callGroup"),
                                     "text": f"{s['name']}: {s['callWhy']}"})
            else:
                sup["details"].append(split_first(a["text"])[0])
                sup["chaseLines"] = a.get("lines") or []
            continue
        if k == "short":
            card["headline"] = split_first(a["text"])[0]
            card["details"] = [split_first(a["text"])[1]] + card["details"]
        elif k == "late":
            late = ctx["late"]
            verb = "is" if late["count"] == 1 else "are"
            # One number on the face; the money is under Details.
            card["headline"] = f"{plain.count(late['count'], 'store order')} {verb} late."
            # The face is one short step; the orders that wait (and on what) come first under
            # Details, then what to tell their stores.
            wait = []
            if card["details"] and card["details"][0].startswith("The other "):
                w, t = split_first(card["details"][0])
                wait, card["details"] = [w], ([t] if t else []) + card["details"][1:]
            # What the "likely in" chance counts, overdue arrivals with their own odds (cover.basis).
            told = card["details"][:1]
            basis = [x for x in ctx.get("coverBasis", ()) if x and told and x["name"] in told[0]]
            # The overdue arrivals' chances by day: a small table under Details, not a list of %s.
            card["oddsTables"] = [t for x in basis for t in x.get("tables") or ()]
            card["details"] = wait + told + [t for x in basis for t in (x["text"] or [])] + card["details"][1:] + [f"{plain.money(late['unshipped'])} still to ship; the list is on Orders."]
        elif k == "pull":
            e = ctx["expiring"]
            n = len(ctx["writeOff"])
            card["headline"] = f"Pull {plain.count(e['unitsExpired'], 'expired unit')} off the shelf."
            card["details"] = [f"{plain.count(n, 'lot')}, {plain.pct(e['pctExpired'])} of stock on hand."]
        elif k == "expiring":
            e = ctx["expiring"]
            m = e.get("summary") or {}
            # The headline says what the face says (one source for GET /board and the
            # screen); the larger figure and why it is so large are the rule under Details.
            card["headline"] = markdown_face(e)
            why = markdown_why(e, ctx.get("asof"))
            reach = markdown_headline(e)
            rule = " ".join(x for x in (reach if reach != card["headline"] else None, why) if x)
            if rule:
                card["rule"] = rule
            first = basket_step(e)
            # The face names the first job; its counts are the first lines under Details.
            card["nextStep"] = markdown_face_step(e) or expiring_next_step(e["markdown"])
            # The face is the headline and one step (two lines on a phone). Why the share is so
            # large, the rule it counts by and the size under the other setting are the first
            # lines under Details.
            # Details: only what Sam needs to act this morning (board.card_face, three lines).
            card["details"] = [d for d in (markdown_first_step(m), first,
                                           next(iter(x for x in markdown_details(m) if x.startswith("Over the ")), None),
                                           "Each lot is an SCO issue, on Issues.") if d]
            # The full count in one line (the README defines the same figures): expired, too late for
            # stores, this week's mark-down. The rule under the other basket setting, the value,
            # the options and the later weeks are in stock.py for the pages, not on the card
            # (about 10 lines of figures were more than Sam acts on).
            card["figures"] = [d for d in (markdown_context(e),) if d]
        elif k == "damp":
            sp = ctx["humidity"]["spells"][0]
            # Short (screen check S6: 10 words); the span to the hour is on the face and under Details.
            card["headline"] = f"Damp air from {plain.day(sp['start'])} {sp['start'][11:16]} for {plain.count(sp['hours'], 'hour')}."
            card["startsOn"] = sp["start"][:10]     # not Done before its day (the page)
            card["startsAt"], card["endsAt"] = sp["start"], plain.hour_after(sp["end"])
            # Details: only the few lines Sam needs. What the estimate assumes and that a reading
            # replaces it (one line), where the damp air reaches, the rule, the temperature
            # setting and where the forecast comes from; the outdoor counts are on Weather.
            from .weather import estimate_line, rule_line, setting_line, warm_step
            inside = ((ctx["humidity"].get("rule") or {}).get("insideC"))
            # The action that moves the number: the room warmed to the top of its range, when
            # that brings the worst case under the damp line (weather.warm_step); else DAMP_STEP.
            card["nextStep"] = warm_step(sp, damp_threshold(ctx["humidity"]), inside if inside is not None else 12) or DAMP_STEP
            # The chocolate room set point (a setting), or each zone's temperature calibrated
            # on real readings (fit.py) where those have arrived.
            fit = ctx["humidity"].get("fit") or {}
            setting = fit.get("settingC", inside)
            rule = (rule_line(ctx["humidity"]) or "").split(". ")[0].rstrip(".")
            card["details"] = [d for d in (estimate_line(), ctx["humidity"].get("exposureText"),
                                           rule + "." if rule else None,
                                           setting_line(setting, fit.get("fitted")) if setting is not None else None,
                                           f"Forecast: {forecast_words(ctx['humidity'])}.") if d]
            card["details"] += measured_lines(ctx["humidity"])
            # The room has a dehumidifier or air conditioning (Sam's setting): the estimate is
            # likely too damp, so the first step is a meter reading, and Details says why.
            fr = ctx["humidity"].get("fromReadings")
            if ctx["humidity"].get("dehumidifier") and not fr:
                card["nextStep"] = DEHUMIDIFIER_STEP
                card["details"] = list(DEHUMIDIFIER_NOTE) + card["details"]
            # Real readings come first: what was measured, then how far off the estimate runs.
            if fr:
                card["details"] = readings_lines(ctx["humidity"]) + card["details"]
            # When to act, said once for the page (the line under Precautions taken): before the
            # spell starts, or now when a zone already reads damp (zones.act_now, as the SCO
            # issue and the Weather page say it).
            # In a preview of a later day, a reading from days before is not "now".
            at = f"{ctx['asof']}T07:00" if ctx.get("asof") and str(ctx["asof"])[:10] > str(ctx["humidity"].get("now") or "")[:10] else None
            now = act_now(fr, damp_threshold(ctx["humidity"]), at)
            ends = f" Clears by itself after {plain.at(card['endsAt'])}."
            card["when"] = (now["when"] if now else f"Do it before {plain.at(sp['start'])}.") + ends
            # The spell ahead's own step, kept for the card's why line when a reading takes the
            # face (card_face): the advance warning stays on the Plan.
            card["aheadStep"], card["aheadAt"], card["aheadPeak"] = card["nextStep"], sp["start"], sp["peak"]
            if now:
                card["nextStep"] = now["step"]
                card["actNow"] = True
            # A damp spell real readings measured, still open in SCO (a High issue), leads the
            # card even when a later reading is under the line: the Plan and SCO agree.
            m = open_measured(ctx["humidity"])
            if m and not now:
                card["nextStep"] = f"Now: check the {m['stored']} cases in the {m['zoneName'].lower()}."
                card["when"] = f"Do it now: the {m['zoneName'].lower()} read up to {m['peak']}%."
                card["actNow"] = True
        cards.append(card)
    if sup is not None:
        calls = sup.pop("calls")
        if calls:
            # One entry per call, in call order. Once SCO's statuses are read (calls_logged, in
            # IRIS) the face counts only the calls still open, so GET /board itself moves on.
            sup["calls"] = [{k: v for k, v in call_face([c], ctx["by"]).items() if k != "headline"}
                            | {"supplierId": c["supplierId"], "name": c["name"], "member": c["member"]} for c in calls]
            face = call_face(calls, ctx["by"])
            sup.update(headline=face["headline"], nextStep=face["nextStep"], callsLeft=len(calls))
            if face.get("shipment"):
                sup["details"].insert(0, face["shipment"])
                sup["owed"] = face["owed"]
            sup["details"].append("Log each call with Call: a new date or on time per order. Its SCO issue closes when all have one.")
        else:       # no call due: the card is the overdue shipments alone, Purchasing's
            ch = ctx["chase"]
            sup.update(kind="chase", owner="Purchasing", headline=split_first(ch[0])[0],
                       nextStep=split_first(ch[2])[0], details=[], lines=sup.pop("chaseLines", []))
        sup["details"] = [d for d in sup["details"] if d]
    for c in cards:
        c["figure"] = card_figure(c, ctx)
        card_face(c, ctx)
        card_badge(c, ctx)
    return cards


# The SCO KPI behind a card, and its value on the board's data (common.KPI_THRESHOLDS).
CARD_KPI = {"late": ("LateStoreOrders", lambda ctx: ctx["late"]["count"]),
            "expiring": ("StockExpiringRate", lambda ctx: ctx["expiring"].get("pctExpiring")),
            "suppliers": ("SupplierOTIF", lambda ctx: _otif(ctx.get("suppliers") or {}))}


def _otif(by_supplier):
    due = sum(s.get("linesDue") or 0 for s in by_supplier.values())
    return round(100.0 * sum(s.get("linesOtif") or 0 for s in by_supplier.values()) / due, 1) if due else None


def card_badge(card, ctx):
    """A card's severity from its SCO KPI's level where it has one (High at the warning level,
    Watch at the watching level), and the badge the Plan shows: "High" for severity 1, "Watch"
    for 2 on a card with a KPI, the damp air (its own rule: only a reading makes it High) or the
    pull of expired stock (stock already lost: a Watch, so every card says how urgent it is)."""
    kpi = CARD_KPI.get(card["kind"])
    level = kpi_level(kpi[0], kpi[1](ctx)) if kpi else None
    if level is not None:
        card["severity"], card["kpi"] = level, kpi[0]
    s = card["severity"]
    card["badge"] = "High" if s <= 1 else "Watch" if s == 2 and (level is not None or card["kind"] in ("damp", "pull")) else None


# A plan card shows only what Sam needs at a glance (coordinator's rule, 17 Dec 2026): the
# headline (its one number and the action, `figure` and `nextStep`), who does it and by when
# (`owner`, `by`) and one line of why (`why`). Details holds DETAIL_LINES lines at most; the
# rest is on the page the card's button opens (Issues, Orders, Suppliers, Weather).
DETAIL_LINES = 3


def card_face(card, ctx=None):
    """Sets the card's `by` (when it must be done, said after who does it), `why` (one line)
    and `details` (three lines at most). The fuller texts stay in the API (`rule`, `figures`,
    `oddsTables`, `lines`) for the pages that show them."""
    k, d = card["kind"], [x for x in card["details"] if x]
    by, why, rest = "today", None, d
    if k == "expiring":
        win = ((ctx or {}).get("expiring") or {}).get("windowDays", SHIP_WINDOW_DAYS)
        week = next((x for x in d if x.startswith("This week: ")), None)
        why = f"Stores take only lots with more than {win} days left."
        # The week's mark-down by item type, else the units that can't reach stores.
        kind = ((ctx or {}).get("expiring") or {}).get("byType")
        reach = kind or split_first(card.get("rule") or "")[0] or None
        rest = [week, reach, next((x for x in d if x.startswith("Over the ")), None)]
    elif k == "late":
        why, rest = (d[0], d[1:2]) if d and d[0].startswith("The other ") else (None, d[:1])
        rest = rest + [x for x in d if x.endswith("the list is on Orders.")]
    elif k == "pull":
        why, rest = (f"{split_first(d[0])[0].split(',')[0]}, past their expiry date." if d else None), []
    elif k in ("suppliers", "chase"):
        # The call list itself is the Details (lines, three at most on the card).
        # Why this call comes first: the overdue shipment it chases, as Sam names it on the phone.
        sh = next((x for x in d if x.startswith("The shipment: ")), None)
        why = (card.get("owed") if sh and card.get("owed") else
               "First a supplier late with an item we are short of, then the worst on time." if k == "suppliers" else None)
        rest = [] if card.get("lines") else d
    elif k == "damp":
        from .weather import estimate_line, estimate_why
        spell = [x for x in d if x.startswith("Measured: ") and x.endswith("(its own SCO issue).")]
        # The spell's line leads when the face is the spell (a later reading under the line).
        hum = (ctx or {}).get("humidity") or {}
        from .zones import top_zone
        z = top_zone(hum.get("fromReadings"))
        damp_now = bool(z) and z["last"]["rh"] >= damp_threshold(hum)
        m = open_measured(hum) if not damp_now else None
        # The step already says what to check: the why line is what was measured, and when.
        spell = [f"Measured: {m['zoneName'].lower()} up to {m['peak']}%, {plain.span(m['start'], plain.hour_after(m['end']))} (its own SCO issue)."] if m else spell
        reading = (spell if m else [x for x in d if is_reading_line(x)])[:1]
        dehum = [x for x in d if x == DEHUMIDIFIER_NOTE[0]][:1]
        # The face already says "Worst case" in large type: the why line says what that assumes.
        why = (reading or dehum or [estimate_why()])[0]
        said = why == estimate_why()
        # A reading leads the face (damp now, or a measured spell still open) while a forecast
        # spell is still ahead: the why line keeps the advance warning, its worst case and its
        # step; the reading's own line goes to Details.
        if reading and card.get("actNow") and card.get("aheadStep"):
            step = card["aheadStep"].split(":")[0].rstrip(".")
            d = reading + d
            why = f"Ahead {plain.at(card['aheadAt'])}: worst case {card['aheadPeak']}%; {step[:1].lower() + step[1:]}."
            reading = []
        by = "now" if card.get("actNow") else f"before {plain.at(card['startsAt'])}" if card.get("startsAt") else "today"
        clears = f"Clears by itself after {plain.at(card['endsAt'])}." if card.get("endsAt") and not card.get("actNow") else None
        risk = next((x for x in d if x.startswith("At risk: ")), None) if not reading else None
        led = [d[0]] if why.startswith("Ahead ") else []
        rest = led + [estimate_line() if not said else None, risk if said else None,
                      clears, next((x for x in d if x.startswith("Forecast: ")), None)]
    else:
        why = split_first(d[0])[0] if d else None
        rest = d[1:]
    card["by"], card["why"] = by, why
    card["details"] = [x for x in rest if x and x != why][:DETAIL_LINES]


def card_figure(card, ctx):
    """The card's face: one number and a few words ({"value", "label"}). The full sentence
    (headline), its cause and the counts behind it are under Details."""
    k = card["kind"]
    if k == "late":
        n = ctx["late"]["count"]
        return {"value": plain.num(n), "label": "store order late" if n == 1 else "store orders late"}
    if k == "pull":
        return {"value": plain.num(ctx["expiring"]["unitsExpired"]), "label": "expired units to pull"}
    if k == "expiring":
        w = this_week(ctx["expiring"].get("summary") or {})
        if w:
            return {"value": plain.num(w["units"]), "label": "units to mark down this week"}
        units, words = markdown_reach(ctx["expiring"])
        return {"value": plain.num(units), "label": f"units {words}"}
    if k == "damp":
        # A real reading leads: the measured figure, never mixed with the estimate.
        from .zones import top_zone
        z = top_zone(ctx["humidity"].get("fromReadings"))
        # A damp reading (at the line or over) leads; a reading under the line does not hide a
        # damp spell still ahead: the face stays the spell's worst case, and the
        # reading is the card's supporting line (card_face).
        spells = ctx["humidity"].get("spells") or []
        if z and (z["last"]["rh"] >= damp_threshold(ctx["humidity"]) or not spells):
            return {"qualifier": "Measured", "value": f"{z['last']['rh']}%", "label": f"in the {z['name'].lower()}"}
        # A measured damp spell still open in SCO: its peak, even when a later reading is lower.
        m = open_measured(ctx["humidity"])
        if m:
            return {"qualifier": "Measured", "value": f"{m['peak']}%", "label": f"in the {m['zoneName'].lower()}"}
        # A modelled figure (forecast air brought indoors), never shown as a measurement.
        sp, fit = ctx["humidity"]["spells"][0], ctx["humidity"].get("fit") or {}
        at = sp.get("inC", fit.get("settingC", (ctx["humidity"].get("rule") or {}).get("insideC", 12)))
        # Ten words at most on a face (screen check S6): the day is on the Done button and in
        # the headline; "from forecast" in the Details line (estimate_words).
        # "Worst case" is part of the big figure, as prominent as the number (qualifier): the
        # estimate assumes no dehumidifier and outdoor air coming in (weather.estimate_line).
        label = (f"humidity inside at about {plain.num(at, 1)} °C" if fit.get("fitted")
                 else f"humidity inside the {plain.num(at, 1)} °C chocolate room")
        return {"qualifier": WORST_CASE, "value": f"{sp['peak']}%", "label": label}
    if k == "short":
        r = next((x for x in ctx.get("short", ()) if x["productId"] == card["ref"]), None)
        if r:
            return {"value": plain.num(r["shortfall"] or r["gap"]), "label": f"{r['name']} short"}
    if k == "suppliers":
        return supplier_figure(card.get("calls") or [])
    if k == "chase":
        n = len(ctx.get("overdue") or ())
        return {"value": plain.num(n), "label": "overdue shipment to chase" if n == 1 else "overdue shipments to chase"}
    return None


def supplier_figure(calls):
    """The supplier card's face for the calls still to make, in call order."""
    n = len(calls)
    if not n:
        return {"value": "0", "label": "calls left today"}
    if n == 1:
        return {"value": "1", "label": f"supplier to call: {calls[0]['name']}"}
    return {"value": str(n), "label": f"suppliers to call, {calls[0]['name']} first"}


def call_face(calls, by):
    """The supplier card's face for the calls still to make (in call order): "Call 3
    suppliers today, Cocoa Ridge Chocolatiers first." and what to ask the first one."""
    s, n = calls[0], len(calls)
    out = {"headline": (f"Call {plain.count(n, 'supplier')} today, {s['name']} first." if n > 1
                        else f"Call {s['name']} today.")}
    if s.get("chase"):
        c = s["chase"][0]
        # The card face says what to ask; the PO and tracking numbers are under Details.
        what = f"overdue {c['carrier']} shipment" if c.get("kind") == "shipment" and c.get("carrier") else "overdue order"
        # The headline names the supplier, so the step does not.
        out["nextStep"] = f"Short of {c['part']}: get a date for the {what}."
        out["shipment"] = (f"The shipment: {ship_ref(c)}, due {plain.day(c['date'])}"
                           f"{'' if c.get('tracking') else '; ask for its tracking number too'}.")
        # The card's why line, from the same fields (cut out of the sentence above, it
        # read "due Sat 12 Dec, due Sat 12 Dec" once the ref itself held a date).
        out["owed"] = f"Owed: {po_name(c.get('poId') or (c.get('poIds') or [None])[0])}, due {plain.day(c['date'])}."
    else:
        out["nextStep"] = f"Ask for a ship date for each PO due by {plain.day(by)}."
    return out


def calls_logged(b):
    """The supplier card once SCO's issue statuses are on b["actionItems"] (Packline.Board):
    a call line whose issue is closed (every order the call asks about has an answer, or the
    card was ticked off) drops out, a line with some answers says how many, so the headline, the next step, the shipment line, the supplier lines and callsLeft
    (the menu's Suppliers badge) all count the calls still to make. The server says it, so
    every client of GET /board reads the same count."""
    card = next((c for c in b["cards"] if c["kind"] == "suppliers" and c.get("calls")), None)
    if card is None:
        return b
    open_ = {a["ref"] for a in b["actionItems"] if a["kind"] == "call" and a.get("status") != "closed"}
    left = [c for c in card["calls"] if c["supplierId"] in open_]
    # A call line stays open until every order it asks about has an answer: the answers so far.
    got = b.get("callAnswers") or {}
    asked = {s["supplierId"]: s["openPOsDueSoon"] + s["overdueInTransit"] for s in b.get("suppliers", ())}
    for c in left:
        if got.get(c["supplierId"]):
            c["answered"], c["asked"] = got[c["supplierId"]], asked.get(c["supplierId"])
            c["nextStep"] = (f"{c['answered']} of {c['asked']} answered; get a date or on time for the "
                             f"rest. " + c["nextStep"])
    details = [d for d in card["details"] if not d.startswith("The shipment: ")]
    if left:
        first = left[0]
        card.update(headline=(f"Call {plain.count(len(left), 'supplier')} today, {first['name']} first."
                              if len(left) > 1 else f"Call {first['name']} today."),
                    nextStep=first["nextStep"])
        if first.get("shipment"):
            details.insert(0, first["shipment"])
    else:
        card.update(headline="Every supplier call is logged.",
                    nextStep="Nothing left to call today; the overdue shipments are under Details.")
    card.update(details=details, callsLeft=len(left), figure=supplier_figure(left),
                lines=[l for l in card["lines"] if l["supplierId"] in open_])
    card_face(card, b)
    return b


def measured_lines(humidity):
    """The damp spells zone sensors measured (readings sent to POST /zones/readings), one line each, with what to check: each is its own SCO
    issue, raised by the KPI WarehouseHumidityHigh like the forecast's."""
    from .zones import ZONES
    stored = {z[0]: z[2] for z in ZONES}
    out = []
    for m in (humidity or {}).get("measured") or ():
        if m.get("state") != "open" or m.get("issueStatus", "open") != "open":
            continue
        when = f"{m['zoneName']} damp {plain.span(m['start'], plain.hour_after(m['end']))}, up to {m['peak']}%"
        out.append(f"Measured: {when}: check the {stored.get(m['zoneId'], 'stock')} cases there (its own SCO issue).")
    return out


def open_measured(humidity):
    """The dampest measured spell whose SCO issue is still open (state "open"), with the stock
    kept in its zone ("stored"), or None."""
    from .zones import ZONES
    stored = {z[0]: z[2] for z in ZONES}
    ms = [m for m in (humidity or {}).get("measured") or () if m.get("state") == "open"
          and m.get("issueStatus", "open") == "open" and m.get("peak") is not None and m["peak"] >= damp_threshold(humidity)]
    if not ms:
        return None
    m = max(ms, key=lambda m: m["peak"])
    return dict(m, stored=stored.get(m["zoneId"], "stock"))


def is_reading_line(x):
    """A line readings_lines wrote (the measured figure, or the estimate checked against it)."""
    return x.startswith("Measured: ") or (x.startswith("Your ") and " readings " in x)


def readings_lines(humidity):
    """What the damp card's Details opens with once real readings exist (zones.from_readings):
    the measured figure, said as a reading."""
    from .zones import top_zone
    z = top_zone(humidity.get("fromReadings"))
    if not z:
        return []
    # The measured figure only; the estimate checked against readings is in GET /zones (check).
    return [f"Measured: {z['name'].lower()} {z['last']['rh']}% at {plain.at(z['last']['time'])} ({z['last']['from']})."]


def damp_threshold(humidity):
    """The damp line (%): Sam's setting, as the humidity answer's rule carries it."""
    from .weather import DEFAULT_THRESHOLD
    return humidity.get("threshold") or (humidity.get("rule") or {}).get("threshold") or DEFAULT_THRESHOLD


def act_now(fr, threshold, now=None):
    from .zones import act_now as zones_act_now
    return zones_act_now(fr, threshold, now)


def _damp_level(humidity):
    """The damp card's severity: a reading at the threshold or over makes it high, otherwise the
    forecast's estimate rates it (zones.damp_level, the same rule as the SCO issue)."""
    from .zones import damp_level
    if open_measured(humidity):
        return 1
    return damp_level(humidity["spells"][0]["peak"], humidity.get("fromReadings"),
                      damp_threshold(humidity), bool(humidity.get("dehumidifier")))


def forecast_words(humidity):
    """Where the damp-air forecast comes from, said plainly. Every page counts from the
    contest's today, Fri 11 Dec (weather.CONTEST_NOW): "real National Weather Service forecast
    issued Thu 10 Dec, shown from Fri 11 Dec" (the mock replays it, source "mock"), or for a live one (source "nws", moved by whole
    days) the real date beside it: "real forecast for Mon 14 Dec, shown as Fri 11 Dec"."""
    from .weather import CONTEST_NOW
    h = humidity or {}
    if h.get("source") == "mock":
        when = f" {plain.day(h['issuedAt'])}" if h.get("issuedAt") else ""
        return f"real National Weather Service forecast issued{when}, shown from {plain.day(CONTEST_NOW)}"
    if h.get("source") == "nws":
        real = h.get("realDay")
        if real and real != CONTEST_NOW[:10]:
            return f"real forecast for {plain.day(real)}, shown as {plain.day(CONTEST_NOW)}"
        return f"live forecast for {plain.day(CONTEST_NOW)}" if real else f"live forecast, shown as {plain.day(CONTEST_NOW)}"
    return "forecast"


def _fresh_readings(humidity, asof):
    """In a preview of a later day, readings taken more than zones.NOW_HOURS before that day's
    07:00 are not shown as the room's state (the Mon 14 Dec preview led the damp card
    with Friday 07:00's 72%). The forecast still rates the card; today's own board is untouched."""
    from datetime import datetime, timedelta
    from .zones import NOW_HOURS
    if not humidity or not humidity.get("fromReadings"):
        return humidity
    day = str(to_date(asof))
    if day <= str(humidity.get("now") or "")[:10]:
        return humidity
    cut = datetime.fromisoformat(f"{day}T07:00") - timedelta(hours=NOW_HOURS)
    zones_ = [z for z in humidity["fromReadings"].get("zones", ())
              if datetime.fromisoformat(str(z["last"]["time"])[:16]) >= cut]
    if zones_:
        return humidity
    return dict(humidity, fromReadings=None, measured=[], actNow=None)


def monday_board(data, asof=SNAPSHOT, humidity=None, otif=None,
                 otif_source="SCO KPI SupplierOTIF", window=SHIP_WINDOW_DAYS,
                 basket_near_dated=False):
    """data: the dict csvdata.load() or scdata.load() returns. otif: per-supplier
    {"due", "otif"} PO-line counts read from SCO's KPI SupplierOTIF (inside IRIS); without
    it Python counts them (scorecard.otif). The standing comes from that one OTIF figure.
    The damp-air card comes from the weather forecast; a zone sensor's measured spell is a line
    on it (measured_lines).
    window: the ship rule (lots.window_for, the day21Ships setting); every count follows it.
    basket_near_dated: the basketNearDated setting: this week's baskets may take lots with
    more than 14 days left before the mark-down (markdown.py); off, they follow the stores' rule."""
    humidity = _fresh_readings(humidity, asof)
    suppliers = supplier_scorecard(data["suppliers"], data["supplyShipments"],
                                   data["supplyShipmentLines"], data["purchaseOrders"], asof,
                                   po_lines=data["purchaseOrderLines"])
    by_id = {c["supplierId"]: c for c in scorecard.otif(
        data["suppliers"], data["supplyShipments"], data["supplyShipmentLines"], data["purchaseOrders"],
        data["purchaseOrderLines"], asof)}
    # The second basis, side by side on the supplier sheet: the same lines judged by the date the
    # supplier committed to (scorecard.BASES). The default stays the requested date, SCO's KPI.
    by_commit = {c["supplierId"]: c for c in scorecard.otif(
        data["suppliers"], data["supplyShipments"], data["supplyShipmentLines"], data["purchaseOrders"],
        data["purchaseOrderLines"], asof, basis="committed")}
    for s in suppliers:
        c = by_id.get(s["supplierId"], {})
        s.update({k: c.get(k) for k in ("linesDue", "linesOtif", "otifPct", "missedLate", "missedShort")},
                 weeks=c.get("weeks", []), otifSource="Packline (CSV files)")
        k = by_commit.get(s["supplierId"], {})
        s.update(otifCommittedPct=k.get("otifPct"), linesOtifCommitted=k.get("linesOtif"))
    if otif:
        apply_otif(suppliers, otif, otif_source)
    for s in suppliers:
        s.update(scorecard.standing(s["otifPct"]))
    suppliers.sort(key=lambda r: (r["otifPct"] is None, r["otifPct"] or 0))
    expiring = expiring_inventory(data["productInventory"], data["products"], asof, window)
    expiring["bands"] = lots.expiry_bands(data["productInventory"], asof, window)
    expiring["horizon"] = lots.expiry_horizon(data["productInventory"])
    expiring["markdown"] = lots.markdown_order(data["productInventory"], data["products"],
                                               data["purchaseOrderLines"], asof, window)
    expiring["valueExpiring"] = round(sum(l["value"] or 0 for l in expiring["markdown"]), 2)
    expiring["byType"] = stock.by_type(expiring["markdown"], data["products"])
    # Before the mark-down: what this week's baskets can still use (markdown.basket_use).
    expiring["baskets"] = markdown.basket_use(data, expiring["markdown"], asof,
                                              min_days=markdown.basket_min_days(window, basket_near_dated))
    if not basket_near_dated:
        # What the setting would change, said beside it: the units this week's baskets could take.
        opt = markdown.basket_use(data, expiring["markdown"], asof)
        expiring["basketOption"] = {"units": opt["units"], "value": opt["value"], "basketCount": opt["basketCount"],
                                    "minDays": opt["minDays"]}
    for l in expiring["markdown"]:
        l["toBaskets"] = expiring["baskets"]["lots"].get(l["lotId"], 0.0)
        l["markDown"] = l["quantity"] - l["toBaskets"]
    expiring["summary"] = markdown_summary(expiring, data["productInventory"], data["purchaseOrderLines"], asof)
    expiring["unitCosts"] = {k: round(v, 4) for k, v in sorted(lots.unit_costs(data["purchaseOrderLines"]).items())}
    writeoff = lots.write_off(data["productInventory"], data["products"], asof)
    late = late_sales_orders(data["salesOrders"], asof, data.get("customers", ()),
                             data["salesOrderLines"], data["salesShipmentLines"])
    revenue = revenue_by_product(data["salesOrders"], data["salesOrderLines"], data["products"], asof,
                                 data["salesShipmentLines"])
    # A Poor or Very poor supplier's arrival is never counted on: a backup order covers it.
    by_sup = {s["supplierId"]: s for s in suppliers}
    week = packweek.week_check(data, asof, poor={s["supplierId"] for s in suppliers
                                                 if s["standing"] in CALL_STANDINGS}, window=window)
    for r in week["atRisk"]:
        ro = r.get("reorder") or {}
        for b in ro.get("covers", []) + [ro.get("skipped") or {}]:
            if b.get("supplierId") in by_sup:
                b.update(standing=by_sup[b["supplierId"]]["standing"])
    hold_ups(late, data, week)
    chase = chase_by_supplier(week)
    for s in suppliers:
        s["chase"] = chase.get(s["supplierId"], [])
        if s["chase"]:
            s["advice"] = chase_advice(s["chase"], s["overdueInTransit"])
        elif s["overdueInTransit"] and s["advice"] == scorecard.STANDINGS[-1][2]:
            n = s["overdueInTransit"]
            s["advice"] = f"Chase {plain.count(n, 'overdue shipment')}."
    parts = sorted({_g(r, "ProductId") for r in data["productInventory"]})
    names = {_g(p, "uid"): _g(p, "Name") for p in data["products"]}
    pick = []
    for item in parts:
        res = lots.next_lot(data["productInventory"], item, asof, window)
        pick.append({"productId": item, "name": names.get(item, item), "lot": res["lot"],
                     "skipped": len(res["skipped"])})

    # Each line is (kind, ref, text): kind and ref let the screen pick an icon and a link,
    # text is the sentence Sam reads.
    todo = []
    short_rows = {r["productId"]: r for r in week["atRisk"]}
    # Only a part that what is due this week leaves short is a line: it needs an order now. A
    # gap that this week's arrivals cover (one of them overdue) is an info line (covered), and
    # its overdue arrival is on the supplier call (call_why).
    for r in [r for r in week["atRisk"] if r["shortfall"]][:3]:
        todo.append(("short", r["productId"], short_text(r, week["days"], to_date(asof) + timedelta(days=week["days"]))))
    # Every shipment past its PO date, whatever part or supplier: one line, one
    # chase entry per supplier, so a call to Cocoa Ridge about card 1's shipment is no surprise.
    overdue = overdue_shipments(data, asof)
    chase_card = chase_overdue(overdue, {s["supplierId"]: s["name"] for s in suppliers})
    if chase_card:
        todo.append(("chase", None, chase_card[0]))
    # One call rule (call_why): the supplier holding an overdue arrival a short item waits on
    # first, then the Poor and Very poor ones that owe POs this week, worst on time first.
    by = to_date(asof) + timedelta(days=week["days"])
    to_call = sorted((s for s in suppliers if call_why(s)),
                     key=lambda s: (not s.get("chase"), s["otifPct"] if s.get("otifPct") is not None else 101))
    for s in suppliers:
        s["callWhy"] = call_why(s)
        s["callRank"] = to_call.index(s) + 1 if s in to_call else None
        s["callGroup"] = call_group(s)
    for s in to_call:
        todo.append(("call", s["supplierId"], call_text(s, by)))
    if chase_card and to_call:
        called = [s["name"] for s in to_call if s["overdueInTransit"]]
        if called:
            chase_card = (chase_card[0], chase_card[1], chase_card[2] + " Ask " + (", ".join(called[:-1]) + " and "
                          if len(called) > 1 else "") + called[-1] + " when you call " + ("them" if len(called) > 1 else "it") + ".")
    if writeoff:
        todo.append(("pull", None,
                     f"Pull {plain.count(expiring['unitsExpired'], 'expired unit')} in "
                     f"{plain.count(len(writeoff), 'lot')} off the shelf "
                     f"({plain.pct(expiring['pctExpired'])} of stock on hand)."))
    if expiring["unitsExpiring"]:
        # One line: the lots, in mark-down order, are one press away (Issues page).
        todo.append(("expiring", None, expiring_text(expiring, week)[0]))
    if late["count"]:
        verb = "is" if late["count"] == 1 else "are"
        todo.append(("late", None, f"{plain.count(late['count'], 'store order')} {verb} past the committed "
                                   f"ship date with units still to ship: {plain.money(late['unshipped'])} unshipped."))
    if humidity and humidity.get("spells"):
        sp = humidity["spells"][0]
        inside = (humidity.get("rule") or {}).get("insideC", 15)
        dew = f", outdoor dew point up to {plain.num(sp['dewC'], 1)} °C" if sp.get("dewC") is not None else ""
        todo.append(("damp", None,
                     f"Damp air {plain.span(sp['start'], plain.hour_after(sp['end']))} ({forecast_words(humidity)}): "
                     f"{WORST_CASE.lower()} {sp['peak']}% inside at {plain.num(inside, 1)} °C. "
                     f"{warm_step(sp, damp_threshold(humidity), inside) or DAMP_STEP}"))
    todo.sort(key=lambda t: PRIORITY[t[0]])
    action_items = []
    for k, r, t in todo:
        uids = line_issues(k, r, asof, humidity)
        step = (" ".join(x for x in (basket_step(expiring), markdown_first_step(expiring["summary"]),
                                     expiring_text(expiring, week)[1]) if x) if k == "expiring"
                else short_next_step(short_rows[r]) if k == "short"
                else chase_card[2] if k == "chase"
                else call_step(by_sup[r], by) if k == "call"
                else late_step(late, short_rows) if k == "late"
                else NEXT_STEP[k])
        action_items.append({"kind": k, "ref": r, "text": t, "uid": uids[0] if uids else None, "uids": uids,
                             "owner": OWNER[k], "nextStep": step,
                             # A short part that what is due this week covers is less severe.
                             "severity": 2 if k == "short" and not short_rows[r]["shortfall"]
                             # A mark-down at SCO's warning level is a manager's decision: high.
                             else 1 if k == "expiring" and expiring["summary"]["severe"]
                             # A damp spell: the severity its SCO issue has (one rule, issues.damp_severity).
                             # Real readings first: measured against the threshold (zones.damp_level).
                             else _damp_level(humidity) if k == "damp"
                             # Late store orders: SCO's KPI LateStoreOrders' level (its SCO issue too).
                             else kpi_level("LateStoreOrders", late["count"]) if k == "late"
                             else SEVERITY[k]})
        if k == "chase":
            action_items[-1]["lines"] = chase_card[1]
    # High severity first (as in SCO), then what Sam acts on today: an order that cannot wait,
    # the stores already waiting, the expired stock, the calls, the mark-down; the damp air
    # still to come last.
    action_items.sort(key=plan_order)
    actions = [a["text"] for a in action_items]
    by_name = {s["supplierId"]: s for s in suppliers}
    if humidity and humidity.get("spells"):
        # Where the first spell's damp air reaches, from the lots' places (samples.exposure).
        from . import samples
        sp0 = humidity["spells"][0]
        at = sp0.get("inC") or (humidity.get("rule") or {}).get("insideC") or 12
        humidity["exposure"] = samples.exposure(sp0["peak"], at, data["productInventory"], data["products"],
                                                (humidity.get("rule") or {}).get("threshold", 65), asof)
        humidity["exposureText"] = samples.exposure_line(humidity["exposure"])
    cards = plan_cards(action_items, {"expiring": expiring, "late": late, "humidity": humidity,
                                      "writeOff": writeoff, "expiringWhy": expiring_text(expiring, week)[1],
                                      "expiringText": expiring_text(expiring, week)[0],
                                      "suppliers": by_name, "chase": chase_card, "by": by, "asof": asof,
                                      "short": week["atRisk"], "overdue": overdue,
                                      "coverBasis": [{"name": r["name"], "text": cover.basis(r["coverPlan"]),
                                                      "tables": cover.odds_tables(r["coverPlan"])}
                                                     for r in week["atRisk"] if r.get("coverPlan")]})
    covered = [covered_text(r, by, {s["supplierId"] for s in to_call},
                            sum(1 for o in late["orders"] if any(p["productId"] == r["productId"] for p in o.get("short") or ())))
               for r in week["atRisk"] if not r["shortfall"]]
    out = {"asof": to_date(asof).isoformat(), "actions": actions, "actionItems": action_items,
            "cards": cards, "covered": covered,
            "suppliers": suppliers, "standingRule": scorecard.RULE, "callRule": CALL_RULE, "callOrder": CALL_ORDER, "callGroups": CALL_GROUPS,
            "expiring": expiring, "writeOff": writeoff, "lateSalesOrders": late, "revenue": revenue,
            "week": week, "nextLots": pick, "humidity": humidity,
            # No damp spell ahead: the Plan says so where the damp-air card would be.
            "dampNote": no_damp_note(humidity) if humidity is not None else None,
            # The ship rule every lot count above uses (task 2's 21-day boundary, a setting).
            "shipRule": {"windowDays": window, "day21Ships": window != SHIP_WINDOW_DAYS,
                         "basketNearDated": bool(basket_near_dated),
                         "text": lots.rule_text(window)},
            # Where the stock is: the site of each inventory row, by name (no bins in the data).
            "sites": {_g(l, "uid"): _g(l, "Name") for l in data.get("locations", ())
                      if _g(l, "uid") in {_g(r, "siteLocationId") for r in data["productInventory"]}},
            }
    # How each PO the board names is said on the phone (common.po_name), for the screens' labels.
    out["poNames"] = {uid: po_name(uid) for uid in sorted(_po_ids(out))}
    return out


def _po_ids(obj):
    """Every PO uid the board names (under poId or poIds), anywhere in it."""
    found = set()
    stack = [obj]
    while stack:
        o = stack.pop()
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "poId" and v:
                    found.add(v)
                elif k == "poIds" and v:
                    found.update(x for x in v if x)
                else:
                    stack.append(v)
        elif isinstance(o, list):
            stack.extend(o)
    return found

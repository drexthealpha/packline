// Moving between screens never hangs the tab: Back, Forward and typed addresses between
// two items of one screen, and between screens. (A table re-rendering itself forever on
// Back once froze the Lots screen.) Runs on the recorded API answers, like laws.mjs.
//   node ux/nav.mjs
import { createRequire } from "node:module"
import { serve } from "./serve.mjs"

const require = createRequire(import.meta.url)
const { chromium } = require("playwright")

const server = await serve()
const base = `http://127.0.0.1:${server.address().port}/packline/`
const browser = await chromium.launch()
let failed = 0
const alive = (page) =>
  Promise.race([page.evaluate(() => document.querySelector("h1")?.textContent ?? ""), new Promise((ok) => setTimeout(() => ok(null), 5000))])
try {
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 } })
  const steps = [
    ["open", () => page.goto(`${base}#/lots/PART001`)],
    ["pick another item", () => page.evaluate(() => (location.hash = "#/lots/PART004"))],
    ["Back", () => page.goBack()],
    ["Forward", () => page.goForward()],
    ["typed address, same screen", () => page.goto(`${base}#/lots/PART010`)],
    ["supplier sheet", () => page.goto(`${base}#/suppliers/SUP-0005`)],
    ["Back to the list", () => page.goto(`${base}#/suppliers`)],
    ["Back", () => page.goBack()],
    ["issues", () => page.goto(`${base}#/issues`)],
    ["orders", () => page.goto(`${base}#/orders`)],
    ["Back", () => page.goBack()],
  ]
  for (const [name, go] of steps) {
    await go()
    await page.waitForTimeout(1200)
    const h1 = await alive(page)
    if (h1 === null) {
      failed++
      console.log(`FAIL  ${name}: the tab stopped answering (${page.url()})`)
      break
    }
    console.log(`PASS  ${name}: ${h1} (${page.url().split("#")[1]})`)
  }
  // The plan's supplier card opens the first supplier's sheet, which starts with the shipment to chase.
  if (!failed) {
    await page.goto(`${base}#/`)
    await page.locator("[data-card-kind=suppliers] a", { hasText: "Open the first call" }).first().click()
    await page.locator("[role=dialog]").waitFor({ timeout: 5000 }).catch(() => {})
    const first = await page.evaluate(() => {
      const d = document.querySelector("[role=dialog]")
      return document.getElementById(d?.getAttribute("aria-describedby") ?? "")?.textContent ?? ""
    })
    // Named in words (carrier, units, part); the PO and tracking numbers are under Details.
    const named = /Chase the (\S+ shipment|PO) of [\d,]+ /.test(first) && !/No action/.test(first)
    if (named) console.log(`PASS  the supplier card opens the sheet with the shipment to chase first: ${first.trim().slice(0, 70)}`)
    else {
      failed++
      console.log(`FAIL  the supplier card's sheet starts with: ${first.trim().slice(0, 70)}`)
    }
  }
  // A double click on "Log the call" logs one call, not two.
  if (!failed) {
    let calls = 0
    page.on("request", (r) => r.method() === "POST" && /\/call$/.test(r.url()) && calls++)
    await page.goto(`${base}#/suppliers`)
    await page.getByRole("button", { name: /^Call Prairie Crunch Snacks/ }).first().click()
    await page.getByRole("button", { name: "Log the call" }).dblclick()
    await page.waitForTimeout(800)
    if (calls === 1) console.log("PASS  double click on Log the call: one call sent")
    else {
      failed++
      console.log(`FAIL  double click on Log the call: ${calls} calls sent`)
    }
  }
  // After a call that answers every order is logged, the plan's supplier card and the menu's Suppliers count drop
  // together (one count, the server's: GET /board's callsLeft), at 1280, 390 and 360 px, with
  // SCO's answer kept as SCO keeps it (the fixture server remembers the closed call issue and
  // answers with the board the server words for it).
  if (!failed) {
    for (const width of [1280, 390, 360]) {
      const kept = await serve(0, { keep: true })
      const at = `http://127.0.0.1:${kept.address().port}/packline/`
      const p2 = await browser.newPage({ viewport: { width, height: width > 800 ? 900 : 844 } })
      const errors = []
      p2.on("console", (m) => m.type() === "error" && errors.push(m.text()))
      p2.on("pageerror", (e) => errors.push(String(e)))
      const card = () => p2.locator("[data-card-kind=suppliers] [data-slot=card-title]").first().textContent()
      const menuCount = async () => {
        if (width < 768) await p2.getByRole("button", { name: /menu|sidebar/i }).first().click()
        const label = await p2.locator("a[href='#/suppliers']").first().getAttribute("aria-label")
        if (width < 768) await p2.keyboard.press("Escape")
        return label
      }
      await p2.goto(`${at}#/`)
      await p2.locator("[data-card-kind=suppliers]").waitFor({ timeout: 5000 })
      const before = [await card(), await menuCount()]
      await p2.goto(`${at}#/suppliers`)
      await p2.getByRole("button", { name: /^Call Prairie Crunch Snacks/ }).first().click()
      // Every order the call asks about answered: the others on time.
      await p2.getByRole("button", { name: "All others on time" }).click()
      await p2.getByRole("button", { name: "Log the call" }).click()
      await p2.waitForTimeout(1000)
      await p2.goto(`${at}#/`)
      await p2.waitForTimeout(800)
      const after = [await card(), await menuCount()]
      const wide = await p2.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)
      const want = ["3 suppliers to call, Cocoa Ridge Chocolatiers first", "Suppliers, 3 waiting",
                    "2 suppliers to call, Cocoa Ridge Chocolatiers first", "Suppliers, 2 waiting"]
      const got = [...before, ...after]
      if (got.join("|") === want.join("|") && !errors.length && !wide) {
        console.log(`PASS  ${width} px: after the call, the supplier card reads "${after[0]}" and the menu "${after[1]}"; no console error, no sideways scroll`)
      } else {
        failed++
        console.log(`FAIL  ${width} px: ${JSON.stringify(got)}; console errors ${JSON.stringify(errors)}; sideways scroll ${wide}`)
      }
      await p2.close()
      kept.close()
    }
  }
  // Issues for a Monday glance: this week's lots and the other issues first, the later
  // expiry weeks folded behind one button; open, every row is there.
  if (!failed) {
    await page.goto(`${base}#/issues`)
    await page.getByText(/^Damp air Tue/).first().waitFor({ timeout: 5000 }).catch(() => {})
    const rowsNow = () => page.locator("table tbody tr").count()
    const before = await rowsNow()
    // Panel 53: the headline said 7 while the filter said "Open (8)" and 8 rows showed. One
    // count now: the headline, the filter and the rows agree, and the line under the headline
    // ties them to the Plan's open tasks (the menu's Plan badge).
    const head = Number((await page.locator("[data-open-count]").textContent()) ?? -1)
    const filter = Number(((await page.getByRole("combobox", { name: "Show issues of one kind" }).textContent()) ?? "").match(/Open \((\d+)\)/)?.[1] ?? -2)
    const planLine = ((await page.locator("[data-plan-line]").textContent().catch(() => "")) ?? "").trim()
    const planTasks = Number(planLine.match(/^The Plan's (\d+) tasks?/)?.[1] ?? -3)
    const badge = Number((await page.locator('a[href="#/"] + [data-sidebar="menu-badge"], [data-sidebar="menu-badge"]').first().textContent().catch(() => "")) || -4)
    const split = [...planLine.matchAll(/ as (\d+) rows/g)].reduce((t, m) => t + Number(m[1]) - 1, 0)
    const lotRows = await page.locator("table tbody tr", { hasText: /lots? to mark down/ }).count()
    if (head === filter && head === Math.min(before, 10) && planTasks === badge && planTasks + split === head)
      console.log(`PASS  Issues counts agree: headline ${head}, filter Open (${filter}), ${before} rows; "${planLine}" (Plan badge ${badge}, ${lotRows} lot row)`)
    else {
      failed++
      console.log(`FAIL  Issues counts: headline ${head}, filter Open (${filter}), ${before} rows, Plan badge ${badge}, line "${planLine}"`)
    }
    const label = (await page.locator("[data-later-weeks]").textContent()) ?? ""
    await page.locator("[data-later-weeks]").click()
    await page.waitForTimeout(300)
    const after = await rowsNow()
    const n = Number(label.match(/(\d+) rows?/)?.[1] ?? -1)
    // The table shows 10 rows a page; past that, its pager counts them all.
    const all = before + n
    const pager = all > 10 ? await page.getByText(new RegExp(`of ${all}$`)).count() : 1
    if (n > 0 && after === Math.min(all, 10) && pager > 0) console.log(`PASS  Issues: ${before} rows first; "${label}" opens the other ${n} (${all} rows in all)`)
    else {
      failed++
      console.log(`FAIL  Issues fold: ${before} rows, then ${after}; button "${label}"`)
    }
  }
  // The forecast's source, said plainly in both states: live from the
  // weather service (the recorded answers say "nws"), and the recorded fallback (the mock,
  // issued Thu 10 Dec), here by rewriting the humidity and board answers.
  if (!failed) {
    const states = [
      // Both on the contest's calendar: one today (Fri 11 Dec) on every page.
      // Live keeps the real date beside it, in one plain label.
      ["live", "nws", /^Forecast: real forecast for Mon 14 Dec, shown as Fri 11 Dec, fetched at 20:41; now is Fri 11 Dec, 07:00\./, /real forecast for Mon 14 Dec, shown as Fri 11 Dec/],
      ["recorded", "mock", /^Forecast: issued Thu 10 Dec for the warehouse's grid point; its hours are moved by whole days onto the contest's week, as the contest data ends Fri 11 Dec\. Now is Fri 11 Dec, 07:00\. Not live\./, /real National Weather Service forecast issued Thu 10 Dec, shown from Fri 11 Dec/],
    ]
    for (const [name, source, line, card] of states) {
      const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
      if (source)
        await p.route(/\/packline\/(humidity|board)$/, async (r) => {
          const res = await r.fetch()
          const j = await res.json()
          const h = j.humidity ?? j
          Object.assign(h, { source, issuedAt: "2026-12-10T11:05:04+00:00", fetchedAt: "2026-12-14T01:41:34Z", realDay: source === "nws" ? "2026-12-14" : null })
          const said = (t) => t.replace(/real forecast for Mon 14 Dec, shown as Fri 11 Dec|real National Weather Service forecast issued Thu 10 Dec, shown from Fri 11 Dec/, source === "mock" ? "real National Weather Service forecast issued Thu 10 Dec, shown from Fri 11 Dec" : "real forecast for Mon 14 Dec, shown as Fri 11 Dec")
          for (const a of j.actionItems ?? []) if (a.kind === "damp") a.text = said(a.text)
          for (const c of j.cards ?? []) if (c.kind === "damp") (c.details = c.details.map(said)), (c.more = (c.more ?? []).map(said))
          await r.fulfill({ response: res, json: j })
        })
      // The forecast's technical line is on For IT; Weather says it in one plain line.
      await p.goto(`${base}#/it`)
      const text = (await p.locator("[data-forecast-line]").first().textContent({ timeout: 8000 }).catch(() => "")).trim()
      await p.goto(`${base}#/`)
      await p.locator("[data-action-card]").first().waitFor({ timeout: 8000 }).catch(() => {})
      const plan = await p.evaluate(() => document.querySelector("main")?.textContent ?? "")
      // The damp card's details (behind its Details click) say where the forecast comes from.
      for (let i = 0; i < 3; i++) {
        const shown = await p.locator("[data-card-kind=damp] [data-card-details] p").first().waitFor({ timeout: 1500 }).then(() => true, () => false)
        if (shown) break
        if (!(await p.locator("[data-card-kind=damp] [data-card-details]").first().evaluate((d) => d.open).catch(() => false)))
          await p.locator("[data-card-kind=damp] summary").first().click({ timeout: 8000 }).catch(() => {})
      }
      // ... under "More about this", one more click.
      await p.locator("[data-card-kind=damp] [data-card-more] > summary").first().click({ timeout: 8000 }).catch(() => {})
      await p.locator("[data-card-kind=damp] [data-card-more] p").first().waitFor({ timeout: 3000 }).catch(() => {})
      const damp = (await p.locator("[data-card-kind=damp] [data-card-details]").first().textContent({ timeout: 8000 }).catch(() => "")).trim()
      // A replay says "real" only of the forecast itself, with the day it was issued (so it never
      // passes for today's); live says "real" only for the forecast's own date.
      const replayWords = (t) => t.replace(/real (National Weather Service )?forecast,? issued (Thu )?10 Dec/gi, "")
      const ok = line.test(text) && card.test(damp) && (source === "nws" || !/\breal\b/i.test(replayWords(text + plan)))
      console.log(`${ok ? "PASS" : "FAIL"}  ${name} forecast said plainly: ${text.slice(0, 80)} | ${damp.slice(0, 80)}`)
      if (!ok) failed++
      await p.close()
    }
  }
  // Saving Settings: the open page shows the new values at once, without a reload (here the
  // Weather page, its humidity answer giving the saved 70% once the save is in).
  if (!failed) {
    const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
    let saved = false
    await p.route(/\/packline\/settings$/, async (r) => {
      if (r.request().method() !== "POST") return r.continue()
      saved = true
      await r.fulfill({ json: { setPointC: 12, humidityThreshold: 70, dehumidifier: false, outdoorIssue: false, day21Ships: false, basketNearDated: false, forecast: "recorded", issues: {} } })
    })
    await p.route(/\/packline\/humidity$/, async (r) => {
      const res = await r.fetch()
      const j = await res.json()
      if (saved) j.threshold = 70
      await r.fulfill({ response: res, json: j })
    })
    await p.goto(`${base}#/weather`)
    await p.getByText(/Damp air: 65% or more/).first().waitFor({ timeout: 8000 })
    // Settings sits under the menu's "More".
    if (!(await p.getByRole("button", { name: "Settings", exact: true }).isVisible())) await p.getByRole("button", { name: "More", exact: true }).click()
    await p.getByRole("button", { name: "Settings", exact: true }).click()
    await p.getByLabel(/^Air counts as damp from/).fill("70")
    await p.getByRole("button", { name: "Save" }).click()
    const ok = await p.getByText(/Damp air: 70% or more/).first().waitFor({ timeout: 5000 }).then(() => true, () => false)
    console.log(`${ok ? "PASS" : "FAIL"}  after Save in Settings the open Weather page shows 70% without a reload`)
    if (!ok) failed++
    await p.close()
  }
  // Settings is a panel, not a page: the menu's Settings and the address #/settings both open
  // it over the plan, as the README says.
  if (!failed) {
    const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
    const errors = []
    p.on("pageerror", (e) => errors.push(String(e)))
    await p.goto(`${base}#/settings`)
    const panel = p.getByRole("dialog", { name: "Settings" })
    const opened = await panel.waitFor({ timeout: 8000 }).then(() => true, () => false)
    const form = opened && (await panel.locator("[data-settings]").waitFor({ timeout: 8000 }).then(() => true, () => false))
    const h1 = await alive(p)
    const ok = opened && form && /^Plan/.test(h1 ?? "") && !errors.length
    console.log(`${ok ? "PASS" : "FAIL"}  #/settings opens the Settings panel over the ${h1} page`)
    if (!ok) failed++
    await p.close()
  }
  // One figure reads the same on every page, one decimal (the rule GET /board, GET /kpis and
  // the IRIS BI dashboard follow: Packline.Test.Board TestSameFigureOnEveryScreen): SupplierOTIF
  // is 1,989 of 2,455 = 81.0% on the plan's tile, never SCO's rounded 82; Golden Oven is 61.5%
  // in the supplier table, on its supplier sheet and in the plan's call line.
  if (!failed) {
    const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
    await p.goto(`${base}#/`)
    // The SCO KPIs are folded under the plan: one tap opens them.
    await p.locator("[data-phone-fold] summary", { hasText: "SCO KPIs" }).click()
    await p.locator("[data-kpi=SupplierOTIF]").waitFor({ timeout: 8000 })
    const tile = (await p.locator("[data-kpi=SupplierOTIF] [data-slot=card-title]").textContent())?.trim()
    await p.goto(`${base}#/suppliers`)
    const row = p.locator("tr", { hasText: "Golden Oven Bakery" }).first()
    await row.waitFor({ timeout: 8000 })
    const table = (await row.textContent()) ?? ""
    await p.goto(`${base}#/suppliers/SUP-0002`)
    await p.locator("[role=dialog]").waitFor({ timeout: 8000 })
    const sheet = (await p.locator("[role=dialog]").textContent()) ?? ""
    const ok = !!tile?.startsWith("81.0%") && table.includes("61.5%") && sheet.includes("61.5%") && !/\b62%|\b82%/.test(table + sheet)
    console.log(`${ok ? "PASS" : "FAIL"}  one figure, one decimal: OTIF tile ${tile}; Golden Oven ${table.includes("61.5%") ? "61.5%" : "?"} in the table and ${sheet.includes("61.5%") ? "61.5%" : "?"} on its sheet`)
    if (!ok) failed++
    await p.close()
  }
  // The call is one surface: Call on the supplier's sheet turns the sheet into the call (no
  // window on top of it), its text is not cut off, and Back to details returns.
  {
    const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
    await p.goto(`${base}#/suppliers/SUP-0005`)
    await p.getByRole("button", { name: /^Call Prairie Crunch Snacks/ }).click()
    await p.getByRole("button", { name: "Log the call" }).waitFor({ timeout: 8000 })
    const surfaces = await p.locator("[role=dialog]").count()
    const cut = await p.evaluate(() => [...document.querySelectorAll("[role=dialog] [data-call] li, [role=dialog] [data-call] p")].filter((el) => el.scrollWidth > el.clientWidth + 1).length)
    await p.getByRole("button", { name: "Back to details" }).click()
    const back = await p.getByRole("tab", { name: /Orders still to ship/ }).waitFor({ timeout: 8000 }).then(() => true, () => false)
    const ok = surfaces === 1 && cut === 0 && back
    console.log(`${ok ? "PASS" : "FAIL"}  the call opens in the supplier's own sheet: ${surfaces} surface(s) open, ${cut} line(s) cut off, Back to details ${back ? "returns" : "fails"}`)
    if (!ok) failed++
    await p.close()
  }
  // A saved meter reading is said under the form, in the page's flow: it covers no field and
  // not the Save button, at 1280 and 360 px.
  for (const width of [1280, 360]) {
    const p = await browser.newPage({ viewport: { width, height: width > 800 ? 900 : 780 } })
    await p.goto(`${base}#/weather`)
    await p.getByRole("table", { name: "Damp spells" }).waitFor({ timeout: 8000 })
    await p.getByText("Type in a meter reading").click()
    const form = p.locator("[data-reading-form]")
    await form.getByRole("combobox", { name: "Zone" }).click()
    await p.getByRole("option", { name: "Candy aisle" }).click()
    await form.getByLabel("Humidity, %").fill("58")
    await form.getByRole("button", { name: "Save the reading" }).click()
    await form.locator("[data-reading-saved]").waitFor({ timeout: 8000 })
    const over = await p.evaluate(() => {
      const msg = document.querySelector("[data-reading-saved]").getBoundingClientRect()
      const hit = (r) => !(r.right <= msg.left || r.left >= msg.right || r.bottom <= msg.top || r.top >= msg.bottom)
      const fields = [...document.querySelectorAll("[data-reading-form] input, [data-reading-form] button, [data-reading-form] [role=combobox]")]
      const toasts = [...document.querySelectorAll("[data-sonner-toast]")].map((t) => t.getBoundingClientRect())
      const formBox = document.querySelector("[data-reading-form] form").getBoundingClientRect()
      return fields.filter((f) => hit(f.getBoundingClientRect())).length + toasts.filter((t) => !(t.right <= formBox.left || t.left >= formBox.right || t.bottom <= formBox.top || t.top >= formBox.bottom)).length
    })
    console.log(`${over ? "FAIL" : "PASS"}  ${width} px: the saved reading's message covers ${over} field(s) or button(s) of the form`)
    if (over) failed++
    await p.close()
  }
  // "Today" in the menu is a plain line, not a date control: another day is chosen in
  // Settings with its own button, and the menu then offers the way back.
  {
    const p = await browser.newPage({ viewport: { width: 1280, height: 900 } })
    await p.goto(`${base}#/`)
    await p.locator("h1").first().waitFor()
    const pickers = await p.locator("[data-sidebar=footer] input").count()
    const today = (await p.locator("[data-today]").textContent())?.trim()
    const ok = pickers === 0 && /^Today: /.test(today ?? "")
    console.log(`${ok ? "PASS" : "FAIL"}  the menu's "${today}" is a plain line (${pickers} input(s) in the menu's foot)`)
    if (!ok) failed++
    await p.close()
  }
} finally {
  await browser.close()
  server.close()
}
if (failed) process.exit(1)

// Live-stack check: every page at 1280, 390 and 360 px, console errors, sideways scroll; the
// Plan screenshot at 1280x900 light (argument: path to write it).
import { createRequire } from "node:module"
const require = createRequire(import.meta.url)
const { chromium } = require("playwright")
const BASE = "http://localhost:52773/packline/"
const shot = process.argv[2]
const b = await chromium.launch()
let bad = 0
for (const width of [1280, 390, 360]) {
  const ctx = await b.newContext({ viewport: { width, height: width === 1280 ? 900 : 844 }, colorScheme: "light", httpCredentials: { username: "sam", password: "packline-demo" } })
  const p = await ctx.newPage()
  const errs = []
  await p.goto(BASE, { waitUntil: "networkidle" })
  await p.getByLabel("User name").fill("sam")
  await p.getByLabel("Password").fill("packline-demo")
  await p.getByRole("button", { name: "Sign in" }).click()
  await p.locator("[data-action-card]").first().waitFor()
  p.on("console", (m) => m.type() === "error" && errs.push(m.text()))
  p.on("pageerror", (e) => errs.push(String(e)))
  for (const hash of ["", "suppliers", "suppliers/SUP-0005", "lots", "lots/PART004", "weather", "orders", "issues", "settings"]) {
    await p.evaluate((h) => { location.hash = "#/" + h }, hash)
    await p.waitForLoadState("networkidle")
    await p.waitForTimeout(1500)
    const sx = await p.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)
    const text = await p.evaluate(() => document.body.innerText)
    const err = /Could not load|could not load|PYTHON EXCEPTION|ERROR #/.test(text)
    if (sx > 0 || errs.length || err) bad++
    console.log(`${width} #/${hash}: scroll ${sx}, console errors ${errs.length}${err ? ", ERROR TEXT ON PAGE" : ""}${errs.length ? " " + errs.join(" | ").slice(0, 200) : ""}`)
    errs.length = 0
    if (width === 1280 && hash === "" && shot) await p.screenshot({ path: shot })
    if (hash === "") {
      const later = await p.locator("[data-later]").first().textContent().catch(() => null)
      const note = await p.locator("[data-damp-note]").count()
      console.log(`  done button: ${later?.trim()}; no-damp line shown: ${note}`)
    }
    if (hash === "settings") { console.log("  settings: " + (await p.locator("[data-settings]").innerText({ timeout: 10000 }).catch(() => "NOT OPEN")).replace(/\s+/g, " ").slice(0, 300)); await p.keyboard.press("Escape") }
  }
  // Sign out, so the session frees its IRIS license slot.
  await p.evaluate(() => { location.hash = "#/" })
  if (width < 1024) await p.getByRole("button", { name: /menu|sidebar/i }).first().click().catch(() => {})
  await p.getByText("Sign out").first().click().catch((e) => console.log("sign out: " + e.message.slice(0, 80)))
  await p.waitForTimeout(800)
  await ctx.close()
}
await b.close()
console.log(bad ? `FAILED: ${bad}` : "ALL OK")

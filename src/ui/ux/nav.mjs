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
  // Monday card 1's main button opens a supplier sheet that starts with the shipment to chase.
  if (!failed) {
    await page.goto(`${base}#/`)
    await page.locator("[data-primary]").first().click()
    await page.locator("[role=dialog]").waitFor({ timeout: 5000 }).catch(() => {})
    const first = await page.evaluate(() => {
      const d = document.querySelector("[role=dialog]")
      return document.getElementById(d?.getAttribute("aria-describedby") ?? "")?.textContent ?? ""
    })
    const named = /Chase PO [0-9a-f]{8} \(\S+ [0-9a-f]{8}\)/.test(first) && !/No action/.test(first)
    if (named) console.log(`PASS  card 1 opens the sheet with the shipment to chase first: ${first.trim().slice(0, 70)}`)
    else {
      failed++
      console.log(`FAIL  card 1's sheet starts with: ${first.trim().slice(0, 70)}`)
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
} finally {
  await browser.close()
  server.close()
}
if (failed) process.exit(1)

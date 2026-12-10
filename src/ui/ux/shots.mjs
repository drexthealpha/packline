// Screenshots of every screen for review: 1280 and 390 px wide, light, plus Monday dark.
// The window is made as tall as the page, so the sidebar and overlays fill it as they do
// on a real screen (a "full page" capture would cut fixed parts at the first screen).
//   node ux/shots.mjs OUT_DIR
import { createRequire } from "node:module"
import { mkdirSync } from "node:fs"
import { join } from "node:path"
import { serve } from "./serve.mjs"
import { STATES, open } from "./states.mjs"

const require = createRequire(import.meta.url)
const { chromium } = require("playwright")

const out = process.argv[2]
if (!out) throw new Error("usage: node ux/shots.mjs OUT_DIR")
mkdirSync(out, { recursive: true })

const SHOTS = [
  ...STATES.filter((s) => s.name !== "not-found").flatMap((s) => [
    { state: s, width: 1280, file: `${s.name}-1280.png` },
    { state: s, width: 390, file: `${s.name}-390.png` },
  ]),
  { state: STATES[0], width: 1280, dark: true, file: "monday-1280-dark.png" },
  { state: STATES[0], width: 390, dark: true, file: "monday-390-dark.png" },
]

const server = await serve()
const base = `http://127.0.0.1:${server.address().port}/packline/`
const browser = await chromium.launch()
try {
  for (const s of SHOTS) {
    const height = s.width > 800 ? 900 : 844
    const ctx = await browser.newContext({
      viewport: { width: s.width, height },
      deviceScaleFactor: 1,
      colorScheme: s.dark ? "dark" : "light",
      reducedMotion: "reduce",
      hasTouch: s.width < 800,
    })
    const page = await ctx.newPage()
    await open(page, base, s.state)
    const dialog = await page.locator("[role=dialog]").count()
    if (!dialog) {
      // Grow the window to the page, then let charts and the sticky parts lay out again.
      const full = await page.evaluate(() => document.documentElement.scrollHeight)
      await page.setViewportSize({ width: s.width, height: Math.max(height, full) })
      await page.waitForTimeout(400)
    }
    await page.screenshot({ path: join(out, s.file) })
    console.log("wrote", s.file)
    await ctx.close()
  }
} finally {
  await browser.close()
  server.close()
}

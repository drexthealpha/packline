// The screens and states the UX checks and the screenshots visit, served by serve.mjs.
// Each state opens a route and may press things to reach it (a dialog, a filled form):
// press: true marks those, so the first-screen word aim applies to screens as they open.

export const SUPPLIER = "SUP-0005" // Prairie Crunch Snacks, the worst on time
export const ITEM = "PART004" // Gingerbread Cookies (10 ct), several lots skipped

async function settle(page) {
  await page.waitForLoadState("networkidle")
  await page.evaluate(() => document.fonts.ready)
  await page.waitForTimeout(150)
}

async function pickPlan(page, qty) {
  await page.getByRole("tab", { name: "Pick plan" }).click()
  await page.getByLabel("Units to pick").fill(qty)
  await page.getByRole("button", { name: "Plan the pick" }).click()
}

export const STATES = [
  { name: "monday", hash: "/" },
  { name: "suppliers", hash: "/suppliers" },
  { name: "supplier-sheet", hash: `/suppliers/${SUPPLIER}`, ready: (p) => p.getByRole("tab", { name: /Orders still to ship/ }).waitFor() },
  {
    name: "call-sheet", press: true,
    hash: "/suppliers/SUP-0002",
    ready: async (p) => {
      await p.getByRole("tab", { name: /Orders still to ship/ }).waitFor()
      await p.getByRole("dialog").getByRole("button", { name: /^Call Golden Oven Bakery/ }).click()
      await p.getByRole("button", { name: "Log the call" }).waitFor()
    },
  },
  {
    name: "call-toast", press: true,
    hash: "/suppliers",
    ready: async (p) => {
      await p.getByRole("button", { name: /^Call Prairie Crunch Snacks/ }).first().click()
      // Every order answered: the call is done, the sheet closes and the message says so.
      await p.getByRole("button", { name: "All others on time" }).click()
      await p.getByRole("button", { name: "Log the call" }).click()
      await p.locator("[data-sonner-toast]").first().waitFor()
      await p.waitForTimeout(500)
    },
  },
  { name: "lots", hash: `/lots/${ITEM}`, ready: (p) => p.getByText(/Skipped: \d/).waitFor() },
  { name: "pick-plan", press: true, hash: `/lots/${ITEM}`, ready: async (p) => (await pickPlan(p, "500"), p.getByText(/^Short /).first().waitFor()) },
  { name: "pick-plan-invalid", press: true, hash: `/lots/${ITEM}`, ready: async (p) => (await pickPlan(p, "12.5 boxes"), p.getByText(/Whole units only/).waitFor()) },
  {
    // A good plan first, then a bad number: the old plan must go.
    name: "pick-plan-then-invalid", press: true,
    hash: `/lots/${ITEM}`,
    ready: async (p) => {
      await pickPlan(p, "500")
      await p.getByText(/^Short /).first().waitFor()
      await p.getByLabel("Units to pick").fill("-5")
      await p.getByRole("button", { name: "Plan the pick" }).click()
      await p.getByText(/Whole units only/).waitFor()
    },
  },
  // The hour-by-hour chart is folded: opened here, so the chart checks still read it.
  { name: "weather", hash: "/weather", ready: async (p) => (await p.getByRole("button", { name: /^Hourly forecast/ }).click(), p.locator(".recharts-area").first().waitFor()) },
  {
    // A handheld meter reading typed in: the form filled, before it is saved.
    name: "reading-form", press: true,
    hash: "/weather",
    ready: async (p) => {
      await p.getByRole("table", { name: "Damp spells" }).waitFor()
      await p.getByText("Type in a meter reading").click()
      const form = p.locator("[data-reading-form]")
      await form.getByRole("combobox", { name: "Zone" }).click()
      await p.getByRole("option", { name: "Candy aisle" }).click()
      await form.getByLabel("Humidity, %").fill("72")
      await form.locator("[data-reading-damp]").waitFor()
    },
  },
  {
    // The reading saved: what was saved is said under the form, never over its fields.
    name: "reading-saved", press: true,
    hash: "/weather",
    ready: async (p) => {
      await p.getByRole("table", { name: "Damp spells" }).waitFor()
      await p.getByText("Type in a meter reading").click()
      const form = p.locator("[data-reading-form]")
      await form.getByRole("combobox", { name: "Zone" }).click()
      await p.getByRole("option", { name: "Candy aisle" }).click()
      await form.getByLabel("Humidity, %").fill("40")
      await form.getByRole("button", { name: "Save the reading" }).click()
      await form.locator("[data-reading-saved]").waitFor()
    },
  },
  { name: "it", hash: "/it", ready: (p) => p.getByText(/Errors by kind/).waitFor() },
  // The warehouse dashboard's phone page (the IRIS BI dashboard opens it on a phone).
  { name: "warehouse", hash: "/warehouse", ready: (p) => p.locator("[data-bi-tiles]").waitFor() },
  {
    // "Check everything": one check per contest task, each a pass or a fail in words.
    name: "it-checked", press: true,
    hash: "/it",
    ready: async (p) => {
      await p.getByRole("button", { name: "Check everything" }).click()
      await p.getByRole("list", { name: "Checks" }).waitFor()
    },
  },
  {
    // The Plan's one control for Monday: Friday's data seen on Mon 14 Dec, read only.
    name: "monday-preview", press: true,
    hash: "/",
    ready: async (p) => {
      await p.locator("[data-monday-preview]").click()
      await p.locator("[data-preview]").first().waitFor()
    },
  },
  {
    // The what-if: Harvest Hollow's delivery due today one day late, and the orders that fail.
    name: "what-if", press: true,
    hash: "/orders",
    ready: async (p) => {
      await p.getByRole("button", { name: /What if a delivery is late/ }).click()
      await p.getByRole("combobox", { name: "Delivery" }).click()
      await p.getByRole("option", { name: /Harvest Hollow Nut Co\. .* orders need it/ }).click()
      await p.getByRole("button", { name: "Show what fails" }).click()
      await p.locator("[data-what-if-result]").waitFor()
    },
  },
  { name: "orders", hash: "/orders" },
  { name: "issues", hash: "/issues", ready: (p) => p.getByText(/^Damp air Tue/).first().waitFor() },
  {
    name: "command-menu", press: true,
    hash: "/",
    ready: async (p) => {
      await p.getByRole("button", { name: /^(Find|Go to)/ }).click()
      await p.getByPlaceholder("Page, supplier or item...").fill("golden")
      await p.waitForTimeout(200)
    },
  },
  {
    name: "settings-sheet", press: true,
    hash: "/",
    ready: async (p) => {
      const btn = p.getByRole("button", { name: "Settings", exact: true })
      if (!(await btn.isVisible()) && !(await p.getByRole("button", { name: "More", exact: true }).isVisible())) await p.getByRole("button", { name: /^Menu/ }).click()
      // Settings sits under the menu's "More".
      if (!(await btn.isVisible())) await p.getByRole("button", { name: "More", exact: true }).click()
      await btn.click()
      await p.getByLabel(/^Air counts as damp from/).waitFor()
      await p.waitForTimeout(600) // the sheet slides in for 500 ms
    },
  },
  { name: "not-found", hash: "/no-such-page" },
]

export async function open(page, base, state) {
  await page.goto(`${base}#${state.hash}`)
  await page.locator("h1").first().waitFor()
  await settle(page)
  if (state.ready) await state.ready(page)
  await settle(page)
}

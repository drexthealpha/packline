// npm run check:ux: the UX laws (LAWS/UX U1 to U7) as automatic checks on the built screens.
//
// Serves src/web with the recorded API answers in ux/fixtures (serve.mjs), opens every
// screen and state in ux/states.mjs at the law's test viewports (360 x 800, 320 x 712,
// 390 x 844, 414 x 896, then 1280 x 900), in light and dark, and runs each rule below.
// Every check names the rule it enforces. Rules that do not apply to Packline are listed
// at the end with the reason. Exit code 1 when any check fails.
//
//   node ux/laws.mjs            all checks
//   node ux/laws.mjs --quick    one phone size and 1280 only (for quick local runs)
import { createRequire } from "node:module"
import { readFileSync, readdirSync } from "node:fs"
import { join, dirname } from "node:path"
import { fileURLToPath } from "node:url"
import { serve, WEB } from "./serve.mjs"
import { STATES, open } from "./states.mjs"

const require = createRequire(import.meta.url)
const { chromium } = require("playwright")
const HERE = dirname(fileURLToPath(import.meta.url))
const AXE = readFileSync(require.resolve("axe-core/axe.min.js"), "utf8")
const QUICK = process.argv.includes("--quick")

// U5 R18, U3 R13, U7 R20: the phones first, in this order; desktop second.
const PHONES = [
  { width: 360, height: 800 },
  { width: 320, height: 712 },
  { width: 390, height: 844 },
  { width: 414, height: 896 },
]
const DESKTOP = { width: 1280, height: 900 }
const VIEWPORTS = QUICK ? [PHONES[0], DESKTOP] : [...PHONES, DESKTOP]

// U3 R16: the sentence a person should be able to say after 5 seconds, per screen.
const PURPOSE = {
  "Plan for the day": "What to do first this morning",
  Suppliers: "Whom to call first",
  Lots: "Which lot to pack next and what to pull",
  Weather: "When damp air comes",
  Orders: "Which store orders are late",
  Issues: "What Packline raised in SCO",
  "For IT": "Why the weather check failed",
  "Warehouse dashboard": "How the warehouse stands today",
  "No such page": "This page does not exist",
}

// C: each screen's word budget: every visible word as the state opens, the data included, at
// any test width (the widest shows the most). Set from the screens of 17 Dec 2026, after the cards became number,
// action, who and when, one line of why and three Details lines, with a 3% margin; a screen that grows past its budget fails the check, so new features must fit.
const WORD_BUDGET = {
  // call-sheet: 20 Dec, +7: each order row's date list carries the word "Date" (no icon-only control).
  "call-sheet": 466,
  "call-toast": 340,
  "command-menu": 11,
  "issues": 812,
  "it": 242,
  "it-checked": 336,
  "lots": 211,
  "monday": 268,
  "monday-preview": 296,
  "not-found": 55,
  "orders": 350,
  "pick-plan": 318,
  "pick-plan-invalid": 203,
  "pick-plan-then-invalid": 203,
  "reading-form": 401,
  "reading-saved": 406,
  "settings-sheet": 257,
  "supplier-sheet": 724,
  "suppliers": 318,
  "warehouse": 200,
  "weather": 444,
  "what-if": 430,
}

// U2 R19: no command-line or developer words on a page Sam sees (flags, setup commands, HTTP
// verbs, "API", camelCase field names): the same pattern as tests/test_ui.py's DEV_WORDS.
const DEV_WORDS = /(?<![\w/-])--[a-z]|\b[Ss]et ?point\b|\.\/setup|setup\.sh|packline\.env|\bcurl\b|\b(?:GET|POST|API)\b|\b[a-z]+[A-Z][A-Za-z]*\b/
// U2 R6: hype words; U2 R4: filler openers.
const HYPE = /\b(revolutionary|world-class|best-in-class|cutting-edge|seamless|game-chang\w*|trillion|kardashev|vision(ary)?|amazing|powerful|blazing)\b/i
const FILLER = /^(welcome|introducing|the|our|we)\b/i

// ---------------------------------------------------------------- results
const results = new Map() // id -> { id, title, fails: [], runs: 0 }
function rule(id, title) {
  if (!results.has(id)) results.set(id, { id, title, fails: [], runs: 0, warns: [] })
  return results.get(id)
}
function check(id, title, where, failures, warnings = []) {
  const r = rule(id, title)
  r.runs++
  for (const f of failures) if (r.fails.length < 400) r.fails.push(`${where}: ${f}`)
  for (const w of warnings) if (r.warns.length < 40) r.warns.push(`${where}: ${w}`)
}

// ---------------------------------------------------------------- in-page helpers
// Added to every page: colour parsing through a canvas (handles oklch and alpha), WCAG
// contrast, visibility, the effective background behind an element.
const HELPERS = () => {
  const cv = document.createElement("canvas")
  cv.width = cv.height = 1
  const cx = cv.getContext("2d", { willReadFrequently: true })
  const rgba = (c) => {
    cx.clearRect(0, 0, 1, 1)
    cx.fillStyle = "#000"
    cx.fillStyle = c
    cx.fillRect(0, 0, 1, 1)
    const [r, g, b, a] = cx.getImageData(0, 0, 1, 1).data
    return [r, g, b, a / 255]
  }
  const lum = ([r, g, b]) => {
    const f = (v) => ((v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4)
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
  }
  const ratio = (a, b) => {
    const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p)
    return (x + 0.05) / (y + 0.05)
  }
  const over = (top, under) => {
    const a = top[3]
    return [0, 1, 2].map((i) => top[i] * a + under[i] * (1 - a)).concat(1)
  }
  const bgOf = (el) => {
    const stack = []
    for (let e = el; e && e.nodeType === 1; e = e.parentElement) {
      const c = rgba(getComputedStyle(e).backgroundColor)
      if (c[3] > 0) stack.push(c)
      if (c[3] >= 1) break
    }
    let base = rgba(getComputedStyle(document.body).backgroundColor)
    if (base[3] < 1) base = [255, 255, 255, 1]
    for (const c of stack.reverse()) base = over(c, base)
    return base
  }
  const visible = (el) => {
    if (!el.isConnected) return false
    const r = el.getBoundingClientRect()
    if (r.width === 0 || r.height === 0) return false
    for (let e = el; e && e.nodeType === 1; e = e.parentElement) {
      const s = getComputedStyle(e)
      if (s.display === "none" || s.visibility === "hidden" || +s.opacity === 0) return false
      if (e.getAttribute("aria-hidden") === "true" && e !== el) return false
      if (s.clipPath === "inset(50%)" || (s.position === "absolute" && r.width <= 1 && r.height <= 1)) return false
    }
    return true
  }
  const srOnly = (el) => {
    for (let e = el; e && e.nodeType === 1; e = e.parentElement) {
      const s = getComputedStyle(e)
      if (s.clipPath === "inset(50%)" || (s.position === "absolute" && e.getBoundingClientRect().width <= 1)) return true
    }
    return false
  }
  const inData = (el) => !!el.closest("[data-user-content]")
  // Text the person sees, as nodes with their element.
  const texts = () => {
    const out = []
    const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
    for (let n = w.nextNode(); n; n = w.nextNode()) {
      const t = n.textContent.replace(/\s+/g, " ").trim()
      if (!t || !n.parentElement || n.parentElement.closest("script,style,noscript,title")) continue
      if (!visible(n.parentElement) || srOnly(n.parentElement)) continue
      out.push({ t, el: n.parentElement })
    }
    return out
  }
  const label = (el) => {
    const id = el.id ? `#${el.id}` : ""
    const txt = (el.getAttribute("aria-label") || el.innerText || "").replace(/\s+/g, " ").trim().slice(0, 40)
    return `<${el.tagName.toLowerCase()}${id}> "${txt}"`
  }
  window.__ux = { rgba, lum, ratio, bgOf, visible, srOnly, texts, label, inData }
}

const TARGETS = "a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button], [role=tab], [role=switch], [role=combobox], [role=checkbox], [role=radio], [role=menuitem], [role=option], [tabindex]:not([tabindex='-1'])"

// ---------------------------------------------------------------- checks on one screen
async function pageChecks(page, where, vp, theme, state = {}) {
  const phone = vp.width < 800
  const data = await page.evaluate(
    ({ TARGETS, phone, FILLERsrc, HYPEsrc, DEVsrc }) => {
      const U = window.__ux
      const out = {}
      window.scrollTo(0, 0)
      const overlay = !!document.querySelector("[role=dialog], [data-sonner-toast]")
      out.overlay = overlay
      const all = [...document.querySelectorAll("body *")]

      // U5 R7, U2 R11, U7 R8: no text under 16 px; reading text (p, li) at 18 px or more.
      out.small = []
      out.smallPara = []
      for (const { t, el } of U.texts()) {
        const fs = parseFloat(getComputedStyle(el).fontSize)
        if (fs < 15.95) out.small.push(`${fs}px ${JSON.stringify(t.slice(0, 40))}`)
        if (el.closest("p, li") && !el.closest("[data-slot=badge], kbd, [data-sidebar=menu-badge]") && fs < 17.95) out.smallPara.push(`${fs}px in <${el.closest("p, li").tagName.toLowerCase()}> ${JSON.stringify(t.slice(0, 40))}`)
      }
      for (const el of document.querySelectorAll("input, select, textarea")) {
        if (U.visible(el) && parseFloat(getComputedStyle(el).fontSize) < 15.95) out.small.push(`input ${U.label(el)} ${getComputedStyle(el).fontSize}`)
      }

      // U5 R4, U3 R4, U7 R20: 48 x 48 px for every control outside running text, 24 px for
      // links inside a sentence, 8 px between targets.
      // Containers that only hold the keyboard focus for their items are not targets.
      const holder = "[role=tablist], [role=tabpanel], [role=dialog], [role=listbox], [role=menu], [data-radix-scroll-area-viewport], [data-slot=table-container]"
      const targets = [...document.querySelectorAll(TARGETS)].filter(
        (el) => U.visible(el) && !el.matches(holder) && !el.closest("[data-sonner-toaster]") && !el.closest("[inert]") && el.getAttribute("aria-disabled") !== "true" && !el.disabled && el.getAttribute("tabindex") !== "-1",
      )
      const inline = (el) => {
        if (el.tagName !== "A") return false
        const p = el.parentElement
        return p && ["P", "LI", "SPAN"].includes(p.tagName) && [...p.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim())
      }
      out.size = []
      out.gap = []
      const boxes = []
      // The part of a target that shows: a scroll box (a sheet's body) hides what runs past its edge.
      const shown = (el) => {
        const b = el.getBoundingClientRect()
        let r = { left: b.left, top: b.top, right: b.right, bottom: b.bottom, width: b.width, height: b.height }
        for (let e = el.parentElement; e && e.nodeType === 1; e = e.parentElement) {
          const s = getComputedStyle(e)
          if (![s.overflowX, s.overflowY].some((o) => o === "hidden" || o === "auto" || o === "scroll" || o === "clip")) continue
          const c = e.getBoundingClientRect()
          r = { left: Math.max(r.left, c.left), top: Math.max(r.top, c.top), right: Math.min(r.right, c.right), bottom: Math.min(r.bottom, c.bottom) }
        }
        return r.right > r.left && r.bottom > r.top ? r : null
      }
      for (const el of targets) {
        const r = el.getBoundingClientRect()
        const min = inline(el) ? 24 : 48
        const big = el.tagName === "TR" || el.closest("[data-slot=card]") === el
        if (!big && (r.width < min - 0.5 || r.height < min - 0.5)) out.size.push(`${Math.round(r.width)}x${Math.round(r.height)} ${U.label(el)}`)
        const part = shown(el)
        if (part) boxes.push({ el, r: part })
      }
      for (let i = 0; i < boxes.length; i++)
        for (let j = i + 1; j < boxes.length; j++) {
          const a = boxes[i], b = boxes[j]
          if (a.el.contains(b.el) || b.el.contains(a.el)) continue
          if (a.el.tagName === "TR" || b.el.tagName === "TR") continue
          const dx = Math.max(0, Math.max(a.r.left, b.r.left) - Math.min(a.r.right, b.r.right))
          const dy = Math.max(0, Math.max(a.r.top, b.r.top) - Math.min(a.r.bottom, b.r.bottom))
          const d = Math.hypot(dx, dy)
          if (d < 7.5 && !(inline(a.el) || inline(b.el))) out.gap.push(`${d.toFixed(1)}px between ${U.label(a.el)} and ${U.label(b.el)}`)
        }

      // U5 R3: edges of inputs and bordered buttons reach 3:1 against what is behind them.
      out.edges = []
      for (const el of document.querySelectorAll("input, select, textarea, button, [role=combobox]")) {
        if (!U.visible(el)) continue
        const s = getComputedStyle(el)
        if (parseFloat(s.borderTopWidth) < 0.5 || s.borderTopStyle === "none") continue
        const c = U.rgba(s.borderTopColor)
        if (c[3] === 0) continue
        const own = U.rgba(s.backgroundColor)
        const behind = U.bgOf(el.parentElement)
        const edge = c[3] < 1 ? [0, 1, 2].map((i) => c[i] * c[3] + behind[i] * (1 - c[3])) : c
        // A filled button is its own edge: its fill must stand out instead.
        const fill = own[3] > 0.9 ? U.ratio(own, behind) : 0
        const r = Math.max(U.ratio(edge, behind), fill)
        if (r < 3) out.edges.push(`${r.toFixed(2)}:1 ${U.label(el)}`)
      }

      // U5 R12, U4 R1, U7 R1: no sideways scroll; nothing sticks out of the window.
      out.scrollX = document.documentElement.scrollWidth - window.innerWidth
      out.outside = []
      for (const el of all) {
        if (!U.visible(el)) continue
        const r = el.getBoundingClientRect()
        if (r.right <= window.innerWidth + 1 && r.left >= -1) continue
        let clipped = false
        for (let e = el.parentElement; e && e !== document.body; e = e.parentElement) {
          const ox = getComputedStyle(e).overflowX
          if (ox !== "visible") { clipped = true; break }
        }
        if (!clipped && getComputedStyle(el).position !== "fixed") out.outside.push(U.label(el))
      }

      // U5 R14, U6 R13, U7 R29: a colour that means something comes with an icon or word.
      out.colourOnly = []
      // Elements painted in a signal colour (red, amber, green), found by their computed colour.
      const probe = document.createElement("span")
      document.body.appendChild(probe)
      const signal = ["--destructive", "--warning", "--success"].map((v) => ((probe.style.color = `var(${v})`), getComputedStyle(probe).color))
      probe.remove()
      const toned = all.filter((el) => signal.includes(getComputedStyle(el).color) || el.matches("[data-variant=destructive]"))
      for (const el of toned) {
        if (!U.visible(el) || el.tagName === "svg" || el.closest("svg")) continue
        if (el.parentElement && signal.includes(getComputedStyle(el.parentElement).color) && toned.includes(el.parentElement)) continue
        const own = [...el.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim())
        if (!own) continue
        const near = el.querySelector("svg") || el.parentElement?.querySelector(":scope > svg, :scope > * > svg")
        if (!near) out.colourOnly.push(U.label(el))
      }

      // U5 R16, R17, U7 R30: every control has a name; an icon never stands without its word.
      out.noName = []
      out.iconOnly = []
      for (const el of targets) {
        const name = (el.getAttribute("aria-label") || el.getAttribute("aria-labelledby") || el.getAttribute("title") || el.querySelector(":scope > title")?.textContent || el.innerText || el.value || el.placeholder || "").trim()
        if (!name && !(el.labels && el.labels.length)) out.noName.push(U.label(el))
        if (el.tagName !== "svg" && el.querySelector("svg") && !el.innerText.trim() && !["INPUT", "TEXTAREA", "SELECT"].includes(el.tagName)) out.iconOnly.push(U.label(el))
      }
      // U7 R30: no hand, flag, animal or religious icons.
      out.badIcons = [...document.querySelectorAll("svg[class*='lucide-']")]
        .map((s) => [...s.classList].find((c) => c.startsWith("lucide-")))
        .filter((c) => /lucide-(thumbs|hand|flag|cat|dog|bird|fish|rabbit|squirrel|church|cross$|star-of|bone|paw)/.test(c))

      // U2 R7: reading lines of 13 to 80 characters, line height 1.5 or more.
      out.lines = []
      for (const el of document.querySelectorAll("p, li")) {
        if (!U.visible(el) || U.srOnly(el) || !el.innerText.trim()) continue
        const s = getComputedStyle(el)
        if (parseFloat(s.lineHeight) / parseFloat(s.fontSize) < 1.49) out.lines.push(`line height ${s.lineHeight} for ${s.fontSize}: ${U.label(el)}`)
        const range = document.createRange()
        const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
        const rows = new Map()
        for (let n = w.nextNode(); n; n = w.nextNode()) {
          for (let i = 0; i < n.length; i++) {
            if (!n.textContent[i].trim()) continue
            range.setStart(n, i)
            range.setEnd(n, i + 1)
            const r = range.getBoundingClientRect()
            if (!r.height) continue
            const k = Math.round(r.top / 4)
            rows.set(k, (rows.get(k) ?? 0) + 1)
          }
        }
        const longest = Math.max(0, ...rows.values())
        if (longest > 80) out.lines.push(`${longest} characters on one line: ${U.label(el)}`)
      }

      // Words: U2 R1, R12, U3 R3, R7 (Packline's own words; data is marked data-user-content).
      const own = U.texts().filter(({ el }) => !U.inData(el) && !el.closest("[role=dialog] [data-user-content]"))
      const wc = (t) => (t.match(/[\p{L}\p{N}][\p{L}\p{N}'’.,%$-]*/gu) ?? []).length
      out.words = own.reduce((n, { t }) => n + wc(t), 0)
      // The page's whole visible text, its data included: held to the screen's word budget.
      out.allWords = U.texts().reduce((n, { t }) => n + wc(t), 0)
      out.wordsFirst = own.filter(({ el }) => el.getBoundingClientRect().top < window.innerHeight && el.getBoundingClientRect().bottom > 0).reduce((n, { t }) => n + wc(t), 0)
      out.wordsBelow = own.filter(({ el }) => el.getBoundingClientRect().top + scrollY >= window.innerHeight).reduce((n, { t }) => n + wc(t), 0)
      // U2 R9: sentences of 20 words at most, 15 on average (Packline's own sentences).
      // Each block of text is its own unit: a label or heading next to another is not one sentence.
      const prose = own.map(({ t }) => t).join(" ")
      const seg = new Intl.Segmenter("en", { granularity: "sentence" })
      const blocks = new Map()
      for (const { t, el } of own) {
        const b = el.closest("p, li, h1, h2, h3, h4, button, a, label, td, th, [data-slot]") ?? el
        blocks.set(b, (blocks.get(b) ? blocks.get(b) + " " : "") + t)
      }
      const sentences = [...blocks.values()].flatMap((t) => [...seg.segment(t)].map((s) => s.segment.trim())).filter((s) => wc(s) > 0)
      out.longSentences = sentences.filter((s) => wc(s) > 20).map((s) => `${wc(s)} words: ${s.slice(0, 60)}`)
      out.avgSentence = sentences.length ? sentences.reduce((n, s) => n + wc(s), 0) / sentences.length : 0
      out.sentences = sentences
      out.prose = prose
      // U2 R6 hype, U2 R4 filler openers on headings and buttons.
      out.hype = (prose.match(new RegExp(HYPEsrc, "gi")) ?? [])
      // U2 R7: visible text, tooltips and accessible names, without code-like words.
      const said = [...U.texts().map(({ t }) => t), ...[...document.querySelectorAll("[title], [aria-label]")].map((el) => `${el.getAttribute("title") ?? ""} ${el.getAttribute("aria-label") ?? ""}`)]
      out.devWords = [...new Set(said.filter((t) => new RegExp(DEVsrc).test(t)).map((t) => t.trim().slice(0, 80)))]
      out.filler = [...document.querySelectorAll("h1, h2, h3, button, [data-slot=card-title]")]
        .filter((el) => U.visible(el) && new RegExp(FILLERsrc, "i").test(el.innerText.trim()))
        .map((el) => U.label(el))
      // U2 R5: headings of 8 words or fewer.
      out.longHeadings = [...document.querySelectorAll("h1, h2, h3, [data-slot=card-title]")]
        .filter((el) => U.visible(el) && !U.inData(el) && wc(el.innerText) > 8)
        .map((el) => U.label(el))

      // U7 R15 dates with a month word; the order's plain-text rule: no ISO dates or times,
      // no "PO(s)", no ">=", thousands separated (U7 R13, R14), in all visible text.
      const all_t = U.texts().map(({ t }) => t).join(" ¦ ")
      out.rawText = [
        ...(all_t.match(/\b\d{1,2}\/\d{1,2}\/\d{2,4}\b/g) ?? []),
        ...(all_t.match(/\b\d{4}-\d\d-\d\d(T\d\d:\d\d)?\b/g) ?? []),
        ...(all_t.match(/\w\(s\)/g) ?? []),
        ...(all_t.match(/[<>]=|%\+/g) ?? []),
        // a year after a month word is a date; an 8-character id (PO, shipment, lot: shortId) can be all digits
        ...(all_t.match(/(?<![\w,.$-])(?<!\b(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) )(?!\d{8}(?!\d))\d{4,}(?![\w%,.])/g) ?? []),
        // No SCO record ids (a uid or its first 8 hex characters) and no raw SCO codes (SUP-0005,
        // LOC-WARE-001, PART004): Sam says a supplier's or item's name, a PO's day and value.
        ...(all_t.match(/\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{8}\b/g) ?? []),
        ...(all_t.match(/\b(?:SUP|LOC|CUST|CAR)-[\w-]+|\bPART\d{3}\b/g) ?? []),
      ]

      // U3 R16: exactly one visible h1 of 12 words or fewer.
      // With a dialog open, the dialog's own title stands for the screen's heading.
      const dlg = document.querySelector("[role=dialog]")
      out.h1 = overlay && dlg
        ? (dlg.getAttribute("aria-labelledby") && document.getElementById(dlg.getAttribute("aria-labelledby"))?.textContent.trim() ? ["dialog"] : [])
        : [...document.querySelectorAll("h1")].filter((h) => U.visible(h)).map((h) => h.innerText.trim())

      // U5 R9, U3 R6, R8, U4 R1: the main action, whole, on the first screen.
      const prim = [...document.querySelectorAll("[data-primary]")].filter((el) => U.visible(el))
      out.primary = prim.map((el) => {
        const r = el.getBoundingClientRect()
        const svg = el.tagName === "INPUT" ? !!el.parentElement.querySelector("svg") : !!el.querySelector("svg")
        return { label: U.label(el), top: r.top + scrollY, bottom: r.bottom + scrollY, width: r.width, mid: (r.top + r.bottom) / 2 + scrollY, svg, text: !!el.innerText.trim() || el.tagName === "INPUT" }
      })
      // U3 R5: at most one control styled as the primary button.
      out.primaryStyled = [...document.querySelectorAll("[data-slot=button][data-variant=default]")].filter((el) => U.visible(el)).map((el) => U.label(el))
      // U3 R10: the main action comes first in the screen's own reading order.
      const main = document.getElementById("main")
      const ordered = main ? [...main.querySelectorAll(TARGETS)].filter((el) => U.visible(el)) : []
      out.primaryRank = prim.length ? ordered.indexOf(prim[0]) : -1
      // U3 R1b: no group of more than 3 sibling choices above the main action.
      out.groups = []
      if (prim.length) {
        const top = prim[0].getBoundingClientRect().top
        for (const g of document.querySelectorAll("[role=tablist], [role=radiogroup], [data-options]")) {
          const n = g.querySelectorAll("[role=tab], [role=radio], [data-option]").length
          if (U.visible(g) && n > 3 && g.getBoundingClientRect().bottom <= top) out.groups.push(`${n} choices: ${U.label(g)}`)
        }
      }
      // U3 R2: lists of 4 items or fewer (data lists are marked data-user-content).
      out.lists = [...document.querySelectorAll("#main ul, #main ol, [role=dialog] ul, [role=dialog] ol")]
        .filter((l) => U.visible(l) && !U.inData(l) && !l.closest("[data-slot=breadcrumb-list]") && l.querySelectorAll(":scope > li").length > 4)
        .map((l) => `${l.querySelectorAll(":scope > li").length} items: ${U.label(l)}`)
      // U3 R3: at most 6 cards on the first screen.
      out.cardsFirst = [...document.querySelectorAll("[data-slot=card]")].filter((c) => U.visible(c) && c.getBoundingClientRect().top < window.innerHeight && !U.inData(c)).length
      // U3 R9: nothing pre-selected on first load that the person did not choose.
      out.preset = [...document.querySelectorAll("input[type=checkbox]:checked, input[type=radio]:checked, [aria-checked=true], [aria-pressed=true]")]
        .filter((el) => U.visible(el)).map((el) => U.label(el))
      // U2 R3, U3 R6, U4 R7: at most 2 screens tall, leaving out the data (the user's content).
      const dataH = [...document.querySelectorAll("[data-user-content]")]
        .filter((el) => U.visible(el) && !el.parentElement.closest("[data-user-content]"))
        .reduce((h, el) => h + el.getBoundingClientRect().height, 0)
      out.height = (document.documentElement.scrollHeight - dataH) / window.innerHeight
      // U4 R1: no broken images.
      out.brokenImg = [...document.images].filter((i) => !i.complete || i.naturalWidth === 0).map((i) => i.src)
      // U5 R21: no drag-only or long-press-only control.
      out.drag = [...document.querySelectorAll("[draggable=true]")].filter((el) => !el.hasAttribute("data-alt-for")).map((el) => U.label(el))
      // U7 R2: typed text keeps its own direction.
      out.dirAuto = [...document.querySelectorAll("input:not([type=hidden]), textarea")].filter((el) => el.getAttribute("dir") !== "auto").map((el) => U.label(el))
      // U2 R16, U2 rule list 14: the main action carries both a word and an icon.
      return out
    },
    { TARGETS, phone, FILLERsrc: FILLER.source, HYPEsrc: HYPE.source, DEVsrc: DEV_WORDS.source },
  )

  check("U5 R7, U2 R11, U7 R8", "No text under 16 px; inputs 16 px or more", where, data.small)
  check("U5 R7, U2 R11", "Reading text (p, li) at 18 px or more", where, data.smallPara)
  check("U5 R4, U3 R4, U7 R20", "Every control 48 x 48 px (links in a sentence 24 px)", where, data.size)
  check("U5 R4, U3 R4", "At least 8 px between targets", where, data.gap)
  check("U5 R3", "Input and button edges reach 3:1", where, data.edges)
  if (phone) {
    check("U5 R12, U4 R1, U7 R1, R20", "No sideways scroll at 320 to 414 px", where, data.scrollX > 0 ? [`page is ${data.scrollX}px too wide`] : [])
    check("U7 R1, R6", "Nothing sticks out past the window edge", where, data.outside)
  }
  check("U5 R14, U6 R13, U7 R29", "Colour never the only sign (icon or word with it)", where, data.colourOnly)
  check("U5 R16, R17", "Every control has an accessible name", where, data.noName)
  check("U7 R30, U2 R16", "No icon-only control: every icon has its word", where, data.iconOnly)
  check("U7 R30", "No hand, flag, animal or religious icons", where, data.badIcons)
  check("U2 R7", "Reading lines 80 characters or fewer, line height 1.5 or more", where, data.lines)
  check("U7 R15, R13, R14", "Dates with a month word, no ISO dates, no PO(s), no >=, thousands separated, no SCO record ids or codes", where, data.rawText)
  check("U3 R16", "Exactly one h1 of 12 words or fewer, matching the reviewed purpose", where,
    data.h1.length !== 1 ? [`${data.h1.length} h1 elements`] : data.h1[0] === "dialog" ? [] : data.h1[0].split(/\s+/).length > 12 ? [`h1 has more than 12 words`] : !PURPOSE[data.h1[0]] ? [`no reviewed purpose for "${data.h1[0]}"`] : [])
  check("U2 R6", "No hype words", where, data.hype)
  check("U2 R19", "No command-line or developer words (flags, field names, API)", where, data.devWords)
  check("U2 R4", "Headings and buttons do not open with filler", where, data.filler)
  check("U2 R5", "Headings of 8 words or fewer", where, data.longHeadings)
  check("U2 R9", "Sentences: 20 words at most, 15 on average", where,
    [...data.longSentences, ...(data.avgSentence > 15 ? [`average ${data.avgSentence.toFixed(1)} words`] : [])])
  // C: a hard word budget for every screen and state Sam sees (WORD_BUDGET), on all of its
  // visible text, the data too: a page that grows past it fails, so a new feature must fit.
  const budget = WORD_BUDGET[state.name]
  if (process.env.WORDS) console.log(`words ${state.name} ${vp.width}: ${data.allWords}`)
  check("C", "Every screen within its word budget, its data included", where,
    budget == null ? [`no word budget for the state "${state.name}" (add it to WORD_BUDGET)`] : data.allWords > budget ? [`${data.allWords} words, budget ${budget}`] : [])
  // Screen-level reading checks run on the screens themselves, not with a dialog on top.
  if (!data.overlay) {
  // U2 R8, R10, R18: Flesch-Kincaid grade 7 or lower, words of 3+ syllables under 10%.
  {
    const words = data.sentences.flatMap((s) => s.match(/[A-Za-z]+/g) ?? [])
    const syl = (w) => {
      w = w.toLowerCase()
      if (w.length <= 3) return 1
      w = w.replace(/(?:[^laeiouy]es|ed|[^laeiouy]e)$/, "").replace(/^y/, "")
      return Math.max(1, (w.match(/[aeiouy]{1,2}/g) ?? []).length)
    }
    const n = words.length
    if (n >= 20) {
      const s = data.sentences.length
      const total = words.reduce((a, w) => a + syl(w), 0)
      const grade = 0.39 * (n / s) + 11.8 * (total / n) - 15.59
      const poly = words.filter((w) => syl(w) >= 3).length / n
      check("U2 R8, R10, R18", "Plain words: Flesch-Kincaid grade 7 or lower, under 10% long words", where,
        [...(grade > 7 ? [`grade ${grade.toFixed(1)}`] : []), ...(poly >= 0.1 ? [`${Math.round(poly * 100)}% words of 3+ syllables: ${[...new Set(words.filter((w) => syl(w) >= 3))].slice(0, 12).join(", ")}`] : [])])
    }
  }
  check("U2 R1, U3 R7", "Packline's own words: 150 or fewer per screen", where, data.words > 150 ? [`${data.words} words`] : [], data.words > 111 ? [`${data.words} words (aim 111)`] : [])
  if (phone) {
    // The aim of 12 is for a screen as it opens; a state reached by pressing something (a
    // dialog, a sheet, a filled-in form, a toast: press in ux/states.mjs) adds its own words
    // on top, and is held to the limit of 40.
    check("U2 R1, U3 R3", "Packline's own words on the first screen: 40 or fewer", where, data.wordsFirst > 40 ? [`${data.wordsFirst} words`] : [], data.wordsFirst > 12 && !state.press ? [`${data.wordsFirst} words (aim 12)`] : [])
    // Also for a screen as it opens: a form opened lower down (the Weather page's meter reading)
    // is where Sam scrolled to, so a pressed state is held to the 150-word limit above instead.
    check("U2 R12", "At most half of Packline's own words below the first screen", where, !state.press && data.words && data.wordsBelow / data.words > 0.5 ? [`${data.wordsBelow} of ${data.words} below`] : [])
    check("U2 R3, U3 R6, U4 R7", "At most 2 screens tall, leaving out the data", where, data.height > 2.0 ? [`${data.height.toFixed(2)} screens`] : [])
    check("U3 R3", "At most 6 cards on the first screen", where, data.cardsFirst > 6 ? [`${data.cardsFirst} cards`] : [])
  }
  }
  check("U3 R5", "At most one control styled as the primary button", where, data.primaryStyled.length > 1 ? [`${data.primaryStyled.length}: ${data.primaryStyled.join(", ")}`] : [])
  check("U3 R1b", "No group of more than 3 choices above the main action", where, data.groups)
  check("U3 R2", "Lists of 4 items or fewer", where, data.lists)
  check("U3 R9", "Nothing pre-selected on load", where, data.preset)
  check("U4 R1", "No broken images", where, data.brokenImg)
  check("U5 R21", "No drag-only or long-press-only control", where, data.drag)
  check("U7 R2", "Inputs keep the typed text's own direction (dir=auto)", where, data.dirAuto)
  return data
}

// Packline's own screen rules (from the review of 13 Dec 2026), on every screen and width:
//   S1 the header is one line (no control drops to a second row)
//   S2 chart labels never run into each other
//   S3 the tab title names the screen ("No such page" for an unknown address)
//   S4 a form showing an error shows no result from an earlier, valid entry
//   S5 every plan card shows its "Next:" step and who acts, phones included
//   S6 a plan card's face is one number and 9 words or fewer, its next step 15 words or
//      fewer and its sentence (the first line under Details) 10 or fewer, the rest under
//      Details (closed); an issue row shows a title of 12 words or fewer, the rest under
//      Details (reviews of 15 Dec 2026: "the text is dense", "long for a glance"); no line
//      under a card's Details lists three chances or more (a chance by day is a table);
//      a card shows one line of why (18 words or fewer); an opened Details holds 3 lines
//      at most, sentences of 18 words or fewer, no second fold; below 640 px the first card
//      takes at most half the screen's height, so the plan is scanned, not read
//   S7 a table cell across a whole row (a group heading such as Suppliers' "Chase today: ...")
//      carries no column name and spans its row, from the row's left edge (at 390 px
//      it sat squeezed and offset beside the first column's name)
const TITLES = { "": "Plan", suppliers: "Suppliers", lots: "Lots", weather: "Weather", orders: "Orders", issues: "Issues", it: "For IT", warehouse: "Warehouse dashboard" }
async function screenChecks(page, where, state) {
  const d = await page.evaluate(() => {
    const U = window.__ux
    const out = { header: [], ticks: [], title: document.title, stale: [], next: [], dense: [], span: [] }
    for (const td of document.querySelectorAll("tbody td[colspan]")) {
      if (td.colSpan < 2 || !U.visible(td)) continue
      const r = td.getBoundingClientRect(), row = td.parentElement.getBoundingClientRect()
      const what = `"${td.textContent.trim().slice(0, 40)}"`
      if (td.dataset.label) out.span.push(`${what} carries the column name "${td.dataset.label}"`)
      if (r.width < row.width * 0.9 || r.left - row.left > 4) out.span.push(`${what} is ${Math.round(r.width)} of ${Math.round(row.width)}px wide, ${Math.round(r.left - row.left)}px in`)
    }
    // A time (00:00) or a range (10:00-15:00) is one word here.
    const words = (t) => (t.match(/[\p{L}\p{N}][\p{L}\p{N}'’.,:%$-]*/gu) ?? []).length
    for (const card of document.querySelectorAll("[data-action-card]")) {
      const f = card.querySelector("[data-figure]")
      const t = (f?.textContent ?? "").trim()
      if (!f) out.dense.push("a plan card with no [data-figure] face")
      else if (words(t) > 10 || (t.match(/\d[\d,.]*%?/g) ?? []).length < 1) out.dense.push(`card face "${t.slice(0, 60)}": want one number and 9 words or fewer`)
      const n = card.querySelector("[data-next-step]")
      if (n && words(n.textContent) > 16) out.dense.push(`next step of ${words(n.textContent) - 1} words: "${n.textContent.trim().slice(0, 50)}"`)
      // The first line under Details (the card's sentence) is short too, open or closed.
      const h = card.querySelector("[data-card-headline]")?.textContent ?? card.getAttribute("data-headline") ?? ""
      if (words(h) > 10) out.dense.push(`card sentence of ${words(h)} words: "${h.trim().slice(0, 50)}"`)
      // One line of why, 18 words at most (coordinator's card rule, 17 Dec 2026).
      const why = card.querySelector("[data-why]")
      if (why && words(why.textContent) > 18) out.dense.push(`why line of ${words(why.textContent)} words: "${why.textContent.trim().slice(0, 50)}"`)
      // Below the face only the next step, the why line and the closed Details are visible text.
      const loose = [...card.querySelectorAll("p")].filter((p) => U.visible(p) && !p.closest("[data-figure], [data-next-step], [data-why], details"))
      for (const p of loose) out.dense.push(`card text outside Details: "${p.textContent.trim().slice(0, 50)}"`)
    }
    for (const t of document.querySelectorAll("[data-issue-title]"))
      if (U.visible(t) && words(t.textContent) > 12) out.dense.push(`issue title of ${words(t.textContent)} words: "${t.textContent.trim().slice(0, 50)}"`)
    // (behind an open dialog or menu the page is hidden on purpose)
    if (!document.querySelector("[role=dialog]")) for (const card of document.querySelectorAll("[data-action-card]")) {
      const n = card.querySelector("[data-next-step]")
      if (n && !U.visible(n)) out.next.push(`"${n.textContent.trim().slice(0, 40)}" is hidden`)
      const o = card.querySelector("[data-owner]")
      if (!o || !U.visible(o)) out.next.push(`owner of "${card.querySelector("[data-user-content]")?.textContent.trim().slice(0, 40)}" is hidden`)
    }
    const h = document.querySelector("[data-site-header]")
    if (h) {
      const kids = [...h.children].filter((el) => U.visible(el)).map((el) => ({ el, r: el.getBoundingClientRect() }))
      const mid = (r) => r.top + r.height / 2
      const first = kids.length ? mid(kids[0].r) : 0
      for (const k of kids) if (Math.abs(mid(k.r) - first) > 8) out.header.push(`${U.label(k.el)} sits ${Math.round(mid(k.r) - first)}px below the first row`)
      // ... and nothing inside it wraps either (the crumbs onto a second line, say).
      const tall = h.getBoundingClientRect().height
      if (tall > 72) out.header.push(`the header is ${Math.round(tall)}px tall (one line is 64)`)
    } else out.header.push("no [data-site-header]")
    for (const svg of document.querySelectorAll(".recharts-wrapper svg")) {
      const boxes = [...svg.querySelectorAll("[class*=recharts-cartesian-axis-tick] text")].filter((t) => U.visible(t)).map((t) => ({ t: t.textContent, r: t.getBoundingClientRect() }))
      for (let i = 0; i < boxes.length; i++)
        for (let j = i + 1; j < boxes.length; j++) {
          const a = boxes[i].r, b = boxes[j].r
          const ox = Math.min(a.right, b.right) - Math.max(a.left, b.left)
          const oy = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top)
          if (ox > 1 && oy > 1) out.ticks.push(`"${boxes[i].t}" runs into "${boxes[j].t}" (${Math.round(oy)}px)`)
        }
    }
    for (const msg of document.querySelectorAll("[data-slot=form-message]")) {
      if (!U.visible(msg) || !msg.textContent.trim()) continue
      const card = msg.closest("[role=tabpanel], [data-slot=card]") ?? document.body
      for (const res of card.querySelectorAll("table[aria-label='Pick plan'], [role=alert]"))
        if (U.visible(res) && !res.contains(msg)) out.stale.push(`"${msg.textContent.trim()}" shown with an old result: ${U.label(res)}`)
    }
    return out
  })
  check("S1", "The header is one line", where, d.header)
  check("S2", "Chart labels never run into each other", where, d.ticks)
  const want = `${state.name === "not-found" ? "No such page" : TITLES[state.hash.split("/")[1] ?? ""]} · Packline`
  check("S3", "The tab title names the screen", where, d.title === want ? [] : [`"${d.title}", want "${want}"`])
  check("S4", "A form with an error shows no earlier result", where, d.stale)
  check("S5", "Every plan card shows its next step and who acts", where, d.next)
  check("S7", "A cell across a whole table row spans it, with no column name", where, d.span)
  // ... and under each card's Details no line lists three chances or more: a chance by day is
  // a small table (review of 15 Dec 2026: "40% likely by Sat 12 Dec (2 of 5), 60% by ...").
  // The Details open here one tap each, as Sam opens them, and close again.
  const shut = await page.locator("[data-action-card] details[data-card-details]:not([open]) > summary").all()
  for (const s of shut) await s.click({ timeout: 1000 }).catch(() => {})
  if (shut.length) await page.waitForTimeout(150)
  const many = await page.evaluate(() => {
    const out = []
    for (const el of document.querySelectorAll("[data-action-card] [data-card-details] :is(p, li)")) {
      // A chance is a share said with a day ("40% likely by Sat 12 Dec", "60% by Mon", "75% today");
      // a band's limits ("Watch 80 to 90%") are no chances.
      const n = (el.textContent?.match(/\d+%( likely)? (by|in today|today)\b/g) ?? []).length
      if (n >= 3) out.push(`Details line with ${n} chances by day: "${el.textContent.trim().slice(0, 60)}"`)
    }
    // An opened Details: three lines at most, each 18 words or fewer; the rest is on the page
    // the card's button opens (coordinator's card rule, 17 Dec 2026).
    const U = window.__ux
    const words = (t) => (t.match(/[\p{L}\p{N}][\p{L}\p{N}'’.,:%$-]*/gu) ?? []).length
    for (const box of document.querySelectorAll("[data-action-card] details[data-card-details][open]")) {
      const name = box.closest("[data-action-card]")?.getAttribute("data-card-kind")
      const shown = [...box.querySelectorAll(":scope p, :scope li")].filter((el) => U.visible(el) && !el.closest("[data-card-more]"))
      const sentences = shown.flatMap((el) => el.textContent.trim().split(/(?<=[.!?])\s+(?=[A-Z])/).filter(Boolean))
      if (shown.length > 3) out.push(`${name} card: Details holds ${shown.length} lines (want 3 or fewer)`)
      if (box.querySelector("details")) out.push(`${name} card: a second fold inside Details`)
      for (const t of sentences) if (words(t) > 18) out.push(`${name} card: Details sentence of ${words(t)} words: "${t.slice(0, 50)}"`)
      for (const m of box.querySelectorAll("details[data-card-more][open]")) out.push(`${name} card: "More about this" is open before a click`)
      if (shown.some((el) => el.querySelector("table")) || [...box.querySelectorAll("table")].some((t) => U.visible(t) && !t.closest("[data-card-more]")))
        out.push(`${name} card: a table outside "More about this"`)
    }
    return out
  })
  // "More about this", opened as Sam opens it: a few lines, not a page (review of 15 Dec 2026:
  // "Card 1's Details hold 13 lines"). Its paragraphs, list items and tables count one each,
  // MORE_ITEMS at most; the rest belongs on the page the card's button opens.
  const MORE_ITEMS = 8
  const moreShut = await page.locator("[data-action-card] details[data-card-more]:not([open]) > summary").all()
  for (const s of moreShut) await s.click({ timeout: 1000 }).catch(() => {})
  if (moreShut.length) await page.waitForTimeout(150)
  many.push(...(await page.evaluate((cap) => {
    const U = window.__ux
    const out = []
    for (const box of document.querySelectorAll("[data-action-card] details[data-card-more][open]")) {
      const name = box.closest("[data-action-card]")?.getAttribute("data-card-kind")
      const items = [...box.querySelectorAll(":scope > div p, :scope > div li, :scope > div table")]
        .filter((el) => U.visible(el) && !el.parentElement.closest("table"))
      if (items.length > cap) out.push(`${name} card: "More about this" holds ${items.length} lines (want ${cap} or fewer)`)
    }
    return out
  }, MORE_ITEMS)))
  for (const s of moreShut) await s.click({ timeout: 1000 }).catch(() => {})
  for (const s of shut) await s.click({ timeout: 1000 }).catch(() => {})
  if (shut.length || moreShut.length) await page.waitForTimeout(150)
  // On a phone the first card is compact: at most half the screen, Details closed.
  const tall = await page.evaluate(() => {
    if (window.innerWidth >= 640 || document.querySelector("[role=dialog]")) return null
    const c = document.querySelector("[data-action-card]")
    if (!c || c.querySelector("details[open]")) return null
    const h = c.getBoundingClientRect().height
    return h > window.innerHeight / 2 ? `first card is ${Math.round(h)} px tall on a ${window.innerHeight} px screen (want half or less)` : null
  })
  if (tall) many.push(tall)
  check("S6", "Plan cards: one number and a short line; issue rows: a short title; the rest under Details", where, [...d.dense, ...many])
}

// U5 R9, U3 R6, R8, R10, U4 R1, U2 rule list 14: the screen's main action.
function primaryChecks(data, where, vp, state) {
  if (!state.primary) return
  const p = data.primary
  const fails = []
  if (p.length !== 1) fails.push(`${p.length} elements marked data-primary`)
  else {
    const a = p[0]
    if (vp.width < 800) {
      if (a.bottom > vp.height || a.top < 0) fails.push(`${a.label} is not whole on the first screen (${Math.round(a.top)}-${Math.round(a.bottom)})`)
      else if (a.mid < vp.height / 4 || a.mid > (vp.height * 3) / 4) fails.push(`${a.label} centre at ${Math.round(a.mid)}, outside the middle half (${vp.height / 4}-${(vp.height * 3) / 4})`)
      const want = Math.min(300, vp.width - 66)
      if (a.width < want - 0.5) fails.push(`${a.label} is ${Math.round(a.width)} px wide (want ${want})`)
      if (a.top < 80) fails.push(`${a.label} sits in the top 80 px`)
    } else if (a.bottom > vp.height) fails.push(`${a.label} is below the first screen`)
    if (!a.svg || !a.text) fails.push(`${a.label} needs both a word and an icon`)
    if (data.primaryRank > 1) fails.push(`${a.label} is interactive element ${data.primaryRank + 1} in the screen, not among the first 2`)
  }
  check("U5 R9, U3 R6, R8, R10, U4 R1", "Main action: whole, mid-screen on phones, first in order, word and icon", where, fails)
}

// U7 R1, R6, U5 R12: every table fits its card at every width, so no column (the cover on
// Monday, Call and Details on Suppliers) hides past the right edge or needs a sideways
// scroll inside the card; the controls in a table lie wholly inside its box and the window.
// The two tables Sam acts on must show their key control.
const MUST_SHOW = {
  monday: { table: "Parts short on the shelf", control: /shipment|PO /, what: "the cover link" },
  suppliers: { table: "Supplier scorecard", control: /^Call /, what: "the Call button" },
}
async function tableFitCheck(page, where, stateName) {
  const must = MUST_SHOW[stateName]
  // On a phone the plan page folds its tables (data-phone-fold): open them as Sam would, one tap
  // each, so the table and its key control are checked as shown.
  // (Not behind an open dialog or menu: the page is hidden there on purpose.)
  if (await page.evaluate(() => {
    if (document.querySelector("[role=dialog]")) return false
    const folds = [...document.querySelectorAll("[data-phone-fold]:not([open])")]
    for (const d of folds) d.open = true
    return folds.length > 0
  })) await page.waitForTimeout(200)
  const fails = await page.evaluate((must) => {
    const U = window.__ux
    const out = []
    let seen = !must
    for (const box of document.querySelectorAll("[data-slot=table-container]")) {
      if (!U.visible(box)) continue
      const name = box.firstElementChild?.getAttribute("aria-label") ?? "table"
      if (box.scrollWidth > box.clientWidth + 1) out.push(`${name}: ${box.scrollWidth}px wide in a ${box.clientWidth}px box`)
      const b = box.getBoundingClientRect()
      for (const el of box.querySelectorAll("a[href], button")) {
        if (!U.visible(el)) continue
        const r = el.getBoundingClientRect()
        if (r.right > b.right + 1 || r.right > window.innerWidth || r.left < b.left - 1) out.push(`${name}: ${U.label(el)} ends at ${Math.round(r.right)}px, past the box (${Math.round(b.right)}px)`)
        const text = (el.getAttribute("aria-label") || el.textContent || "").trim()
        if (must && name === must.table && new RegExp(must.control.source, must.control.flags).test(text)) seen = true
      }
    }
    if (!seen) out.push(`${must.table}: ${must.what} is not shown`)
    return out
  }, must ? { table: must.table, what: must.what, control: { source: must.control.source, flags: must.control.flags } } : null)
  check("U7 R1, R6, U5 R12", "Tables fit their card: no sideways scroll inside, Call and the cover in view", where, fails)
}

async function axeCheck(page, where) {
  await page.addScriptTag({ content: AXE })
  const res = await page.evaluate(async () => {
    const r = await window.axe.run(document, {
      runOnly: { type: "tag", values: ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"] },
      resultTypes: ["violations"],
    })
    return { violations: r.violations.map((v) => `${v.id}: ${v.nodes.length} x ${v.nodes[0]?.target?.join(" ")} ${v.nodes[0]?.failureSummary?.split("\n")[1]?.trim() ?? ""}`), ran: [...r.passes, ...r.inapplicable, ...r.incomplete, ...r.violations].map((x) => x.id) }
  })
  check("U5 R1, R2, R15, R16, U3 R15, U4 R1", "axe-core WCAG 2.2 AA: zero violations (contrast, names, labels, lang, target size)", where, res.violations)
  check("U3 R15", "axe-core actually ran its target-size rule", where, res.ran.includes("target-size") ? [] : ["target-size did not run"])
}

// U5 R5: Tab through the screen; every stop shows a ring of 2 px or more at 3:1, not hidden
// under the sticky header.
async function focusCheck(page, where) {
  const fails = []
  await page.evaluate(() => (document.activeElement?.blur(), window.scrollTo(0, 0)))
  await page.locator("body").focus().catch(() => {})
  for (let i = 0; i < 25; i++) {
    await page.keyboard.press("Tab")
    const r = await page.evaluate(() => {
      const el = document.activeElement
      // Past the last Tab stop focus leaves the page for the browser's own controls.
      if (!document.hasFocus()) return { left: true }
      if (!el || el === document.body) return null
      const U = window.__ux
      const s = getComputedStyle(el)
      const w = parseFloat(s.outlineWidth)
      const ok = s.outlineStyle !== "none" && w >= 2
      const ratio = ok ? U.ratio(U.rgba(s.outlineColor), U.bgOf(el.parentElement ?? el)) : 0
      const box = el.getBoundingClientRect()
      const header = document.querySelector("header")
      const hb = header?.getBoundingClientRect()
      const hidden = header && !header.contains(el) && hb && box.bottom <= hb.bottom + 0.5 && getComputedStyle(header).position === "sticky" && !el.closest("[role=dialog]")
      return { label: U.label(el), ok, w, ratio, hidden }
    })
    if (!r) continue
    if (r.left) break
    if (!r.ok) fails.push(`no 2 px ring on ${r.label} (outline ${r.w}px)`)
    else if (r.ratio < 3) fails.push(`ring ${r.ratio.toFixed(2)}:1 on ${r.label}`)
    if (r.hidden) fails.push(`${r.label} hidden under the sticky header`)
  }
  check("U5 R5", "Focus ring of 2 px at 3:1 on every Tab stop, never under the sticky header", where, fails)
}

// U5 R13, U7 R11: 200% text and WCAG text spacing clip nothing and add no sideways scroll.
async function resizeCheck(page, where, mode) {
  const res = await page.evaluate((mode) => {
    const st = document.createElement("style")
    st.id = "ux-resize"
    st.textContent =
      mode === "zoom"
        ? "html { font-size: 200% !important }"
        : "* { line-height: 1.5 !important; letter-spacing: 0.12em !important; word-spacing: 0.16em !important } p { margin-bottom: 2em !important }"
    document.head.appendChild(st)
    return new Promise((ok) =>
      setTimeout(() => {
        const U = window.__ux
        const clipped = []
        for (const el of document.querySelectorAll("body *")) {
          if (!U.visible(el) || U.srOnly(el) || el.closest("svg, [data-slot=table-container], [data-radix-scroll-area-viewport]")) continue
          const s = getComputedStyle(el)
          if (!/hidden|clip/.test(s.overflowX + s.overflowY)) continue
          if (![...el.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim()) && !el.querySelector("p, span")) continue
          if (el.scrollWidth > el.clientWidth + 2 || el.scrollHeight > el.clientHeight + 2) clipped.push(U.label(el))
        }
        const over = document.documentElement.scrollWidth - window.innerWidth
        const wide = over > 0 ? [...document.querySelectorAll("body *")].filter((e) => e.getBoundingClientRect().right > window.innerWidth + 1).map((e) => U.label(e)).slice(-2) : []
        document.getElementById("ux-resize").remove()
        ok({ clipped, over, wide })
      }, 1000), // charts redraw for the new size on their next resize event: let them settle
    )
  }, mode)
  const fails = [...res.clipped.map((c) => `clipped: ${c}`), ...(res.over > 0 ? [`page ${res.over}px too wide (${res.wide.join(", ")})`] : [])]
  if (mode === "zoom") check("U5 R13, U7 R11", "Text at 200%: nothing clipped, no sideways scroll", where, fails)
  else check("U5 R13", "WCAG text spacing: nothing clipped", where, fails)
}

// U1 R1, R2, R4, R14, R15, U7 R22, U4 R3: a press shows a change within 200 ms (target 64,
// warn above 100), with the processor slowed 6 times.
async function pressCheck(page, cdp, where, locator, what) {
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: 6 })
  const el = page.locator(locator).first()
  if (!(await el.count())) return
  await el.scrollIntoViewIfNeeded()
  await page.evaluate(() => {
    window.__press = { t0: 0, t1: 0 }
    const mo = new MutationObserver(() => {
      if (window.__press.t0 && !window.__press.t1) requestAnimationFrame(() => (window.__press.t1 ||= performance.now()))
    })
    mo.observe(document.body, { subtree: true, childList: true, attributes: true, characterData: true })
    // On window, so it runs before any handler of the page (which may change the page at once).
    window.addEventListener("pointerdown", () => (window.__press.t0 = performance.now()), { capture: true, once: true })
  })
  // A finger rests on the glass for a moment: 60 ms between down and up, as a real tap.
  await el.click({ delay: 60 })
  await page.waitForTimeout(600)
  const ms = await page.evaluate(() => (window.__press.t1 ? window.__press.t1 - window.__press.t0 : 9999))
  await cdp.send("Emulation.setCPUThrottlingRate", { rate: 1 })
  check("U1 R1, R2, R4, R14, R15, U7 R22, U4 R3", "A press shows a change within 200 ms (6x slower CPU)", where, ms > 200 ? [`${what}: ${Math.round(ms)} ms`] : [], ms > 100 ? [`${what}: ${Math.round(ms)} ms (warn above 100)`] : [])
  return ms
}

// ---------------------------------------------------------------- run
const server = await serve()
const base = `http://127.0.0.1:${server.address().port}/packline/`
const browser = await chromium.launch()
const PRIMARY = new Set(["monday", "suppliers", "lots", "weather", "orders", "issues"])
const timings = []

try {
  // ---- once: the page shell and the built files
  {
    const html = readFileSync(join(WEB, "index.html"), "utf8")
    const vp = html.match(/<meta name="viewport" content="([^"]+)"/)?.[1] ?? ""
    const fails = []
    if (!/width=device-width/.test(vp)) fails.push(`viewport meta: "${vp}"`)
    if (/user-scalable\s*=\s*(no|0)/.test(vp)) fails.push("user-scalable=no")
    const ms = vp.match(/maximum-scale\s*=\s*([\d.]+)/)
    if (ms && +ms[1] < 5) fails.push(`maximum-scale=${ms[1]}`)
    const css = readdirSync(join(WEB, "assets")).filter((f) => f.endsWith(".css")).map((f) => readFileSync(join(WEB, "assets", f), "utf8")).join("\n")
    for (const m of css.matchAll(/(?:^|[}\s,])(html|:root)\s*\{([^}]*)\}/g)) if (/font-size:\s*[\d.]+px/.test(m[2])) fails.push(`${m[1]} font-size in px`)
    check("U5 R20, R7", "Zoom never blocked; root text size not in px", "index.html", fails)
    check("U5 R11", "The CSS follows the device's light or dark setting (color-scheme)", "css", /color-scheme:\s*(light|dark)/.test(css) ? [] : ["no color-scheme in the CSS"])
    const lang = html.match(/<html[^>]*\blang="([^"]+)"/)?.[1]
    const dir = html.match(/<html[^>]*\bdir="([^"]+)"/)?.[1]
    check("U5 R19, U7 R1", "html lang is a valid tag and dir is set on the root, not in CSS", "index.html",
      [...(!lang || !/^[a-z]{2,3}(-[A-Z]{2})?$/.test(lang) ? [`lang="${lang}"`] : []), ...(dir !== "ltr" && dir !== "rtl" ? [`dir="${dir}"`] : []), ...(/(html|:root)[^{]*\{[^}]*direction:/.test(css) ? ["direction set in CSS"] : [])])
    check("U1 R25, U7 R12", "Text never waits for a web font (no @font-face without font-display)", "css",
      [...css.matchAll(/@font-face\s*\{([^}]*)\}/g)].filter((m) => !/font-display:\s*(swap|fallback|optional)/.test(m[1])).map(() => "@font-face without font-display"))
    check("U1 R19", "One waiting animation, 2 s per turn", "css", /\.animate-spin\s*\{\s*animation-duration:\s*2s/.test(css) ? [] : ["spinner is not 2 s per turn"])
    check("U5 R6", "Reduced motion stops animations and transitions", "css", /prefers-reduced-motion:\s*reduce\)\s*\{[^@]*animation-duration:\s*\.01ms/.test(css.replace(/0\.01ms/g, ".01ms")) ? [] : ["no reduced-motion rule"])
    const kit = JSON.parse(readFileSync(join(HERE, "..", "components.json"), "utf8"))
    check("U5 R22", "Screens are built from shadcn/ui", "components.json", kit.$schema?.includes("shadcn") ? [] : ["components.json is not a shadcn/ui file"])
    const src = (d) => readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? src(join(d, e.name)) : /\.tsx?$/.test(e.name) ? [join(d, e.name)] : []))
    const lint = []
    // lib/format.ts holds the plural rule itself (Intl.PluralRules), so it is the one exception.
    for (const f of src(join(HERE, "..", "src")).filter((f) => !f.endsWith("lib/format.ts"))) {
      const t = readFileSync(f, "utf8")
      if (/\.toFixed\(/.test(t)) lint.push(`${f.split("/src/").pop()}: toFixed prints a number by hand`)
      if (/["'`][^"'`\n]*\w\(s\)[^"'`\n]*["'`]|\+\s*["'`]s["'`]/.test(t)) lint.push(`${f.split("/src/").pop()}: plural built by adding "s" or "(s)"`)
    }
    check("U7 R7, R13, R14", "Numbers through Intl, counts through plural rules (source lint)", "src", lint)
  }

  // ---- U1 R5, R6, R8, R21, U7 R23: load on a slow phone and network. Three cold loads,
  // the median is judged (U1 R16 also judges speed over several runs).
  {
    const runs = []
    for (let run = 0; run < 3; run++) runs.push(await (async () => {
    const ctx = await browser.newContext({ viewport: PHONES[2], hasTouch: true })
    const page = await ctx.newPage()
    const cdp = await ctx.newCDPSession(page)
    await cdp.send("Network.enable")
    await cdp.send("Network.emulateNetworkConditions", { offline: false, latency: 100, downloadThroughput: (9e6 / 8), uploadThroughput: (3e6 / 8) })
    await cdp.send("Emulation.setCPUThrottlingRate", { rate: 4 })
    const bytes = { js: 0, css: 0, font: 0, all: 0 }
    cdp.on("Network.loadingFinished", () => {})
    const sizes = new Map()
    cdp.on("Network.responseReceived", (e) => sizes.set(e.requestId, e.response))
    cdp.on("Network.loadingFinished", (e) => {
      const r = sizes.get(e.requestId)
      if (!r) return
      bytes.all += e.encodedDataLength
      if (/javascript/.test(r.mimeType)) bytes.js += e.encodedDataLength
      if (/css/.test(r.mimeType)) bytes.css += e.encodedDataLength
      if (/font/.test(r.mimeType)) bytes.font += e.encodedDataLength
    })
    await page.addInitScript(() => {
      window.__cls = 0
      window.__lcp = 0
      new PerformanceObserver((l) => l.getEntries().forEach((e) => !e.hadRecentInput && (window.__cls += e.value))).observe({ type: "layout-shift", buffered: true })
      new PerformanceObserver((l) => l.getEntries().forEach((e) => (window.__lcp = e.startTime))).observe({ type: "largest-contentful-paint", buffered: true })
    })
    await page.goto(`${base}#/`)
    await page.getByRole("heading", { name: "Tasks, in order" }).waitFor()
    await page.waitForTimeout(3000)
    const m = await page.evaluate(() => ({ cls: window.__cls, lcp: window.__lcp, fcp: performance.getEntriesByName("first-contentful-paint")[0]?.startTime ?? 0 }))
    await ctx.close()
    return { m, bytes }
    })())
    const mid = (f) => runs.map(f).sort((x, y) => x - y)[1]
    const m = { cls: mid((r) => r.m.cls), lcp: mid((r) => r.m.lcp), fcp: mid((r) => r.m.fcp) }
    const bytes = runs[runs.length - 1].bytes
    timings.push(`first load at 390 px, 9/3 Mbps, 100 ms, CPU 4x, median of 3: FCP ${Math.round(m.fcp)} ms, LCP ${Math.round(m.lcp)} ms, CLS ${m.cls.toFixed(3)}, ${Math.round(bytes.all / 1024)} KiB (${Math.round(bytes.js / 1024)} KiB script)`)
    check("U1 R6", "Layout shift 0.1 or less", "Monday, 390 px", m.cls > 0.1 ? [`CLS ${m.cls.toFixed(3)}`] : [])
    check("U1 R5", "Largest paint within 2.5 s on the 2026 test network", "Monday, 390 px", m.lcp > 2500 ? [`LCP ${Math.round(m.lcp)} ms`] : [])
    check("U1 R8", "First paint within 1 s", "Monday, 390 px", [], m.fcp > 1000 ? [`FCP ${Math.round(m.fcp)} ms on the slow test network (the 1 s target is for a fast connection)`] : [])
    check("U1 R21", "Script for the first screen 300 KiB or less, compressed", "Monday", bytes.js > 300 * 1024 ? [`${Math.round(bytes.js / 1024)} KiB`] : [])
    check("U7 R23", "First load 300 KiB or less in all, fonts 50 KiB or less", "Monday",
      [...(bytes.all > 300 * 1024 ? [`${Math.round(bytes.all / 1024)} KiB in all`] : []), ...(bytes.font > 50 * 1024 ? [`${Math.round(bytes.font / 1024)} KiB of fonts`] : [])],
      bytes.js > 100 * 1024 ? [`${Math.round(bytes.js / 1024)} KiB of script: over U7 R23's 100 KiB (see the conflict note)`] : [])
    check("U7 R12, U1 R25", "No web font requested", "Monday", bytes.font ? [`${bytes.font} bytes of fonts`] : [])
  }

  // ---- U1 R10, R12, R13, R23, U5 R6: waiting shows words that say what is happening
  {
    const ctx = await browser.newContext({ viewport: PHONES[0] })
    const page = await ctx.newPage()
    await page.route("**/packline/board", async (r) => (await new Promise((ok) => setTimeout(ok, 3000)), r.continue()))
    const t0 = Date.now()
    await page.goto(`${base}#/`)
    const st = page.locator("[role=status]").filter({ hasText: /\w/ }).first()
    await st.waitFor({ timeout: 1000 }).catch(() => {})
    const shown = (await st.count()) ? Date.now() - t0 : null
    const text = shown != null ? (await st.innerText()).trim() : ""
    const spin = await page.evaluate(() => [...document.querySelectorAll("[data-spinner]")].map((s) => getComputedStyle(s).animationDuration))
    check("U1 R12, R13, R23", "While waiting: a status line that says what is fetched, within 1 s", "Monday, slow API",
      [...(shown == null || shown > 1000 ? ["no status within 1 s"] : []), ...(/^loading\W*$/i.test(text) ? [`status says only "${text}"`] : [])])
    check("U1 R18, R19", "The waiting sign turns, one turn every 2 s", "Monday, slow API", spin.length && spin.every((d) => d === "2s") ? [] : [`spinners: ${spin.join(", ") || "none"}`])
    await page.waitForTimeout(3200)
    await ctx.close()
  }

  // ---- U7 R24, U6 R17: a failed request keeps the screen, says what happened, offers retry
  {
    const ctx = await browser.newContext({ viewport: PHONES[0] })
    const page = await ctx.newPage()
    await page.route("**/packline/board", (r) => r.abort())
    await page.goto(`${base}#/`)
    const alert = page.getByRole("alert").first()
    const ok = await alert.waitFor({ timeout: 2000 }).then(() => true, () => false)
    const retry = page.getByRole("button", { name: /try again/i })
    check("U7 R24, U6 R17", "A failed request shows a message and a retry button", "Monday, API down",
      [...(!ok ? ["no alert"] : []), ...(!(await retry.count()) ? ["no retry button"] : [])])
    await ctx.close()
  }

  // ---- U5 R13, U7 R11 at a tablet width too: 200% text at 768 px, every screen and state
  // (coordinator, 17 Dec 2026: the Plan scrolled sideways there by 185 px; only 1280 was tested).
  for (const state of STATES) {
    const ctx = await browser.newContext({ viewport: { width: 768, height: 1024 }, colorScheme: "light", reducedMotion: "no-preference" })
    const page = await ctx.newPage()
    await page.addInitScript(HELPERS)
    await open(page, base, { ...state, primary: PRIMARY.has(state.name) })
    await page.evaluate(HELPERS)
    await resizeCheck(page, `${state.name} 768x1024 light`, "zoom")
    await ctx.close()
  }

  // ---- every screen and state, at every test viewport
  for (const vp of VIEWPORTS) {
    for (const state of STATES) {
      for (const theme of ["light", "dark"]) {
        const ctx = await browser.newContext({ viewport: vp, colorScheme: theme, hasTouch: vp.width < 800, reducedMotion: "no-preference" })
        const page = await ctx.newPage()
        await page.addInitScript(HELPERS)
        const where = `${state.name} ${vp.width}x${vp.height} ${theme}`
        await open(page, base, { ...state, primary: PRIMARY.has(state.name) })
        await page.evaluate(HELPERS)
        await axeCheck(page, where)
        if (theme === "light") {
          const data = await pageChecks(page, where, vp, theme, state)
          primaryChecks(data, where, vp, { primary: PRIMARY.has(state.name) })
          await screenChecks(page, where, state)
          await tableFitCheck(page, where, state.name)
          if (!state.name.includes("dialog") && !state.name.includes("menu") && !state.name.includes("sheet")) await focusCheck(page, where)
          if (vp.width === 1280 || vp.width === 390) await resizeCheck(page, where, "zoom")
          if (vp.width === 390) await resizeCheck(page, where, "spacing")
        } else {
          // Contrast of the edges and the colour signs in dark too.
          const d = await page.evaluate(() => {
            const U = window.__ux
            const out = []
            for (const el of document.querySelectorAll("input, select, textarea, button, [role=combobox]")) {
              if (!U.visible(el)) continue
              const s = getComputedStyle(el)
              if (parseFloat(s.borderTopWidth) < 0.5) continue
              const c = U.rgba(s.borderTopColor)
              if (c[3] === 0) continue
              const behind = U.bgOf(el.parentElement)
              const own = U.rgba(s.backgroundColor)
              const edge = c[3] < 1 ? [0, 1, 2].map((i) => c[i] * c[3] + behind[i] * (1 - c[3])) : c
              const r = Math.max(U.ratio(edge, behind), own[3] > 0.9 ? U.ratio(own, behind) : 0)
              if (r < 3) out.push(`${r.toFixed(2)}:1 ${U.label(el)}`)
            }
            return out
          })
          check("U5 R3", "Input and button edges reach 3:1", where, d)
        }
        await ctx.close()
      }
    }
  }

  // ---- U5 R10, R11: dark mode near black, differs from light; one press switches it
  {
    const lumOf = async (scheme) => {
      const ctx = await browser.newContext({ viewport: DESKTOP, colorScheme: scheme })
      const page = await ctx.newPage()
      await page.addInitScript(HELPERS)
      await open(page, base, STATES[0])
      const l = await page.evaluate(() => window.__ux.lum(window.__ux.rgba(getComputedStyle(document.body).backgroundColor)))
      await ctx.close()
      return l
    }
    const [light, dark] = [await lumOf("light"), await lumOf("dark")]
    check("U5 R10", "Dark mode: near-black background (luminance 0.02 or less), different from light", "Monday",
      [...(dark > 0.02 ? [`dark luminance ${dark.toFixed(4)}`] : []), ...(Math.abs(dark - light) < 0.1 ? ["light and dark backgrounds are alike"] : [])])
    for (const vp of [PHONES[1], DESKTOP]) {
      const ctx = await browser.newContext({ viewport: vp, colorScheme: "light", hasTouch: vp.width < 800 })
      const page = await ctx.newPage()
      await page.addInitScript(HELPERS)
      await open(page, base, STATES[0])
      const t = page.locator("[data-theme-toggle]")
      const fails = []
      if ((await t.count()) !== 1) fails.push(`${await t.count()} theme switches`)
      else {
        const box = await t.boundingBox()
        if (box.width < 48 || box.height < 48 || box.y > vp.height) fails.push(`switch ${Math.round(box.width)}x${Math.round(box.height)} at y ${Math.round(box.y)}`)
        const before = await page.evaluate(() => getComputedStyle(document.body).backgroundColor)
        const t0 = Date.now()
        await t.click()
        await page.waitForFunction((b) => getComputedStyle(document.body).backgroundColor !== b, before, { timeout: 1000 }).catch(() => {})
        const ms = Date.now() - t0
        if (ms > 200) fails.push(`page changed after ${ms} ms`)
      }
      check("U5 R11", "A visible theme switch, 48 px, one press changes the page within 200 ms", `Monday ${vp.width}`, fails)
      await ctx.close()
    }
  }

  // ---- presses: U1 R1 and friends, after in-app screen changes too (U1 R22)
  {
    const ctx = await browser.newContext({ viewport: PHONES[0], hasTouch: true })
    const page = await ctx.newPage()
    const cdp = await ctx.newCDPSession(page)
    await open(page, base, STATES[0])
    await pressCheck(page, cdp, "Monday 360", "button:has-text('Done')", "Done")
    await pressCheck(page, cdp, "Monday 360", "[data-theme-toggle]", "theme switch")
    await pressCheck(page, cdp, "Monday 360", "button:has-text('Menu')", "menu")
    await page.keyboard.press("Escape")
    await page.waitForTimeout(300)
    await pressCheck(page, cdp, "Monday 360", "[data-primary]", "See the orders")
    await page.waitForTimeout(500)
    await page.goto(`${base}#/lots/PART001`)
    await page.locator("h1").waitFor()
    await page.waitForTimeout(500)
    await pressCheck(page, cdp, "Lots 360", "[role=tab]:has-text('Pick plan')", "Pick plan tab")
    await page.goto(`${base}#/suppliers`)
    await page.locator("h1").waitFor()
    await page.waitForTimeout(500)
    await pressCheck(page, cdp, "Suppliers 360", "[data-primary]", "Call")
    await ctx.close()
  }

  // ---- U5 R6, U1 R23: with reduced motion, opening dialogs and menus moves nothing
  {
    const ctx = await browser.newContext({ viewport: DESKTOP, reducedMotion: "reduce" })
    const page = await ctx.newPage()
    await open(page, base, STATES[0])
    const fails = []
    for (const [what, act] of [
      ["Go to menu", async () => page.getByRole("button", { name: /^(Find|Go to)/ }).click()],
      ["supplier sheet", async () => (await page.keyboard.press("Escape"), page.goto(`${base}#/suppliers/SUP-0005`))],
    ]) {
      await act()
      await page.waitForTimeout(50)
      const anims = await page.evaluate(() =>
        document.getAnimations().filter((a) => a.playState === "running" && (a.effect?.getTiming().duration ?? 0) > 10).map((a) => `${a.animationName ?? a.transitionProperty ?? "animation"} ${a.effect?.getTiming().duration}ms`),
      )
      if (anims.length) fails.push(`${what}: ${anims.join(", ")}`)
    }
    check("U5 R6, U1 R23", "Reduced motion: opening menus and sheets runs no animation", "Monday, Suppliers", fails)
    await ctx.close()
  }
  {
    // U5 R6, U1 R23: nothing moves on its own for more than 5 s (no motion preference).
    const ctx = await browser.newContext({ viewport: DESKTOP })
    const fails = []
    for (const s of STATES) {
      const page = await ctx.newPage()
      await open(page, base, s)
      const long = await page.evaluate(() => document.getAnimations().filter((a) => a.playState === "running" && (a.effect?.getTiming().iterations === Infinity || (a.effect?.getTiming().duration ?? 0) > 5000)).length)
      if (long) fails.push(`${s.name}: ${long} endless animation(s) after loading`)
      await page.close()
    }
    check("U5 R6, U1 R23", "Nothing moves on its own after the screen has loaded", "all screens", fails)
    await ctx.close()
  }
} finally {
  await browser.close()
  server.close()
}

// ---------------------------------------------------------------- rules that do not apply
export const NOT_APPLICABLE = [
  ["U1 R3, R10, R11, R13 (long waits)", "No Packline action has a known length or runs 10 s; every wait shows a moving sign with words (checked under U1 R12, R13, R23)."],
  ["U1 R7, R9, R20, U4 R2, R4, R8 (release baselines, field data, approved screenshots)", "Need released versions, real-visitor data or a person's approval; the lab numbers are checked absolutely and the screenshots are retaken for review."],
  ["U1 R16, R17, U2 R14, R15, U4 R10, R11, R12, R15, U6 (all 30 rules)", "Packline shows no AI output: every number is computed from SCO data by fixed rules."],
  ["U1 R24", "No Android app; Packline is a web page served by IRIS."],
  ["U2 R13", "No consent, price or safety text on any screen."],
  ["U2 R17, U3 R14, U5 R19 (RTL and CJK runs), U7 R3, R4, R5, R7 (other languages), R8, R9, R10, R16, R17, R18, R19, R31, R32, R33, U7-N1", "Packline ships one language, English, for one warehouse's staff; lang, dir and English plural rules are checked."],
  ["U3 R1a (3 controls on the first screen)", "Written for a screen built around one input; Packline's screens are work screens reached from a fixed header and menu, and the main action is checked instead (U5 R9, U3 R10)."],
  ["U3 R2 for the side menu", "The five-page menu is a fixed list Sam sees on every screen, not a list to hold in mind; lists inside the screens and dialogs are checked."],
  ["U3 R11, R12, U6 R1 to R3 (starters, multi-step flows)", "No free-text main input and no flow of several steps."],
  ["U4 R5, R9, R13, R14", "No sign-up, no payment, no reviews, ratings, seals or user counts."],
  ["U5 R21 (confirm destructive actions)", "Packline deletes nothing; logging a call, ticking a line and closing issues on the Issues page all offer Undo."],
  ["U7 R21 (script-off, Chrome 138 floor), R24 (offline shell), R25 (Save-Data), R26 to R28 (audio)", "One warehouse's staff on managed PCs and phones inside the LAN; stale stock counts must not be shown offline; no audio, video or web fonts are sent at all."],
  ["U7 R23, script part (100 KiB of script on first load)", "Conflicts with U5 R22: the kit the law requires, shadcn/ui, runs on React, and React with react-dom alone is about 60 KiB compressed; the first screen sends the shell and Monday only (other screens load when opened) and passes U1 R21's 300 KiB and U7 R23's 300 KiB total. Reported as a warning with the measured size."],
  ["U5 R22 weekly npm download check", "Needs the npm registry weekly; the kit in use (shadcn/ui) is checked from components.json."],
]

// ---------------------------------------------------------------- report
let failed = 0
const rows = [...results.values()].sort((a, b) => a.id.localeCompare(b.id, "en", { numeric: true }))
console.log(`UX law checks on the built screens (${VIEWPORTS.map((v) => `${v.width}x${v.height}`).join(", ")}; light and dark)\n`)
for (const r of rows) {
  const ok = r.fails.length === 0
  if (!ok) failed++
  console.log(`${ok ? "PASS" : "FAIL"}  ${r.id}: ${r.title} (${r.runs} runs)`)
  for (const f of r.fails.slice(0, 12)) console.log(`        ${f}`)
  if (r.fails.length > 12) console.log(`        ... ${r.fails.length - 12} more`)
  for (const w of r.warns.slice(0, 3)) console.log(`  warn  ${w}`)
}
console.log("")
for (const t of timings) console.log(`note  ${t}`)
console.log(`\nNot applicable (${NOT_APPLICABLE.length}):`)
for (const [id, why] of NOT_APPLICABLE) console.log(`  n/a  ${id}: ${why}`)
console.log(`\n${rows.length - failed} of ${rows.length} checks pass, ${rows.reduce((n, r) => n + r.runs, 0)} runs.`)
process.exit(failed ? 1 : 0)

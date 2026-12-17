const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
const usd0 = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0 })
const int = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 })
const one = new Intl.NumberFormat("en-US", { maximumFractionDigits: 1 })
const rules = new Intl.PluralRules("en-US")

export const money = (v: number) => usd.format(v)
export const money0 = (v: number) => usd0.format(v)
export const units = (v: number) => int.format(v)
/** 59.0 -> "59", 62.94 -> "62.9" */
export const num1 = (v: number | null | undefined) => (v == null ? "n/a" : one.format(v))
const fixed1 = new Intl.NumberFormat("en-US", { minimumFractionDigits: 1, maximumFractionDigits: 1 })
/** A share of a count, the one way every page and the BI dashboard show it: one decimal
 * (1,989 of 2,455: "81.0%"), as plain.pct does on the server. */
export const pct = (v: number | null | undefined) => (v == null ? "n/a" : `${fixed1.format(v)}%`)

/** count(3, "open PO") -> "3 open POs"; count(1, "lot") -> "1 lot"; count(2, "delivery", "deliveries"). */
export function count(n: number, noun: string, plural?: string) {
  if (rules.select(n) === "one") return `${int.format(n)} ${noun}`
  return `${int.format(n)} ${plural ?? (/[^aeiou]y$/.test(noun) ? noun.slice(0, -1) + "ies" : noun + "s")}`
}

/** Where the damp-air forecast comes from, said plainly (board.forecast_words). Both are on the
 * contest's calendar, one today on every page: live from the weather service, moved by whole
 * days to Fri 11 Dec; or the recorded fallback (source "mock"), issued on Thu 10 Dec and
 * replayed from Fri 11 Dec. */
export function forecastFrom(h: { source?: string | null; issuedAt?: string | null; realDay?: string | null } | null | undefined) {
  if (h?.source === "mock") return `real forecast issued${h.issuedAt ? ` ${day(h.issuedAt.slice(0, 10))}` : ""}, shown from ${day(TODAY)}`
  if (h?.source !== "nws") return "forecast"
  // Live: one today on every page (Fri 11 Dec), with the real date of the forecast beside it.
  if (h.realDay && h.realDay !== TODAY) return `real forecast for ${day(h.realDay)}, shown as ${day(TODAY)}`
  return h.realDay ? `live forecast for ${day(TODAY)}` : `live forecast, shown as ${day(TODAY)}`
}

/** How Sam names a PO on the phone (common.po_name): the supplier's number when SCO holds one,
 * else its day and value, "5 Dec PO ($450)". Filled from the board and supplier answers. */
const poNames: Record<string, string> = {}
export function setPoNames(names: Record<string, string>) {
  Object.assign(poNames, names)
}
export const poName = (uid: string | null | undefined) => (uid ? (poNames[uid] ?? "a PO") : "no PO")

/** How a supplier or carrier knows an arrival (board.ship_ref): "5 Dec PO ($450) by DHL",
 * with the tracking number when SCO has one; a PO not shipped yet: "5 Dec PO ($450)".
 * No SCO record ids: they mean nothing on the phone. */
export function shipRef(c: { poId?: string | null; poIds?: string[]; shipmentId?: string | null; carrier?: string | null; tracking?: string | null }) {
  const ref = poName(c.poId ?? c.poIds?.[0])
  if (!c.shipmentId) return ref
  return `${ref} by ${c.carrier ?? "carrier"}${c.tracking ? `, tracking ${c.tracking}` : ""}`
}

/** The year dates are read in: the data's (the snapshot of Fri 11 Dec 2026), not the clock's,
 * so a reviewer in January still reads "Tue 15 Dec" for this week's POs. */
let dataYear = 2026
export function setDataYear(asof: string) {
  const y = Number(asof.slice(0, 4))
  if (y) dataYear = y
}

/** "2026-12-15" -> "Tue 15 Dec" in the data's year; "2028-01-14" -> "Fri 14 Jan 2028" in any other. */
export function day(iso: string | null | undefined, thisYear = dataYear): string {
  if (!iso) return "no date"
  const d = new Date(iso.slice(0, 10) + "T12:00:00")
  if (Number.isNaN(d.getTime())) return iso
  const s = d.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" })
  return d.getFullYear() === thisYear ? s : `${s} ${d.getFullYear()}`
}

/** Packline's today, as the server has it (GET /board "today"): by default the contest's
 * calendar, the data's last day, Fri 11 Dec 2026, which the organiser said may be treated as
 * today; with ./setup.sh --today the server's own date. */
export let TODAY = "2026-12-11"
export function setToday(d: string) {
  if (/^\d{4}-\d{2}-\d{2}$/.test(d)) TODAY = d
}

/** Short explanations of the words a first-time reader may not know, shown where they first
 * appear (a one-line legend, or a tooltip on the word). The bands are scorecard.py's. */
export const TERMS = {
  otif: "On time in full: the share of PO lines that came in full by the date asked for.",
  bands: "Standing: Reliable 90% or more, Watch 80 to 90%, Poor 60 to 80%, Very poor under 60%.",
  dewPoint: "Dew point: the temperature at which the air's moisture turns to water. Air near its dew point is damp.",
  // The estimate of humidity inside, labelled where its number is shown: the same words as
  // the damp card's Details (weather.estimate_line; tests/test_ui.py keeps them equal).
  worstCase: "Worst case: no dehumidifier, outdoor air coming in. A reading replaces it.",
} as const

/** SCO's note on a closed issue, in Sam's words: Packline's own notes say only who did it
 * ("Done in Packline by sam" -> "Done by sam."); another note is shown as written. */
export function plainNote(note: string): string {
  const by = /^Done in Packline by (.+)$/.exec(note.trim())
  if (by) return `Done by ${by[1]}.`
  if (/^Done on the plan page\b/.test(note.trim())) return "Done on the Plan."
  return `Note: ${note}`
}

/** The warehouse's clock: US Eastern in December (UTC-5), the same hour Packline.Humidity.Now uses. */
export const WAREHOUSE_ZONE = "EST"
const WAREHOUSE_OFFSET_H = -5

/** SCO's UTC time stamp "2026-12-10 15:40:52.276" -> "2026-12-10T10:40" in warehouse time,
 * whatever the viewer's computer clock is set to; null when it is not a time. */
function local(iso: string | Date): string | null {
  const t = typeof iso === "string" ? iso.replace(" ", "T") : ""
  const u = typeof iso === "string" ? new Date(/T.*(Z|[+-]\d\d:?\d\d)$/.test(t) || !t.includes("T") ? t : `${t}Z`) : iso
  if (Number.isNaN(u.getTime())) return null
  return new Date(u.getTime() + WAREHOUSE_OFFSET_H * 3600e3).toISOString().slice(0, 16)
}

/** SCO's UTC time stamp "2026-12-10 15:40:52.276" -> "Thu 10 Dec, 10:40" in warehouse time. */
export function when(iso: string | null | undefined): string {
  if (!iso) return ""
  const d = local(iso)
  return d ? hour(d) : iso
}

/** When Sam logged something (a call, a Done tick, an issue closed), on the contest's calendar,
 * with no clock time: the pages run on the contest's today (Fri 11 Dec), the real clock does
 * not, so the exact time stays in SCO and the API. Logged today -> "today"; a day earlier ->
 * "Thu 10 Dec" (as many days before the contest's today as before the real today). */
export function logged(iso: string | null | undefined): string {
  if (!iso) return ""
  // A day already on the pages' calendar (a call's "when"): today, or that day.
  if (/^\d{4}-\d{2}-\d{2}$/.test(iso)) return iso === TODAY ? "today" : day(iso)
  const d = local(iso)
  if (!d) return iso
  const back = Math.round((Date.parse(local(new Date())!.slice(0, 10)) - Date.parse(d.slice(0, 10))) / 864e5)
  if (back <= 0) return "today"
  return day(new Date(Date.parse(TODAY) - back * 864e5).toISOString())
}

/** The clock time of a UTC time stamp in warehouse time, no date: "08:12". The pages' today is
 * the contest's, so a real date is never shown beside it. */
export function clock(iso: string | null | undefined): string {
  const d = iso ? local(iso) : null
  return d ? d.slice(11, 16) : ""
}

/** "2026-12-10T20:00" -> "Thu 10 Dec, 20:00" */
export function hour(iso: string): string {
  return `${day(iso)}, ${iso.slice(11, 16)}`
}

/** A damp spell's end is the start of its last damp hour: it lasts until an hour later. */
export function hourAfter(iso: string): string {
  const d = new Date(iso.slice(0, 16) + ":00Z")
  d.setUTCHours(d.getUTCHours() + 1)
  return d.toISOString().slice(0, 16)
}

/** "Thu 10 Dec, 07:00-09:00", or "Thu 10 Dec 21:00 to Fri 11 Dec 10:00" across midnight. */
export function span(start: string, end: string): string {
  if (start.slice(0, 10) === end.slice(0, 10)) return `${hour(start)}-${end.slice(11, 16)}`
  return `${day(start)} ${start.slice(11, 16)} to ${day(end)} ${end.slice(11, 16)}`
}

/** The zones of the damp-air records: the sensor zones (zones.py) and ALL, the forecast for
 * the whole warehouse. */
const ZONE_NAMES: Record<string, string> = { ALL: "Whole warehouse", DOCK: "Receiving dock", CANDY: "Candy aisle", COOKIE: "Cookie aisle", CHOC: "Chocolate room" }

/** A damp spell's SCO record id (InsideHumidity: zone, then the start hour as YYYYMMDDHH) said
 * as a place and a time: "CANDY-2026120910" -> "Candy aisle, Wed 9 Dec 10:00". Any other id: null. */
export function spellPlace(id: string): string | null {
  const m = /(?:^|-)([A-Z]+)-(\d{4})(\d{2})(\d{2})(\d{2})$/.exec(id)
  if (!m) return null
  const [, zone, y, mo, d, h] = m
  return `${ZONE_NAMES[zone] ?? zone}, ${day(`${y}-${mo}-${d}`)} ${h}:00`
}

/** A lot with no sample lot number (SCO's record ids mean nothing on the floor): the floor
 * finds the case by item, expiry date, quantity and site. */
export const NO_LOT_NUMBERS = "Find the case by item, expiry date and quantity."
/** Lot numbers and bins shown are Packline's sample data: the contest data has none. */
export const SAMPLE_PLACES = "Lot numbers and bins are Packline's sample data."

/** The end of the plan's week, the day owed POs are due by: asof + 7 days ("Fri 18 Dec"). */
export const weekEnd = (asof: string, days = 7) => day(new Date(Date.parse(asof) + days * 864e5).toISOString())

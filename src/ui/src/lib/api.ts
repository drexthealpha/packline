import * as React from "react"

import { TODAY, setDataYear, setPoNames, setToday } from "@/lib/format"

// ---------------------------------------------------------------- shapes of the JSON
export type ActionKind = "short" | "chase" | "call" | "pull" | "expiring" | "late" | "damp"
/** One "Do first" line. Each is an SCO issue (uid); status is that issue's status in SCO
 * ("closed" once done), note its resolution note. */
export type ActionItem = {
  kind: ActionKind
  ref: string | null
  text: string
  uid?: string
  /** Every SCO issue the line stands for (a damp spell's issue, the mark-down lot issues). */
  uids?: string[]
  owner?: string
  nextStep?: string
  status?: string | null
  note?: string | null
  /** The overdue-shipments line: one line per supplier, its count and its oldest (days late). */
  lines?: { supplierId: string; name: string; count: number; oldest?: number; text: string }[]
}

/** One card of the plan page (board.plan_cards): a short headline, who acts, one next step,
 * and the rest behind a click. members: the "Do first" lines (actionItems) it stands for;
 * the card is done when every one of them is. The supplier card is the calls and the
 * overdue shipments together. */
export type CardKind = ActionKind | "suppliers"
export type PlanCard = {
  kind: CardKind
  ref: string | null
  owner: string
  members: number[]
  severity: number
  headline: string
  /** The card's face: one number and a few words; the headline sentence is under Details. */
  /** qualifier: words as large as the number, "Worst case" on a modelled figure. */
  figure?: { qualifier?: string; value: string; label: string } | null
  nextStep: string
  /** The mark-down card's rule in plain words, with its size under the other basket setting. */
  rule?: string
  /** Under Details: three lines at most (board.DETAIL_LINES); the rest is on the page the card's button opens. */
  details: string[]
  /** When it must be done, said after who does it: "today", "before Tue 15 Dec, 03:00", "now". */
  by: string
  /** The badge the card shows (board.card_badge): its SCO KPI's level where it has one. */
  badge?: "High" | "Watch" | null
  /** The SCO KPI whose thresholds set the card's severity, if any. */
  kpi?: string
  /** One line of why, on the card's face (board.card_face). */
  why: string | null
  /** An overdue arrival's chance by day, from its supplier's past deliveries that ran as late
   * (forecast.overdue_odds): a small table under Details; came/of count those deliveries. */
  oddsTables?: { label: string; basis: string; rows: { day: string; pct: number; /** The range it could be in (10% to 90% points), none when sure. */ low?: number | null; high?: number | null; came: number; of: number }[] }[]
  lines: { supplierId: string; name?: string; text: string; /** The reason it is called for (board.CALL_GROUPS key). */ group?: "chase" | "review" | null }[]
  /** The supplier card's group headings (board.CALL_GROUPS). */
  groups?: { chase: string; review: string }
  chaseLines?: { supplierId: string; name: string; count: number; oldest?: number; text: string }[]
  /** The supplier card's calls, in call order: member is the index of its "Call" line. */
  calls?: { supplierId: string; name: string; member: number; nextStep: string; shipment?: string }[]
  /** The supplier card's calls still open, counted by the server (board.calls_logged): the
   * headline, next step and lines above already leave out the calls logged in SCO. */
  callsLeft?: number
  /** A card for something still ahead (the damp spell): its first day. Until then the card
   * cannot be ticked Done, like an alert that is pending, not firing yet. */
  startsOn?: string
  /** A damp spell's first hour and the hour it is over (the card's precaution note). */
  startsAt?: string
  endsAt?: string
  /** Damp card: when to act, said by the server (before the spell, or now when a zone reads damp). */
  when?: string
  /** Damp card: a zone already reads at the damp line or over, so the precautions are for now. */
  actNow?: boolean
}

/** OTIF for the PO lines due in one week (week 0: the 7 days before today). */
export type OtifWeek = { week: number; due: number; otif: number; otifPct: number }

export type Supplier = {
  supplierId: string
  name: string
  delivered: number
  lateDeliveries: number
  avgDaysLate: number
  inTransit: number
  overdueInTransit: number
  /** POs it still owes units on, due within the week (overdue ones too): not shipped yet, or part-shipped. */
  openPOsDueSoon: number
  /** Of those, the part-shipped ones (a balance still to ship). */
  partShippedDueSoon?: number
  /** Units still owed on them: the units the shortage maths counts as incoming. */
  unitsOwedSoon?: number
  /** What is still owed on them, in money. */
  openPOValueDueSoon: number
  /** Why Sam calls it today (board.CALL_RULE), or null; callRank: its place on the plan's call list. */
  callWhy?: string | null
  callRank?: number | null
  /** Which reason puts it on the call list: "chase" (an overdue shipment of a short item) or "review" (lowest on time). */
  callGroup?: "chase" | "review" | null
  /** OTIF by PO line (scorecard.otif): PO lines due before today, those that came on time in
   * full, and the misses (late; not in full by today). The standing comes from otifPct. */
  linesDue: number | null
  linesOtif: number | null
  otifPct: number | null
  /** OTIF of the same lines judged by the date the supplier committed to (the default is the PO's requested date). */
  otifCommittedPct?: number | null
  missedLate: number | null
  missedShort: number | null
  weeks: OtifWeek[]
  standing: Standing | null
  advice: string | null
  /** Where the OTIF counts come from: SCO's SupplierOTIF KPI on the stack. */
  otifSource?: string
  /** The last call logged in SCO (a closed call issue). */
  lastCall?: { when: string | null; loggedAt?: string | null; note: string | null } | null
  /** Every order the call asks about has an answer today: Monday's call line for it is closed. */
  called?: boolean
  /** Orders the call asks about (POs owed this week, shipments past their PO date), and how many have an answer today. */
  asked?: number
  answered?: number
  /** What card 1 says to chase from this supplier for this week's short parts (PO date passed). */
  chase?: Chase[]
}
export type Chase = { kind: "shipment" | "po"; shipmentId: string | null; poId: string; carrier: string | null; tracking?: string | null; quantity: number; date: string; daysOverdue: number; productId: string; part: string }
export type Standing = "Very poor" | "Poor" | "Watch" | "Reliable"

export type Lot = {
  lotId: string
  productId: string
  location: string
  quantity: number
  expirationDate: string | null
  removalDate?: string
  /** The last day the lot ships: the last day lots/next offers it (removalDate - 1). */
  lastShipDate?: string
  alertDate?: string
  daysLeft?: number
  state: "good" | "alert" | "remove" | "expired" | "empty"
  name?: string
  reason?: string
  /** Its lot number and bin (zone-bin): Packline's sample data in SCO's lotNumber and locationNumber. */
  lotNumber?: string
  place?: string
}

export type Arrival = { kind: "shipment" | "po"; shipmentId?: string; poId: string; date: string; quantity: number; supplierId: string; supplier: string; standing?: string; onTimePct?: number }

export type ShortPart = {
  productId: string
  name: string
  need: number
  shippable: number
  /** Need minus shippable stock. */
  gap: number
  /** Arriving within the week: supply shipments in transit plus PO lines still to ship. */
  arriving: number
  inTransit: number
  /** What the arriving supply does not cover in time. */
  shortfall: number
  atRisk: boolean
  /** When the gap is likely covered (cover.when), the same phrase as on the cards. */
  when?: string | null
  /** The recommendation (cover.text): the date it is likely in, or what to order. */
  coverText?: string
  /** If the overdue cover does not come (packweek.reorder): what to order, the on-time
   * arrival that covers the gap instead, and the best source for this part. */
  reorder?: {
    quantity: number
    backup: Arrival | null
    /** On-time arrivals from suppliers not Poor or Very poor that cover the gap. */
    covers?: Arrival[]
    /** The other overdue arrivals of the part, to chase as well. */
    chase?: (Arrival & { daysOverdue: number })[]
    by?: string
    supplierId: string | null
    supplier?: string
    deliveries?: number
    onTimePct?: number
    /** Whose record onTimePct is: this part's deliveries, or all of the supplier's. */
    onTimeFor?: "part" | "all"
    leadDays?: number
    arrives?: string
  }
  cover: {
    kind: "shipment" | "po"
    shipmentId?: string
    poId: string
    supplierId: string
    supplier: string
    carrier?: string
    tracking?: string | null
    date: string
    quantity: number
    overdue: boolean
    daysOverdue: number
  }[]
}

export type LateOrder = {
  orderId: string
  customerId: string
  /** The store's name from SC_Data.Customer. */
  customer?: string
  status: string
  /** The day the store placed it: how the store names it on the phone. */
  placed?: string | null
  committedShipDate: string
  daysLate: number
  /** The order's full value. */
  value: number
  /** What is still to ship of it: units not shipped x unit price (board.unshipped_value). */
  unshipped: number
  /** Its baskets with units still to ship, and the parts of them short on the shelf this week (board.hold_ups). */
  baskets?: { productId: string; name: string; units: number }[]
  short?: { productId: string; name: string }[]
}

/** peak: humidity inside at the warehouse temperature; dewC: outdoor dew point. */
export type Spell = { start: string; end: string; hours: number; peak: number; dewC?: number | null; outdoorPeak?: number | null; issue?: string | null }
/** What the real readings say (zones.from_readings): shown before any estimate. */
export type FromReadings = { top: string; measured: number; text: string; zones: { zoneId: string; name: string; readings: number; peak: number; paired: number; gap: number | null; last: { time: string; rh: number; from: string } }[] }
export type OutdoorHigh = {
  level: number
  hours: number
  days: number
  dampInside: number
  text: string
  /** Setting ^Packline("OutdoorIssue"): one low-severity watch issue per spell. */
  issue?: boolean
  spells?: { start: string; end: string; hours: number; peak: number; insidePeak: number | null; issue?: string | null }[]
}
export type DampRule = { threshold: number; insideC: number; minHours: number; dewC: number; text: string; /** What to do, worded once on the server for every screen. */ advice?: string; /** Where the alert line comes from (a published storage limit, or "your setting"). */ source?: string }
export type Kpi = { name: string; label?: string; value?: number; raw?: number; base?: number; watching?: number; warning?: number; valueType?: string; error?: string }
export type AlertState = { state: "Normal" | "Pending" | "Alerting" | "Recovering" | "NoData"; [k: string]: unknown }

export type Board = {
  asof: string
  /** Packline's today (the snapshot, or the server's date with ./setup.sh --today). */
  today?: string
  actions: string[]
  actionItems: ActionItem[]
  cards: PlanCard[]
  /** Parts short on the shelf that this week's arrivals cover: info, not a card. */
  covered: string[]
  suppliers: Supplier[]
  expiring: {
    unitsOnHand: number
    unitsExpired: number
    unitsExpiring: number
    pctExpired: number
    pctExpiring: number
    windowDays: number
    items: { productId: string; name: string; expired: number; expiring: number }[]
    bands: { band: string; units: number }[]
    /** Lots that can no longer go to stores, in mark-down order: soonest expiry, then value at cost. */
    markdown?: (Lot & { name: string; unitCost: number | null; value: number | null; week: string; rank: number })[]
    valueExpiring?: number
    /** Unit cost per part from the PO lines (value / quantity). */
    unitCosts?: Record<string, number>
    /** The mark-down by week (stock.markdown_summary): weeks[0] is this week's lots. */
    summary?: { weeks?: { days: string; lots: number; units: number; value: number; to: string }[] }
  }
  writeOff: Lot[]
  /** Late: committed ship date passed, units still to ship. shippedInFull: past the date, every unit shipped, status never updated (not late). */
  lateSalesOrders: { count: number; value: number; unshipped: number; shippedInFull?: number; heldByStock?: number; orders: LateOrder[] }
  /** total and revenue: booked (order line value, open orders too); shipped: units shipped x unit price. */
  revenue: { total: number; shipped: number; source?: string; products: { productId: string; name: string; revenue: number; shipped: number; units: number }[] }
  standingRule?: string
  /** Who Sam calls today, in one sentence (board.CALL_RULE). */
  callRule?: string
  /** The call order in a few words (board.CALL_ORDER): the Suppliers page's subtitle. */
  callOrder?: string
  /** The headings of the two call groups, in the order called (board.CALL_GROUPS). */
  callGroups?: { chase: string; review: string }
  /** The inventory sites by name (SC_Data.Location): the data has no bins or lot numbers. */
  sites?: Record<string, string>
  /** How each open PO is said on the phone (common.po_name: "5 Dec PO ($450)"). */
  poNames?: Record<string, string>
  week: { days: number; parts: ShortPart[]; short: ShortPart[]; atRisk: ShortPart[] }
  nextLots: { productId: string; name: string; lot: Lot | null; skipped: number }[]
  /** Task 2's 21-day boundary as set (Settings, day21Ships): windowDays is the most days left
   * a lot can have and still be too late for stores. Every lot count uses it. */
  shipRule: { windowDays: number; day21Ships: boolean; basketNearDated?: boolean; text: string }
  humidity: { threshold: number; spells: Spell[]; basis?: string; measured?: MeasuredSpell[]; state?: AlertState; rule?: DampRule; now?: string; source?: string | null; fetchedAt?: string | null; issuedAt?: string | null; realDay?: string | null; outdoor?: OutdoorHigh; error?: string } | null
  /** No damp spell forecast: the line the Plan shows where the damp-air card would be. */
  dampNote?: string | null
  supplierDetails?: Record<string, SupplierDetail>
  /** Packline's eight Business KPIs as SCO reports them (null off the stack, and in a preview). */
  kpis?: Kpi[] | null
  scoErrors?: string[]
}

export type SupplierDetail = {
  supplierId: string
  name: string | null
  asof: string
  /** How each of its open POs is said on the phone (common.po_name). */
  poNames?: Record<string, string>
  /** What a call asks about (suppliers.call_asks): each shipment past its PO date, then each PO
   * owed by the week's end. The call's SCO issue closes once each has an answer. */
  asks?: { ref: string; kind: "PO" | "shipment"; label: string; poId?: string | null }[]
  /** Today's answers so far, by full ref: a date ("2026-12-17") or "onTime". */
  answers?: Record<string, string>
  late: { shipmentId: string; poIds: string[]; requestedDate: string | null; committedDate: string | null; deliveredDate: string; daysLate: number }[]
  /** On the way, past the PO date (packweek.days_overdue), daysLate past it; odds: when it is
   * likely in, from the supplier's own record (forecast.overdue_odds, card 1's words). */
  overdueInTransit: { shipmentId: string; poIds: string[]; carrier?: string | null; tracking?: string | null; requestedDate: string | null; committedDate: string | null; daysLate: number; promised?: string | null; odds?: string | null }[]
  /** Every PO it still owes units on (board.owed_pos), part-shipped balances included. value:
   * what is still owed; lines: quantity still to ship of ordered. */
  openPOs: {
    poId: string
    status?: string
    partShipped?: boolean
    requestedDeliveryDate: string | null
    daysToDue: number | null
    dueSoon: boolean
    value: number
    unitsLeft?: number
    unitsOrdered?: number
    lines: { productId: string; name: string; quantity: number; ordered?: number }[]
    /** A new date the supplier gave on a call, saved in SCO (the PO's committed delivery date). */
    promised?: string | null
    /** How late it is likely to arrive, from the supplier's last 20 deliveries (forecast.py). */
    forecast?: { chanceLate: number; daysLate: number; arrive: string | null; odds?: string | null } | null
  }[]
  /** The supplier's record behind the forecast, and line: the sheet's one sentence. */
  forecast?: { deliveries: number; late: number; chanceLate: number; daysWhenLate: number; line: string } | null
}

export type NextLot = {
  item: string
  asof: string
  minDays: number
  lot: Lot | null
  skipped: Lot[]
  /** find: how the floor finds the lot: "lot <number> in bin <bin>" (Packline's sample data), else item, expiry date, quantity on hand. */
  plan?: { lotId: string; expirationDate: string; take: number; onHand?: number; packFirst: boolean; find?: string; lotNumber?: string; place?: string }[]
  picked?: number
  shortfall?: number
  /** Short: what is still to come of the item, earliest first, until it covers the shortfall. */
  arrivals?: { kind: "shipment" | "po"; ref: string; poId: string; shipmentId: string | null; supplierId: string; supplier: string; date: string; quantity: number; daysOverdue: number }[]
}

export type Humidity = {
  location: string
  threshold: number
  now: string
  rule?: DampRule
  outdoor?: OutdoorHigh
  source?: string | null
  fetchedAt?: string | null
  issuedAt?: string | null
  /** Live: the real date the forecast is for, shown beside the contest's today. */
  realDay?: string | null
  state: AlertState
  readings: { time: string; rh: number | null; tempC: number | null; dewC?: number | null; inRH?: number | null; rainPct: number | null }[]
  spells: Spell[]
  /** Which hours come from the forecast and which from the zone sensors, in one line. */
  basis?: string
  /** Damp spells the zone sensors measured, each an issue of SCO's KPI WarehouseHumidityHigh. */
  measured?: MeasuredSpell[]
  /** How the first spell's estimated inside humidity is worked out, in one line. */
  method?: string | null
  /** What the worst-case estimate assumes, and that a reading replaces it (weather.estimate_line). */
  worstCase?: string | null
  /** The action for the first spell, as on the damp card (weather.warm_step, else DAMP_STEP). */
  step?: string | null
  /** Real readings, shown first: null before any came in. */
  fromReadings?: FromReadings | null
  /** A zone reading at the damp line or over: act now (zones.act_now). */
  actNow?: { zoneId: string; zone: string; rh: number; time: string; step: string; when: string; text: string } | null
}

export type MeasuredSpell = { key: string; zoneId: string; zoneName: string; start: string; end: string; hours: number; peak: number; source: string; state: string; issue?: string | null }

export type ZoneSpell = { start: string; end: string; hours: number; peak: number; text: string }
export type Zone = {
  zoneId: string
  name: string
  stores: string
  storage: boolean
  readings: number
  /** source: how the last reading was taken; from: the same in plain words ("your meter reading"). */
  last: { time: string; rh: number; tempC: number | null; source?: "sensor" | "meter"; from?: string }
  hoursDamp: number
  peak: number
  spells: ZoneSpell[]
}
/** The zone sensors' readings (POST /zones/readings): none until a sensor sends some. */
export type ZoneFeed = { state: "none" | "yours"; yours: number; rows: number; last: string | null; meter?: number; sensor?: number }
/** The forecast estimate checked against the readings for the same hours (zones.estimate_check); in the API, not on the page. */
export type EstimateCheck = { hours: number; read: number; estimate: number; largestGap: number; text: string }
/** Packline's generated sample readings (samples.py): shown apart, they count for nothing. */
export type SampleZone = { zoneId: string; name: string; hours: number; low: number; high: number; average: number; tempC: number | null }
export type SampleReadings = { rows: number; from: string; to: string; zones: SampleZone[]; label: string; check: { hours: number; read: number; estimate: number; readPeak: number; estimatePeak: number; text: string } | null }
export type Zones = { threshold: number; minHours: number; from: string | null; to: string | null; zones: Zone[]; text: string; feed?: ZoneFeed; check?: EstimateCheck | null; sample?: SampleReadings | null
  /** The file source of SCO's Data Integration pipeline Readings: the folder it polls and its last file. */
  files?: { folder: string; last: { file: string; at: string; saved: number; error: string } | null } }

export type ErrorGroup = { component: string; type: "error" | "warning"; kind: string; label: string; said: string; code: string | null; count: number; first: string | null; last: string | null; example: string }
/** What the error counts mean for the damp-air warning, in Sam's words (errstats.weather_check). */
export type WeatherCheck = { state: "working" | "recovered" | "failing"; failed: number; inRow: number; text: string }
export type ProductionErrors = { days: number; messages: number; erroredMessages: number; errors: number; warnings: number; errorKinds: number; groups: ErrorGroup[]; text: string; production?: string; weatherCheck?: WeatherCheck }

export type Issue = {
  uid: string
  kind: "damp" | "outdoor" | "packFirst" | "doFirst" | "call" | "kpi" | "upload"
  description: string
  severity: number
  objectType: string
  objectId: string
  trigger: string
  status?: string
  note?: string
  closed?: string
  owner?: string
  nextStep?: string
  /** For a damp-air issue: the SOP SCO ran for it (issue analysis, Packline.DampAirSOP). */
  /** waiting: the SOP's run waits for Sam's choice (its workflow task in SCO); chosen: the option SCO recorded. */
  workflow?: { process: string; status: string; rootCause?: string; impact?: string; recommendation?: string; waiting?: boolean; chosen?: string; options: { n: string; name: string; description: string; recommended: boolean; cost?: number }[] } | null
  /** For lot issues (pack first, SCO's KPI): the lot's part, units and expiry. */
  productId?: string
  quantity?: number
  expirationDate?: string
}

/** The what-if (GET week/whatif): the deliveries due this week that can be delayed, and what a
 * delay breaks. breaksAfter: the fewest days late that make a store order fail (null: none). */
export type WhatIfChoices = { asof: string; choices: { id: string; kind: "shipment" | "po"; supplier: string; parts: string[]; units: number; date: string; breaksAfter: number | null }[] }
export type WhatIf = { arrival: WhatIfChoices["choices"][number]; lateDays: number; newDate: string; failBefore: number; failAfter: number; orders: { orderId: string; customerId: string; customer: string; shipBy: string; part: string; partName: string }[] }

/** "Check everything" (GET check): one pass or fail per contest task, with what it found. */
export type Checks = { today: string; passed: number; of: number; checks: { task: number; title: string; ok: boolean; said: string }[] }

// ---------------------------------------------------------------- writing back to SCO
/** savedInSco: a new date from a call as SCO now keeps it, with the record's full id and the
 * SQL and API path that read it back with that id, ready to paste. */
export type IssueChange = { uid: string; status: string; note: string; savedInSco?: { object: string; uid: string; field: string; value: string; sql: string; api: string; changeId?: string; changeIds?: number[] }; asked?: number; answered?: number; left?: string[] }
const post = (path: string, body?: unknown) =>
  api<IssueChange>(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body ?? {}) })

/** "Order the rest": a real purchase order in SCO (POST orders); cancelOrder deletes one Packline placed. */
export type PlacedOrder = { uid: string; supplierId: string; supplier: string; productId: string; quantity: number; value: number; requestedDeliveryDate: string; orderStatus: string }
export const placeOrder = (item: string, qty: number) =>
  api<PlacedOrder>("orders", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ item, qty }) })
export const cancelOrder = (uid: string) => api<{ uid: string; cancelled: boolean }>(`orders/${encodeURIComponent(uid)}`, { method: "DELETE" })
/** Puts back the date a call wrote into SCO (the change stays on record, marked undone). */
export const undoDate = (id: number | string) =>
  api<{ object: string; uid: string; field: string; value: string; was: string }>(`dates/${id}/undo`, { method: "POST", headers: { "Content-Type": "application/json" }, body: "{}" })
/** Closes a Packline issue in SCO (SCO's closeissue), with Sam's note as resolution. */
export const closeIssue = (uid: string, note = "", option?: string) => post(`issues/${encodeURIComponent(uid)}/done`, option ? { note, option } : { note })
/** Opens it again in SCO. */
export const reopenIssue = (uid: string) => post(`issues/${encodeURIComponent(uid)}/undo`)
/** An issue for a later day (the damp air): stays open, and SCO notes the precaution is in hand. */
export const readyIssue = (uid: string) => post(`issues/${encodeURIComponent(uid)}/ready`)
/** One answer on a call: a new date for an order, or on time as planned. */
export type CallAnswer = { ref: string; date?: string; onTime?: boolean }
/** Logs a call with its answers; rest: every other order it asks about is on time as planned.
 * The reply says how many of the orders have an answer and which are left. */
export const logCall = (supplierId: string, note = "", answers: CallAnswer[] = [], rest = false) =>
  post(`suppliers/${encodeURIComponent(supplierId)}/call`, { note, ...(answers.length ? { answers } : {}), ...(rest ? { rest: "onTime" } : {}) })

// ---------------------------------------------------------------- fetching
declare global {
  interface Window {
    /** Set by `python3 -m packline board --html`: the board without IRIS. */
    BOARD?: Board
  }
}

/** True when the page is the offline file written by the command line, not served by IRIS. */
export const offline = typeof window !== "undefined" && window.BOARD !== undefined

export class OfflineError extends Error {
  constructor(what: string) {
    super(`${what} needs the running stack: this is the offline board file.`)
  }
}

// ---------------------------------------------------------------- signing in
// The page signs the browser's IRIS session in with its own form (POST signin); any answer
// 401 means the session is not (or no longer) signed in, and the form shows again.
let signedOut = false
const authListeners = new Set<() => void>()
function setSignedOut(v: boolean) {
  if (signedOut === v) return
  signedOut = v
  authListeners.forEach((f) => f())
}
/** True when the server asked for a sign-in. */
export function useSignedOut(): boolean {
  return React.useSyncExternalStore(
    (f) => {
      authListeners.add(f)
      return () => authListeners.delete(f)
    },
    () => signedOut,
  )
}
export async function signIn(user: string, password: string): Promise<void> {
  const res = await fetch("signin", { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ user, password }) })
  if (!res.ok) {
    const msg = ((await res.json().catch(() => null)) as { error?: string } | null)?.error
    throw new Error(msg || `Sign-in failed (HTTP ${res.status}).`)
  }
  setSignedOut(false)
  refreshAll()
}
export async function signOut(): Promise<void> {
  await fetch("signout", { method: "POST", credentials: "same-origin" }).catch(() => undefined)
  setSignedOut(true)
}

// SCO Community Edition allows 8 connections, and each signed-in browser holds one until its
// session ends, 3 minutes after its last request (Packline.Setup SESSIONTIMEOUT). An open page
// keeps its session with one light request a minute; a closed one lets it go.
if (typeof window !== "undefined" && !offline) {
  window.setInterval(() => {
    if (!signedOut) fetch("me", { credentials: "same-origin" }).catch(() => undefined)
  }, 60_000)
}

// One check before the first request: a page opened without a sign-in (a typed address, a
// bookmark) shows the form without asking the API for data first, so no 401 reaches the
// browser's console. The page paints at once; only its data waits for this answer.
let session: Promise<void> | undefined
function sessionChecked(): Promise<void> {
  session ??= fetch("me", { credentials: "same-origin" })
    .then((r) => (r.ok ? (r.json() as Promise<{ user?: string }>) : null))
    .then((b) => {
      if (b && !b.user) setSignedOut(true)
    })
    .catch(() => undefined)
  return session
}

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  if (offline) {
    if (path === "board") return window.BOARD as T
    const m = path.match(/^suppliers\/(.+)$/)
    const detail = m && window.BOARD?.supplierDetails?.[decodeURIComponent(m[1])]
    if (detail) return detail as T
    throw new OfflineError(path.startsWith("lots") ? "The live lot lookup" : "This view")
  }
  await sessionChecked()
  if (signedOut) throw new Error("Sign in first.")
  // Relative to /packline/: the page and the API share one web application.
  const res = await fetch(path, { credentials: "same-origin", ...init })
  const text = await res.text()
  let body: unknown = null
  try {
    body = text ? JSON.parse(text) : null
  } catch {
    throw new Error(`${path}: the server answered ${res.status} with something that is not JSON`)
  }
  if (res.status === 401) setSignedOut(true)
  if (!res.ok && res.status !== 404) {
    // Packline's errors are {"error": "<plain sentence>"}: show that sentence as it is. Any
    // other answer (IRIS's own error format) is not shown raw.
    const msg = (body as { error?: unknown } | null)?.error
    throw new Error(typeof msg === "string" && msg ? msg : `${path}: the server answered HTTP ${res.status}.`)
  }
  return body as T
}

export type Resource<T> = { data: T | undefined; error: Error | undefined; loading: boolean; reload: () => void }

// After a change that moves numbers on several pages (the damp-air settings), every answer
// on screen is fetched again: the open page shows the new values without a reload.
let refreshes = 0
const refreshListeners = new Set<() => void>()
export function refreshAll() {
  refreshes++
  refreshListeners.forEach((f) => f())
}
const useRefreshes = () =>
  React.useSyncExternalStore(
    (f) => {
      refreshListeners.add(f)
      return () => refreshListeners.delete(f)
    },
    () => refreshes,
  )

/** Fetch on mount, whenever `path` changes, and on refreshAll(); `null` waits. */
export function useApi<T>(path: string | null): Resource<T> {
  const [state, setState] = React.useState<{ data?: T; error?: Error; loading: boolean }>({ loading: path !== null })
  const [tick, setTick] = React.useState(0)
  const refreshed = useRefreshes()
  React.useEffect(() => {
    if (path === null) return
    let live = true
    setState((s) => ({ data: s.data, loading: true }))
    api<T>(path).then(
      (data) => live && setState({ data, loading: false }),
      (error: Error) => live && setState({ error, loading: false }),
    )
    return () => {
      live = false
    }
  }, [path, tick, refreshed])
  const reload = React.useCallback(() => setTick((t) => t + 1), [])
  return { data: state.data, error: state.error, loading: state.loading, reload }
}

// ---------------------------------------------------------------- a preview of another day
// null: today, Fri 11 Dec (the API's default, ?asof= left out): every action, SCO issue and KPI
// is for today. Another date (the Plan's Monday button) is a read-only preview of that day's numbers,
// kept in the address (/packline/?asof=2026-12-14#/lots), so a reload or a shared link keeps it.
const previewDate = (d: string | null) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) && d !== TODAY ? d : null)
let asOf: string | null = typeof window === "undefined" || offline ? null : previewDate(new URLSearchParams(window.location.search).get("asof"))
const asOfListeners = new Set<() => void>()
export function setAsOf(day: string | null) {
  const d = previewDate(day)
  asOf = d
  const u = new URL(window.location.href)
  if (d) u.searchParams.set("asof", d)
  else u.searchParams.delete("asof")
  window.history.replaceState(window.history.state, "", u)
  asOfListeners.forEach((f) => f())
}
/** The day previewed, or null for today. */
export function useAsOf(): string | null {
  return React.useSyncExternalStore(
    (f) => {
      asOfListeners.add(f)
      return () => asOfListeners.delete(f)
    },
    () => asOf,
  )
}
/** The path with ?asof= (or &asof=) when a date is chosen. */
export function withAsOf(path: string, d: string | null): string {
  return d ? `${path}${path.includes("?") ? "&" : "?"}asof=${d}` : path
}

// ---------------------------------------------------------------- settings
export type Settings = { setPointC: number; humidityThreshold: number; dehumidifier: boolean; outdoorIssue: boolean; day21Ships: boolean; basketNearDated: boolean; forecast: "live" | "recorded"; issues?: { error?: string }; lots?: { error?: string }; weather?: { error?: string } }
export const saveSettings = (s: Partial<Settings>) =>
  api<Settings>("settings", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(s) })

// ---------------------------------------------------------------- the board, shared by every page
const BoardContext = React.createContext<Resource<Board> | null>(null)

export function BoardProvider({ children }: { children: React.ReactNode }) {
  const board = useApi<Board>(withAsOf("board", useAsOf()))
  // Dates are read in the data's year (the snapshot), not the clock's.
  if (board.data?.asof) setDataYear(board.data.asof)
  if (board.data?.today) setToday(board.data.today)
  if (board.data?.poNames) setPoNames(board.data.poNames)
  return React.createElement(BoardContext.Provider, { value: board }, children)
}

export function useBoard(): Resource<Board> {
  const ctx = React.useContext(BoardContext)
  if (!ctx) throw new Error("useBoard outside BoardProvider")
  return ctx
}

/** The IRIS BI dashboard (src/dfi), with its filters: supplier and day. A Zen page made for a
 * wide screen: the menu marks it as a desktop view on phones. Opened in the same tab without
 * IRIS's own portal bar (EMBED): its "Back to Packline" button, top left, returns to the Plan,
 * as the browser's Back does. Not framed inside Packline's pages: its chart frames log
 * Chromium's "unload is not allowed" errors in the page's console. */
export const BI_DASHBOARD = "/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline"

// ---------------------------------------------------------------- lines ticked this visit
// Shared by the Monday page and the menu, so the "Monday" count drops as lines are ticked
// (before the board comes back from SCO, and on the offline board file, which has no SCO).
let ticks: Record<string, boolean> = {}
const tickListeners = new Set<() => void>()
export function setTick(text: string | null, done?: boolean) {
  ticks = text === null ? {} : { ...ticks, [text]: !!done }
  tickListeners.forEach((f) => f())
}
export function useTicks(): Record<string, boolean> {
  return React.useSyncExternalStore(
    (f) => {
      tickListeners.add(f)
      return () => tickListeners.delete(f)
    },
    () => ticks,
  )
}
/** A "Do first" line is done when ticked this visit, else when its SCO issues are closed. */
export function lineDone(a: ActionItem, t: Record<string, boolean>): boolean {
  return t[a.text] ?? a.status === "closed"
}

/** The supplier calls still to make, as the server counts them on GET /board (the supplier
 * card's callsLeft): the menu's Suppliers badge and the plan's supplier card read one number. */
export function callsLeft(b: Board): number {
  return b.cards.find((c) => c.kind === "suppliers")?.callsLeft ?? 0
}

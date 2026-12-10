import * as React from "react"

// ---------------------------------------------------------------- shapes of the JSON
export type ActionKind = "short" | "call" | "pull" | "expiring" | "late" | "damp"
export type ActionItem = { kind: ActionKind; ref: string | null; text: string }

export type Period = {
  week: number
  weight: number
  score: number | null
  onTime: number | null
  onTimeInFull: number | null
  shipments: number
}

export type Supplier = {
  supplierId: string
  name: string
  delivered: number
  onTimePct: number | null
  onTimeVsCommittedPct: number | null
  lateDeliveries: number
  avgDaysLate: number
  inTransit: number
  overdueInTransit: number
  openPOsDueSoon: number
  openPOValueDueSoon: number
  score: number | null
  standing: Standing | null
  advice: string | null
  periods: Period[]
}
export type Standing = "Very poor" | "Poor" | "Average" | "Excellent"

export type Lot = {
  lotId: string
  productId: string
  location: string
  quantity: number
  expirationDate: string | null
  removalDate?: string
  alertDate?: string
  daysLeft?: number
  state: "good" | "alert" | "remove" | "expired" | "empty"
  name?: string
  reason?: string
}

export type ShortPart = {
  productId: string
  name: string
  need: number
  shippable: number
  shortfall: number
  cover: { poId: string; supplierId: string; supplier: string; requestedDeliveryDate: string; quantity: number }[]
}

export type LateOrder = {
  orderId: string
  customerId: string
  status: string
  committedShipDate: string
  daysLate: number
  value: number
}

export type Spell = { start: string; end: string; hours: number; peak: number }
export type AlertState = { state: "Normal" | "Pending" | "Alerting" | "Recovering" | "NoData"; [k: string]: unknown }

export type Board = {
  asof: string
  actions: string[]
  actionItems: ActionItem[]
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
  }
  writeOff: Lot[]
  lateSalesOrders: { count: number; value: number; orders: LateOrder[] }
  revenue: { total: number; products: { productId: string; name: string; revenue: number; units: number }[] }
  week: { days: number; parts: ShortPart[]; short: ShortPart[] }
  nextLots: { productId: string; name: string; lot: Lot | null; skipped: number }[]
  humidity: { threshold: number; spells: Spell[]; state?: AlertState; error?: string } | null
  supplierDetails?: Record<string, SupplierDetail>
}

export type SupplierDetail = {
  supplierId: string
  name: string | null
  asof: string
  late: { shipmentId: string; poIds: string[]; requestedDate: string | null; committedDate: string | null; deliveredDate: string; daysLate: number }[]
  overdueInTransit: { shipmentId: string; poIds: string[]; requestedDate: string | null; daysLate: number }[]
  openPOs: {
    poId: string
    requestedDeliveryDate: string | null
    daysToDue: number | null
    dueSoon: boolean
    value: number
    lines: { productId: string; name: string; quantity: number }[]
  }[]
}

export type NextLot = {
  item: string
  asof: string
  minDays: number
  lot: Lot | null
  skipped: Lot[]
  plan?: { lotId: string; expirationDate: string; take: number; packFirst: boolean }[]
  picked?: number
  shortfall?: number
}

export type Humidity = {
  location: string
  threshold: number
  now: string
  state: AlertState
  readings: { time: string; rh: number | null; tempC: number | null; rainPct: number | null }[]
  spells: Spell[]
}

export type Issue = {
  uid: string
  kind: "damp" | "packFirst"
  description: string
  severity: number
  objectType: string
  objectId: string
  trigger: string
}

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

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  if (offline) {
    if (path === "board") return window.BOARD as T
    const m = path.match(/^suppliers\/(.+)$/)
    const detail = m && window.BOARD?.supplierDetails?.[decodeURIComponent(m[1])]
    if (detail) return detail as T
    throw new OfflineError(path.startsWith("lots") ? "The live lot lookup" : "This view")
  }
  // Relative to /packline/: the page and the API share one web application.
  const res = await fetch(path, { credentials: "same-origin", ...init })
  const text = await res.text()
  let body: unknown = null
  try {
    body = text ? JSON.parse(text) : null
  } catch {
    throw new Error(`${path}: the server answered ${res.status} with something that is not JSON`)
  }
  if (!res.ok && res.status !== 404) {
    const msg = (body as { error?: string; summary?: string } | null)?.error ?? (body as { summary?: string } | null)?.summary
    throw new Error(`${path}: HTTP ${res.status}${msg ? `, ${msg}` : ""}`)
  }
  return body as T
}

export type Resource<T> = { data: T | undefined; error: Error | undefined; loading: boolean; reload: () => void }

/** Fetch on mount and whenever `path` changes; `null` waits. */
export function useApi<T>(path: string | null): Resource<T> {
  const [state, setState] = React.useState<{ data?: T; error?: Error; loading: boolean }>({ loading: path !== null })
  const [tick, setTick] = React.useState(0)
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
  }, [path, tick])
  const reload = React.useCallback(() => setTick((t) => t + 1), [])
  return { data: state.data, error: state.error, loading: state.loading, reload }
}

// ---------------------------------------------------------------- the board, shared by every page
const BoardContext = React.createContext<Resource<Board> | null>(null)

export function BoardProvider({ children }: { children: React.ReactNode }) {
  const board = useApi<Board>("board")
  return React.createElement(BoardContext.Provider, { value: board }, children)
}

export function useBoard(): Resource<Board> {
  const ctx = React.useContext(BoardContext)
  if (!ctx) throw new Error("useBoard outside BoardProvider")
  return ctx
}

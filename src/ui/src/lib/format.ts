const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" })
const usd0 = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0 })
const int = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 })

export const money = (v: number) => usd.format(v)
export const money0 = (v: number) => usd0.format(v)
export const units = (v: number) => int.format(v)
export const pct = (v: number | null | undefined) => (v == null ? "n/a" : `${v}%`)

/** "2026-12-15" -> "Tue 15 Dec" */
export function day(iso: string | null | undefined): string {
  if (!iso) return "n/a"
  const d = new Date(iso.slice(0, 10) + "T12:00:00")
  if (Number.isNaN(d.getTime())) return iso
  return d.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short" })
}

/** "2026-12-10T20:00" -> "Thu 10 Dec 20:00" */
export function hour(iso: string): string {
  return `${day(iso)} ${iso.slice(11, 16)}`
}

/** Lot and order ids are UUIDs: the first block is enough to find it on the shelf. */
export const shortId = (id: string) => id.slice(0, 8)

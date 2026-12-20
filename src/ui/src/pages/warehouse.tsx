import { Monitor, Table2, Warehouse } from "lucide-react"

import { Fold } from "@/components/fold"

import { PageHeader } from "@/components/page-header"
import { ErrorState, Loading } from "@/components/states"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { BI_DASHBOARD, offline, useApi, useBoard } from "@/lib/api"
import { day, money0, units } from "@/lib/format"
import { BandsChart } from "@/pages/lots"
import { BiTiles } from "@/pages/monday"
import { OtifChart } from "@/pages/suppliers"

/** One of the IRIS BI dashboard's pivots, as GET /bi/tables returns it: a row per member. */
type BiTable = { name: string; title: string; columns: string[]; rows: { label: string; values: (number | null)[] }[] }

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

/** A day member as IRIS BI names it ("Dec 15 2026") in the pages' own form ("Tue 15 Dec"). */
function dayLabel(label: string) {
  const m = /^([A-Z][a-z]{2}) (\d{1,2}) (\d{4})$/.exec(label)
  if (!m || !MONTHS.includes(m[1])) return label
  return day(`${m[3]}-${String(MONTHS.indexOf(m[1]) + 1).padStart(2, "0")}-${m[2].padStart(2, "0")}`)
}

/** A cell as the dashboard shows it: dollars whole, a percentage as a percentage, else a count. */
function cell(column: string, v: number | null) {
  if (v == null) return "–"
  if (column.includes("$")) return money0(v)
  if (column.includes("%")) return `${Math.round(v)}%`
  return units(v)
}

/** The dashboard's two humidity charts as one table, a row per day: the worst case, the
 * meter's peak and the damp hours (the dashboard draws them side by side). */
function byDay(tables: BiTable[]): BiTable[] {
  const hum = tables.find((t) => t.name === "HumidityByDay")
  const damp = tables.find((t) => t.name === "DampHoursByDay")
  if (!hum || !damp || hum.columns.length !== 2) return tables
  const hours = new Map(damp.rows.map((r) => [r.label, r.values[0] ?? null]))
  const day: BiTable = {
    name: "HumidityByDay",
    title: "Damp air by day",
    columns: ["Worst case %", "Measured %", "Damp hours"],
    rows: hum.rows.map((r) => ({ label: r.label, values: [r.values[1] ?? null, r.values[0] ?? null, hours.get(r.label) ?? null] })),
  }
  return [...tables.filter((t) => t !== hum && t !== damp), day]
}

/** The dashboard's tables and charts (late orders by store, revenue by basket, peak humidity and
 * damp hours by day), read from the dashboard's own pivots, as tables a phone can show. */
/** Folded, each table's button says what it holds in a few words. */
const SHORT: Record<string, string> = { LateOrdersByStore: "Late by store", RevenueByBasket: "Basket sales", HumidityByDay: "Damp air" }

function BiTables() {
  const { data } = useApi<{ tables: BiTable[] }>(offline ? null : "bi/tables")
  if (offline || !data?.tables?.length) return null
  return (
    <>
      {byDay(data.tables).map((t) => (
        <Fold key={t.name} icon={<Table2 className="size-5 shrink-0" aria-hidden />} title={SHORT[t.name] ?? t.title}>
          <div data-bi-table={t.name} className="max-w-full min-w-0 overflow-x-auto rounded-xl border">
            <Table aria-label={t.title} data-user-content>
              <TableHeader>
                <TableRow>
                  <TableHead>{t.name.endsWith("ByDay") ? "Day" : t.name === "RevenueByBasket" ? "Basket" : "Store"}</TableHead>
                  {t.columns.map((c) => (
                    <TableHead key={c} className="text-right">
                      {c}
                    </TableHead>
                  ))}
                </TableRow>
              </TableHeader>
              <TableBody>
                {t.rows.map((r) => (
                  <TableRow key={r.label}>
                    <TableCell className="whitespace-nowrap">{t.name.endsWith("ByDay") ? dayLabel(r.label) : r.label}</TableCell>
                    {r.values.map((v, i) => (
                      <TableCell key={t.columns[i]} className="text-right tabular-nums">
                        {cell(t.columns[i], v)}
                      </TableCell>
                    ))}
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
        </Fold>
      ))}
    </>
  )
}

/** The warehouse dashboard (Task 4) on a phone: the IRIS BI dashboard is laid out for a laptop,
 * so on a small screen its link opens this page, with the same figures read from the same KPI
 * (GET /bi), the two breakdowns Sam acts on, and the dashboard's tables and charts as tables
 * (GET /bi/tables). The IRIS BI dashboard stays one tap away. */
export default function WarehousePage() {
  const { data: b, error, loading, reload } = useBoard()
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Warehouse} title="Warehouse dashboard" description="The dashboard's figures, laid out for a phone." />
      <a href={`${BI_DASHBOARD}&FULL=1`} className="inline-flex min-h-12 items-center gap-1.5 underline underline-offset-4" data-bi-full>
        <Monitor className="size-5" aria-hidden /> The IRIS BI dashboard (laid out for a laptop)
      </a>
      <BiTiles always />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <Loading what="the board" tiles={0} cards={2} />}
      {b && <OtifChart suppliers={b.suppliers} brief />}
      {b && <BandsChart b={b} />}
      <BiTables />
    </div>
  )
}

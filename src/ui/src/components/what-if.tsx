import * as React from "react"
import { CircleCheckBig, PackageX, Search, Truck } from "lucide-react"

import { Fold } from "@/components/fold"
import { ErrorState } from "@/components/states"
import { Button } from "@/components/ui/button"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { api, offline, useApi, useAsOf, withAsOf, type WhatIf, type WhatIfChoices } from "@/lib/api"
import { count, day, units } from "@/lib/format"

/** The what-if lever (GET week/whatif, packline.packweek.whatif): one delivery due this week
 * comes some days late, and the store orders that then miss their ship date. Folded, so the
 * Orders page keeps its few words until Sam asks. Changes nothing in SCO. */
export function WhatIfLate() {
  const asof = useAsOf()
  const list = useApi<WhatIfChoices>(offline ? null : withAsOf("week/whatif", asof))
  const [pick, setPick] = React.useState("")
  const [days, setDays] = React.useState("1")
  const [res, setRes] = React.useState<WhatIf | null>(null)
  const [err, setErr] = React.useState<Error | null>(null)
  const [busy, setBusy] = React.useState(false)
  if (offline) return null
  // The deliveries a delay would hurt come first, then the rest by date.
  const choices = [...(list.data?.choices ?? [])].sort((a, b) => Number(!a.breaksAfter) - Number(!b.breaksAfter))
  const label = (c: WhatIfChoices["choices"][number]) =>
    `${day(c.date)} · ${c.supplier} · ${units(c.units)} units${c.breaksAfter ? " · orders need it" : ""}`
  const run = async () => {
    if (!pick) return
    setBusy(true)
    setErr(null)
    try {
      setRes(await api<WhatIf>(withAsOf(`week/whatif?arrival=${encodeURIComponent(pick)}&days=${days}`, asof)))
    } catch (e) {
      setErr(e as Error)
    } finally {
      setBusy(false)
    }
  }
  return (
    <Fold title="What if a delivery is late?" icon={<Truck className="size-5 shrink-0" aria-hidden />} heading="h2" className="rounded-xl border p-4">
      <div className="grid gap-4" data-what-if>
        {list.error && <ErrorState error={list.error} onRetry={list.reload} title="Could not load this week's deliveries" />}
        <div className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_10rem_auto] sm:items-end">
          <div className="grid min-w-0 gap-1.5">
            <Label htmlFor="whatif-delivery">Delivery</Label>
            <Select value={pick} onValueChange={(v) => (setPick(v), setRes(null))}>
              <SelectTrigger id="whatif-delivery" className="h-auto min-h-12 w-full min-w-0 text-left whitespace-normal *:data-[slot=select-value]:line-clamp-none *:data-[slot=select-value]:block">
                <SelectValue placeholder={list.loading ? "Loading…" : "Choose a delivery"} />
              </SelectTrigger>
              <SelectContent>
                {choices.map((c) => (
                  <SelectItem key={c.kind + c.id} value={c.id}>
                    {label(c)}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="grid gap-1.5">
            <Label htmlFor="whatif-days">Days late</Label>
            <Select value={days} onValueChange={(v) => (setDays(v), setRes(null))}>
              <SelectTrigger id="whatif-days" className="min-h-12 w-full">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {[1, 2, 3, 4, 5, 6, 7].map((n) => (
                  <SelectItem key={n} value={String(n)}>
                    {count(n, "day")}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <Button variant="outline" className="min-h-12" onClick={() => void run()} disabled={!pick || busy}>
            {busy ? <Spinner /> : <Search aria-hidden />} Show what fails
          </Button>
        </div>
        {err && <ErrorState error={err} onRetry={() => void run()} title="Could not work it out" />}
        {res && (
          <div role="status" className="grid gap-2" data-what-if-result>
            {res.orders.length === 0 ? (
              <p className="flex items-start gap-2">
                <CircleCheckBig className="mt-0.5 size-5 shrink-0" aria-hidden /> No store order fails: stock and other deliveries cover it.
              </p>
            ) : (
              <>
                <p className="flex items-start gap-2 font-medium">
                  <PackageX className="text-destructive mt-0.5 size-5 shrink-0" aria-hidden />
                  {count(res.orders.length, "store order")} would miss {res.orders.length === 1 ? "its" : "their"} ship date.
                </p>
                <ul aria-label="Store orders that would fail" className="grid gap-1" data-user-content>
                  {res.orders.map((o) => (
                    <li key={o.orderId}>
                      {o.customer}, ships {day(o.shipBy)}: waits on {o.partName}
                    </li>
                  ))}
                </ul>
              </>
            )}
            <p className="text-muted-foreground text-sm">A view only: nothing changes in SCO. It arrives {day(res.newDate)} instead.</p>
          </div>
        )}
      </div>
    </Fold>
  )
}

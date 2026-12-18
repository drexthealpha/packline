import { CalendarClock, ClockAlert, FileText, PackageCheck, PhoneOutgoing, TrendingUp, Truck } from "lucide-react"
import { CartesianGrid, Line, LineChart, XAxis, YAxis } from "recharts"

import { StandingBadge, Tone, onTimeLevel, type Level } from "@/components/badges"
import { CallPanel, ChaseList, poLines } from "@/components/call-panel"
import { EmptyState, ErrorState, TableSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { ScrollArea } from "@/components/ui/scroll-area"
import { Sheet, SheetContent, SheetDescription, SheetFooter, SheetHeader, SheetTitle } from "@/components/ui/sheet"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { useApi, useAsOf, useBoard, withAsOf, type Supplier, type SupplierDetail } from "@/lib/api"
import { TODAY, count, day, money, pct, poName, setPoNames, units, weekEnd } from "@/lib/format"

const weekly = {
  otifPct: { label: "On time in full %", color: "var(--chart-1)" },
} satisfies ChartConfig

function Stat({ label, value, level }: { label: string; value: React.ReactNode; level?: Level }) {
  return (
    <div className="rounded-lg border p-3">
      <div className="text-muted-foreground">{label}</div>
      <div className="text-xl font-semibold">
        <Tone level={level}>{value}</Tone>
      </div>
    </div>
  )
}

function Detail({ s, d }: { s: Supplier; d: SupplierDetail }) {
  const weeks = [...s.weeks].sort((a, b) => b.week - a.week).map((p) => ({ ...p, label: p.week === 0 ? "last 7 days" : `${p.week} wk before` }))
  return (
    <Tabs defaultValue="pos" className="gap-3">
      <TabsList className="w-full">
        <TabsTrigger value="pos">
          <FileText aria-hidden /> Orders still to ship <Badge variant="secondary" data-user-content>{d.openPOs.length}</Badge>
        </TabsTrigger>
        <TabsTrigger value="late">
          <ClockAlert aria-hidden /> Late <Badge variant="secondary" data-user-content>{d.late.length}</Badge>
        </TabsTrigger>
        <TabsTrigger value="weeks">
          <CalendarClock aria-hidden /> Weeks
        </TabsTrigger>
      </TabsList>
      <TabsContent value="pos">
        {/* First: what this supplier owes for this week's short parts, overdue (Monday's
            card 1 opens this sheet to chase it). */}
        <ChaseList supplierId={s.supplierId} />
        {d.overdueInTransit.length > 0 && (
          // Every one, oldest first, by PO and carrier: the plan's overdue line for this supplier,
          // before the open POs (they are late now).
          <div className="text-warning mb-3 grid gap-1" data-overdue>
            <p className="flex items-center gap-2">
              <Truck className="size-5 shrink-0" aria-hidden /> Past the PO date: <span data-user-content>{count(d.overdueInTransit.length, "shipment")}</span>
            </p>
            {/* Each with when it is likely in, from this supplier's own record: card 1's words.
                Named by carrier and days late; its PO and tracking numbers are in the call's list. */}
            <ul className="grid gap-1 pl-7" data-user-content data-overdue-odds>
              {d.overdueInTransit.map((t) => (
                <li key={t.shipmentId}>
                  {`${t.carrier ?? "A"} shipment, ${t.promised ? `new date ${day(t.promised)} from a call.` : (t.odds ?? `${count(t.daysLate, "day")} overdue.`)}`}
                </li>
              ))}
            </ul>
          </div>
        )}
        {d.forecast?.line && (
          <p className="text-muted-foreground mb-2 flex items-start gap-2" data-forecast data-user-content>
            <TrendingUp className="mt-0.5 size-4 shrink-0" aria-hidden /> {d.forecast.line}
          </p>
        )}
        {d.openPOs.length === 0 ? (
          <EmptyState icon={PackageCheck} title="No orders still to ship">
            Everything ordered from {s.name} has shipped.
          </EmptyState>
        ) : (
          <ul className="grid gap-2" aria-label="Purchase orders still owed, earliest due first" data-user-content>
            {d.openPOs.map((p) => (
              <li key={p.poId} className="grid gap-1 rounded-lg border p-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  {p.dueSoon ? (
                    <Badge variant="outline" data-status className="border-warning/40 bg-warning/15 text-warning">
                      <CalendarClock aria-hidden /> Due {day(p.requestedDeliveryDate)}
                    </Badge>
                  ) : (
                    <span className="flex items-center gap-1.5">
                      <CalendarClock className="text-muted-foreground size-4" aria-hidden /> Due {day(p.requestedDeliveryDate)}
                    </span>
                  )}
                  <span className="font-medium">{money(p.value)}</span>
                </div>
                <div>{poLines(p)}</div>
                <div className="text-muted-foreground flex flex-wrap items-center gap-1.5">
                  <FileText className="size-4" aria-hidden /> {poName(p.poId)}
                  {p.partShipped && p.unitsOrdered != null && p.unitsLeft != null && <span>· part-shipped: {units(p.unitsLeft)} of {units(p.unitsOrdered)} units still to ship</span>}
                  {p.promised ? (
                    <span data-promised>· new date from a call: {day(p.promised)}</span>
                  ) : p.forecast?.odds ? (
                    <span>· {p.forecast.odds}</span>
                  ) : (
                    p.forecast && p.forecast.daysLate > 0 && p.forecast.arrive && <span>· likely {day(p.forecast.arrive)} ({p.forecast.chanceLate}% late)</span>
                  )}
                </div>
              </li>
            ))}
          </ul>
        )}
      </TabsContent>
      <TabsContent value="late">
        {d.late.length === 0 ? (
          <EmptyState icon={PackageCheck} title="No late deliveries" />
        ) : (
          <Table aria-label="Late deliveries">
            <TableHeader>
              <TableRow>
                <TableHead>Delivered</TableHead>
                <TableHead>PO date</TableHead>
                <TableHead className="text-right">Days late</TableHead>
                <TableHead>Order</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {d.late.slice(0, 40).map((r) => (
                <TableRow key={r.shipmentId}>
                  <TableCell>{day(r.deliveredDate)}</TableCell>
                  <TableCell>{day(r.requestedDate)}</TableCell>
                  <TableCell className="text-right">
                    {r.daysLate > 3 ? (
                      <Badge variant="destructive" data-status>
                        <ClockAlert aria-hidden /> {r.daysLate}
                      </Badge>
                    ) : (
                      <Badge variant="secondary">{r.daysLate}</Badge>
                    )}
                  </TableCell>
                  <TableCell>{poName(r.poIds[0])}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
        {d.late.length > 40 && <p className="text-muted-foreground mt-2">Latest 40 of {d.late.length}.</p>}
      </TabsContent>
      <TabsContent value="weeks">
        <p className="text-muted-foreground mb-2">Share of the PO lines due each week that came on time in full.</p>
        <ChartContainer config={weekly} className="aspect-auto h-64 w-full">
          <LineChart data={weeks} margin={{ left: -16, right: 8 }} accessibilityLayer title="On time in full per week due, line chart">
            <CartesianGrid vertical={false} />
            <XAxis dataKey="label" tickLine={false} axisLine={false} interval="preserveStartEnd" minTickGap={24} />
            <YAxis domain={[0, 100]} tickLine={false} axisLine={false} width={48} />
            <ChartTooltip content={<ChartTooltipContent />} />
            <Line dataKey="otifPct" stroke="var(--color-otifPct)" strokeWidth={2} dot={false} connectNulls />
          </LineChart>
        </ChartContainer>
      </TabsContent>
    </Tabs>
  )
}

/** The supplier's sheet: its details, or (calling: true) the call itself in the same sheet. */
export function SupplierSheet({ supplier, calling, onCall, onBack, onClose }: { supplier: Supplier | undefined; calling?: boolean; onCall: () => void; onBack: () => void; onClose: () => void }) {
  const asof = useAsOf()
  const { data: b } = useBoard()
  const detail = useApi<SupplierDetail>(supplier ? withAsOf(`suppliers/${encodeURIComponent(supplier.supplierId)}`, asof) : null)
  const d = detail.data?.supplierId === supplier?.supplierId ? detail.data : undefined
  if (d?.poNames) setPoNames(d.poNames)
  return (
    <Sheet open={!!supplier} onOpenChange={(o) => !o && onClose()}>
      <SheetContent className="w-full gap-0 sm:max-w-xl">
        {supplier && calling && !asof && <CallPanel supplier={supplier} detail={d} onBack={onBack} onLogged={onClose} onSaved={detail.reload} />}
        {supplier && !(calling && !asof) && (
          <>
            <SheetHeader className="border-b">
              <SheetTitle className="flex items-center gap-2 pr-28 text-xl">
                <Truck className="size-5" aria-hidden /> <span data-user-content>{supplier.name}</span>
              </SheetTitle>
              <SheetDescription className="mt-3 flex flex-wrap items-center gap-2" asChild>
                {/* The standing and the advice are the board's, per supplier: data. */}
                <div data-user-content>
                <StandingBadge standing={supplier.standing} /> {supplier.advice}
                {supplier.callWhy && <span className="text-warning w-full" data-call-why>Call today: {supplier.callWhy}.</span>}
                </div>
              </SheetDescription>
            </SheetHeader>
            <ScrollArea className="min-h-0 flex-1">
              <div className="grid grid-cols-1 gap-4 p-4">
                <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,8rem),1fr))] gap-2" data-user-content>
                  <Stat label="On time in full, by the date asked" value={pct(supplier.otifPct)} level={onTimeLevel(supplier.otifPct)} />
                  {supplier.otifCommittedPct != null && <Stat label="On time in full, by the date promised" value={pct(supplier.otifCommittedPct)} />}
                  <Stat label="PO lines due" value={supplier.linesDue != null ? `${supplier.linesOtif} of ${supplier.linesDue} in` : "none"} />
                  <Stat label={`Orders to ship by ${weekEnd(b?.asof ?? TODAY)}`} value={supplier.openPOsDueSoon} level={supplier.openPOsDueSoon ? "warn" : undefined} />
                </div>
                {detail.error && <ErrorState error={detail.error} onRetry={detail.reload} />}
                {!d && !detail.error && <TableSkeleton rows={6} what={`${supplier.name}'s POs`} />}
                {d && <Detail s={supplier} d={d} />}
              </div>
            </ScrollArea>
            {!asof && (
              <SheetFooter className="border-t sm:flex-row sm:justify-end">
                <Button className="max-sm:w-full" onClick={onCall}>
                  <PhoneOutgoing aria-hidden /> Call <span data-user-content>{supplier.name}</span>
                </Button>
              </SheetFooter>
            )}
          </>
        )}
      </SheetContent>
    </Sheet>
  )
}

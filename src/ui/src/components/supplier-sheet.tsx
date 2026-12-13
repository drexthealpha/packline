import { CalendarClock, ClockAlert, FileText, PackageCheck, PhoneOutgoing, Truck } from "lucide-react"
import { CartesianGrid, Line, LineChart, XAxis, YAxis } from "recharts"

import { StandingBadge, Tone, onTimeLevel, type Level } from "@/components/badges"
import { CallDialog } from "@/components/call-dialog"
import { EmptyState, ErrorState, TableSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { ScrollArea } from "@/components/ui/scroll-area"
import { Sheet, SheetContent, SheetDescription, SheetFooter, SheetHeader, SheetTitle } from "@/components/ui/sheet"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { useApi, useAsOf, useBoard, withAsOf, type Supplier, type SupplierDetail } from "@/lib/api"
import { count, day, money, num1, pct, shortId, units } from "@/lib/format"

const weekly = {
  score: { label: "Score", color: "var(--chart-1)" },
  onTime: { label: "On time %", color: "var(--chart-2)" },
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
  const { data: b } = useBoard()
  const chase = (b?.week.atRisk ?? []).flatMap((r) =>
    r.cover.filter((c) => c.overdue && c.supplierId === s.supplierId).map((c) => ({ ...c, part: r.name })))
  const weeks = [...s.periods].sort((a, b) => b.week - a.week).map((p) => ({ ...p, label: p.week === 0 ? "this week" : `${p.week} wk ago` }))
  return (
    <Tabs defaultValue="pos" className="gap-3">
      <TabsList className="w-full">
        <TabsTrigger value="pos">
          <FileText aria-hidden /> Open POs <Badge variant="secondary">{d.openPOs.length}</Badge>
        </TabsTrigger>
        <TabsTrigger value="late">
          <ClockAlert aria-hidden /> Late <Badge variant="secondary">{d.late.length}</Badge>
        </TabsTrigger>
        <TabsTrigger value="weeks">
          <CalendarClock aria-hidden /> Weeks
        </TabsTrigger>
      </TabsList>
      <TabsContent value="pos">
        {/* First: what this supplier owes for this week's short parts, overdue (Monday's
            card 1 opens this sheet to chase it), from the same board. */}
        {chase.length > 0 && (
          <ul className="text-warning mb-3 grid gap-1" aria-label="To chase for this week's short parts" data-user-content data-chase>
            {chase.map((c) => (
              <li key={(c.shipmentId ?? "") + c.poId} className="flex items-start gap-2">
                <Truck className="mt-1 size-5 shrink-0" aria-hidden />
                {c.kind === "shipment"
                  ? `Chase ${c.carrier} shipment ${shortId(c.shipmentId ?? "")}: ${units(c.quantity)} ${c.part}, ETA ${day(c.date)} (${count(c.daysOverdue, "day")} overdue).`
                  : `Chase PO ${shortId(c.poId)}: ${units(c.quantity)} ${c.part}, due ${day(c.date)} (${count(c.daysOverdue, "day")} overdue).`}
              </li>
            ))}
          </ul>
        )}
        {d.openPOs.length === 0 ? (
          <EmptyState icon={PackageCheck} title="No open POs">
            Everything ordered from {s.name} has shipped.
          </EmptyState>
        ) : (
          <ul className="grid gap-2" aria-label="Open purchase orders, earliest due first" data-user-content>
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
                <div>{p.lines.map((l) => `${units(l.quantity)} × ${l.name}`).join(", ")}</div>
                <div className="text-muted-foreground flex items-center gap-1.5">
                  <FileText className="size-4" aria-hidden /> PO <span className="font-mono">{shortId(p.poId)}</span>
                </div>
              </li>
            ))}
          </ul>
        )}
        {d.overdueInTransit.length > 0 && (
          <p className="text-warning mt-3 flex items-center gap-2">
            <Truck className="size-5 shrink-0" aria-hidden /> {count(d.overdueInTransit.length, "shipment")} on the way and already past the PO date.
          </p>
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
                <TableHead>Shipment</TableHead>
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
                  <TableCell className="font-mono">{shortId(r.shipmentId)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
        {d.late.length > 40 && <p className="text-muted-foreground mt-2">Latest 40 of {d.late.length}.</p>}
      </TabsContent>
      <TabsContent value="weeks">
        <p className="text-muted-foreground mb-2">Score and on time % per week. Recent weeks count more.</p>
        <ChartContainer config={weekly} className="aspect-auto h-64 w-full">
          <LineChart data={weeks} margin={{ left: -16, right: 8 }} accessibilityLayer title="Score and on time per week, line chart">
            <CartesianGrid vertical={false} />
            <XAxis dataKey="label" tickLine={false} axisLine={false} interval="preserveStartEnd" minTickGap={24} />
            <YAxis domain={[0, 100]} tickLine={false} axisLine={false} width={48} />
            <ChartTooltip content={<ChartTooltipContent />} />
            <Line dataKey="score" stroke="var(--color-score)" strokeWidth={2} dot={false} connectNulls />
            <Line dataKey="onTime" stroke="var(--color-onTime)" strokeWidth={2} dot={false} strokeDasharray="4 4" connectNulls />
          </LineChart>
        </ChartContainer>
      </TabsContent>
    </Tabs>
  )
}

export function SupplierSheet({ supplier, onClose }: { supplier: Supplier | undefined; onClose: () => void }) {
  const asof = useAsOf()
  const detail = useApi<SupplierDetail>(supplier ? withAsOf(`suppliers/${encodeURIComponent(supplier.supplierId)}`, asof) : null)
  const d = detail.data?.supplierId === supplier?.supplierId ? detail.data : undefined
  return (
    <Sheet open={!!supplier} onOpenChange={(o) => !o && onClose()}>
      <SheetContent className="w-full gap-0 sm:max-w-xl">
        {supplier && (
          <>
            <SheetHeader className="border-b">
              <SheetTitle className="flex items-center gap-2 pr-28 text-xl">
                <Truck className="size-5" aria-hidden /> {supplier.name}
              </SheetTitle>
              <SheetDescription className="flex flex-wrap items-center gap-2" asChild>
                <div>
                <StandingBadge standing={supplier.standing} /> {supplier.advice}
                </div>
              </SheetDescription>
            </SheetHeader>
            <ScrollArea className="min-h-0 flex-1">
              <div className="grid grid-cols-1 gap-4 p-4">
                <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,8rem),1fr))] gap-2" data-user-content>
                  <Stat label="Score" value={num1(supplier.score)} />
                  <Stat label="On time" value={pct(supplier.onTimePct)} level={onTimeLevel(supplier.onTimePct)} />
                  <Stat label="vs committed" value={pct(supplier.onTimeVsCommittedPct)} />
                  <Stat label="POs due in 7 days" value={supplier.openPOsDueSoon} level={supplier.openPOsDueSoon ? "warn" : undefined} />
                </div>
                {detail.error && <ErrorState error={detail.error} onRetry={detail.reload} />}
                {!d && !detail.error && <TableSkeleton rows={6} what={`${supplier.name}'s POs`} />}
                {d && <Detail s={supplier} d={d} />}
              </div>
            </ScrollArea>
            {!asof && <SheetFooter className="border-t sm:flex-row sm:justify-end">
              <CallDialog
                supplier={supplier}
                detail={d}
                trigger={
                  <Button className="max-sm:w-full">
                    <PhoneOutgoing aria-hidden /> Call {supplier.name}
                  </Button>
                }
              />
            </SheetFooter>}
          </>
        )}
      </SheetContent>
    </Sheet>
  )
}

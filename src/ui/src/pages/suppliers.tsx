import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { CalendarClock, ChartColumn, Filter, PanelRightOpen, PhoneCall, PhoneOutgoing, Truck } from "lucide-react"
import { Bar, BarChart, CartesianGrid, ReferenceLine, XAxis, YAxis } from "recharts"
import { useLocation, useNavigate, useParams } from "react-router"

import { StandingBadge, Tone, onTimeLevel } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { SupplierSheet } from "@/components/supplier-sheet"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartLegend, ChartLegendContent, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Progress } from "@/components/ui/progress"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { useAsOf, useBoard, type Supplier } from "@/lib/api"
import { useIsMobile } from "@/hooks/use-mobile"
import { TERMS, TODAY, logged, money, pct, units, weekEnd } from "@/lib/format"
import { NextStep } from "@/components/next-step"
import { WrapTick } from "@/components/wrap-tick"

const chartConfig = {
  otifPct: { label: "OTIF", color: "var(--chart-1)" },
} satisfies ChartConfig

function OtifChart({ suppliers }: { suppliers: Supplier[] }) {
  const mobile = useIsMobile()
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <ChartColumn className="size-5" aria-hidden /> OTIF per supplier
        </CardTitle>
        <CardDescription>PO lines due that came in full by the PO date. Dashed line: 80%.</CardDescription>
      </CardHeader>
      <CardContent data-user-content>
        <ChartContainer config={chartConfig} className="aspect-auto h-96 w-full">
          <BarChart data={suppliers} layout="vertical" margin={{ left: 0, right: 12 }} accessibilityLayer title="OTIF per supplier, bar chart" desc="Per supplier: share of PO lines due that came on time in full, by the PO's requested date (the date overdue counts from too).">
            <CartesianGrid horizontal={false} />
            <YAxis dataKey="name" type="category" tickLine={false} axisLine={false} width={mobile ? 116 : 220} interval={0} tick={<WrapTick chars={mobile ? 12 : 24} />} />
            <XAxis type="number" domain={[0, 100]} ticks={[0, 50, 100]} tickLine={false} axisLine={false} tickFormatter={(v) => `${v}%`} />
            <ChartTooltip content={<ChartTooltipContent labelKey="name" />} />
            <ChartLegend content={<ChartLegendContent />} />
            <ReferenceLine x={80} stroke="var(--destructive)" strokeDasharray="4 4" />
            <Bar dataKey="otifPct" fill="var(--color-otifPct)" radius={4} />
          </BarChart>
        </ChartContainer>
      </CardContent>
    </Card>
  )
}

export default function SuppliersPage() {
  const { data: b, error, loading, reload } = useBoard()
  const { id } = useParams()
  const navigate = useNavigate()
  const [standing, setStanding] = React.useState("all")
  const open = b?.suppliers.find((s) => s.supplierId === id)
  // /suppliers/:id/call: the call, in the supplier's sheet.
  const calling = useLocation().pathname.endsWith("/call")
  // The plan's call list (board.CALL_RULE, callRank), in its order, less those called today.
  // Calls are for today, not in a preview.
  const preview = useAsOf()
  // Lowest on time so far: the dashboard's "Worst on time so far".
  const worst = b?.suppliers.filter((s) => s.otifPct != null).reduce<(typeof b.suppliers)[number] | undefined>((w, s) => (!w || s.otifPct! < w.otifPct! ? s : w), undefined)
  const toCall = preview ? undefined : b?.suppliers.filter((s) => s.callRank && !s.called).sort((a, c) => a.callRank! - c.callRank!)[0]
  // The table in the same order as the call list: those still to call today by their place on
  // it, under their reason's heading, then the rest, lowest on time first. A column header
  // click sorts it another way.
  const ordered = React.useMemo(
    () => {
      const rank = (s: Supplier) => (s.callRank && !s.called ? s.callRank : 99)
      return (b?.suppliers ?? []).slice().sort((a, c) => rank(a) - rank(c) || (a.otifPct ?? 101) - (c.otifPct ?? 101))
    },
    [b?.suppliers],
  )

  const columns = React.useMemo<ColumnDef<Supplier, unknown>[]>(
    () => [
      {
        accessorKey: "name",
        meta: { label: "Supplier", className: "whitespace-normal" },
        enableHiding: false,
        header: ({ column }) => <SortHeader column={column} title="Supplier" />,
        cell: ({ row }) => (
          <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
            <span className="font-medium">{row.original.name}</span>
            {row.original.callWhy && !row.original.called && (
              <span className="text-warning flex w-full items-start gap-1 text-sm" data-call-why data-user-content>
                <PhoneOutgoing className="mt-0.5 size-4 shrink-0" aria-hidden /> {row.original.callGroup === "chase" ? "Chase today" : "Review"}: {row.original.callWhy}
              </span>
            )}
            {!row.original.called && !!row.original.answered && (
              <Badge variant="outline" data-status data-answered>
                <PhoneCall aria-hidden /> {row.original.answered} of {row.original.asked} answered
              </Badge>
            )}
            {row.original.called && row.original.lastCall && (
              <Tooltip>
                <TooltipTrigger asChild>
                  <Badge variant="secondary" data-status>
                    <PhoneCall aria-hidden /> {row.original.asked && (row.original.answered ?? 0) >= row.original.asked ? `Called: all ${row.original.asked} answered` : "Called"}
                  </Badge>
                </TooltipTrigger>
                <TooltipContent>
                  Logged in SCO {logged(row.original.lastCall.when)}
                  {row.original.lastCall.note ? `: ${row.original.lastCall.note}` : ""}
                </TooltipContent>
              </Tooltip>
            )}
          </div>
        ),
      },
      {
        accessorKey: "standing",
        meta: { label: "Standing" },
        header: "Standing",
        filterFn: "equalsString",
        cell: ({ row }) => <StandingBadge standing={row.original.standing} />,
      },
      {
        accessorKey: "otifPct",
        meta: { label: "OTIF" },
        header: ({ column }) => <SortHeader column={column} title="OTIF" />,
        cell: ({ row }) => (
          <div className="flex min-w-36 items-center gap-2">
            <Progress value={row.original.otifPct ?? 0} className="h-2" aria-label={`OTIF ${pct(row.original.otifPct)}`} />
            <Tone level={onTimeLevel(row.original.otifPct)} className="w-20 justify-end font-medium">
              {pct(row.original.otifPct)}
            </Tone>
          </div>
        ),
      },
      {
        accessorKey: "lateDeliveries",
        meta: { label: "Late", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Late" align="right" />,
        cell: ({ row }) => `${row.original.lateDeliveries} / ${row.original.delivered}`,
      },
      {
        accessorKey: "avgDaysLate",
        meta: { label: "Avg days late", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Avg days late" align="right" />,
      },
      {
        accessorKey: "openPOsDueSoon",
        meta: { label: "Still to ship", className: "text-right whitespace-normal" },
        header: ({ column }) => <SortHeader column={column} title="Still to ship" align="right" />,
        cell: ({ row }) =>
          row.original.openPOsDueSoon ? (
            <Tooltip>
              <TooltipTrigger asChild>
                <Badge variant="outline" data-status className="border-warning/40 bg-warning/15 text-warning">
                  <CalendarClock aria-hidden /> {row.original.openPOsDueSoon} {row.original.openPOsDueSoon === 1 ? "order" : "orders"}
                </Badge>
              </TooltipTrigger>
              <TooltipContent>
                {units(row.original.unitsOwedSoon ?? 0)} units, {money(row.original.openPOValueDueSoon)} still to ship
                {row.original.partShippedDueSoon ? `; ${row.original.partShippedDueSoon} part-shipped` : ""}
              </TooltipContent>
            </Tooltip>
          ) : (
            <span className="text-muted-foreground">None</span>
          ),
      },
      {
        id: "actions",
        enableHiding: false,
        header: () => <span className="sr-only">Actions</span>,
        cell: ({ row }) => (
          <div className="flex justify-end gap-2" onClick={(e) => e.stopPropagation()} onKeyDown={(e) => e.stopPropagation()}>
            {!preview && (
              <Button size="sm" variant="outline" aria-label={`Call ${row.original.name}`} onClick={() => navigate(`/suppliers/${row.original.supplierId}/call`)}>
                <PhoneOutgoing aria-hidden /> <span>Call</span>
              </Button>
            )}
            <Button size="sm" variant="outline" aria-label={`Details of ${row.original.name}`} onClick={() => navigate(`/suppliers/${row.original.supplierId}`)}>
              <PanelRightOpen aria-hidden /> <span>Details</span>
            </Button>
          </div>
        ),
      },
    ],
    [navigate, preview],
  )

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Truck} title="Suppliers" description={b?.callOrder ?? "Chase today comes first, then review."} />
      {toCall && (
        <NextStep
          icon={PhoneOutgoing}
          action={
            <Button data-primary className="max-sm:w-full" onClick={() => navigate(`/suppliers/${toCall.supplierId}/call`)}>
              <PhoneOutgoing aria-hidden /> Call <span data-user-content>{toCall.name}</span>
            </Button>
          }
        >
          {/* Why, from the board's one call rule; the button names the supplier. */}
          Call this supplier first. Why: <span data-user-content>{toCall.callWhy}</span>.
          {worst && worst.supplierId !== toCall.supplierId && (
            // The dashboard names the worst on time; this line says why the call list starts elsewhere.
            <span className="text-muted-foreground block text-sm" data-call-vs-worst>
              Worst on time so far: <span data-user-content>{worst.name}</span>, {pct(worst.otifPct)}. Overdue short items go first.
            </span>
          )}
        </NextStep>
      )}
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <Loading what="the board" tiles={0} cards={2} />}
      {b && b.suppliers.length === 0 && <EmptyState icon={Truck} title="No suppliers in SCO yet" />}
      {b && b.suppliers.length > 0 && (
        <>
          <Card>
            <CardHeader>
              <CardTitle>On time in full</CardTitle>
              {/* What OTIF and the standing words mean, where they first appear. */}
              {/* On a phone the definition is one tap away, under "How OTIF and standings work". */}
              <CardDescription data-legend className="max-sm:hidden">
                {TERMS.otif}
              </CardDescription>

              {/* The standing and call rules in full, folded: the table says the result. */}
              <details className="text-muted-foreground" data-score-rule>
                <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">How OTIF and standings work</summary>
                <p className="max-w-[75ch]" data-user-content>
                  {b.standingRule}
                  {b.callRule ? ` ${b.callRule}` : ""}
                </p>
              </details>
            </CardHeader>
            <CardContent>
              <DataTable
                caption="Supplier scorecard"
                columns={columns}
                data={ordered}
                searchColumns={["name"]}
                searchPlaceholder="Find a supplier"
                // Late counts are in the call dialog and the details; hidden here so Call and
                // Details stay in the card at 1280 px (Columns brings them back).
                initialHidden={["lateDeliveries", "avgDaysLate"]}
                columnFilters={standing === "all" ? [] : [{ id: "standing", value: standing }]}
                onRowClick={(s) => navigate(`/suppliers/${s.supplierId}`)}
                // A heading over each reason on the call list, so the order explains itself:
                // chase today (an overdue shipment of a short item) before review (lowest on time).
                groupOf={(s) => (s.callGroup && !s.called ? b.callGroups?.[s.callGroup] : b.suppliers.some((x) => x.callGroup && !x.called) ? "The rest: lowest on time first" : undefined)}
                rowLabel={(s) => `${s.name}, open the details`}
                emptyText="No supplier matches."
                toolbar={
                  <Select value={standing} onValueChange={setStanding}>
                    <SelectTrigger className="min-w-48" aria-label="Filter by standing">
                      <Filter className="text-muted-foreground" aria-hidden />
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      <SelectItem value="all">All</SelectItem>
                      <SelectItem value="Very poor">Very poor</SelectItem>
                      <SelectItem value="Poor">Poor</SelectItem>
                      <SelectItem value="Watch">Watch</SelectItem>
                      <SelectItem value="Reliable">Reliable</SelectItem>
                    </SelectContent>
                  </Select>
                }
              />
              {/* What the "Still to ship" column counts, next to the table: a call answers the
                  questions, but the orders still have to come. */}
              <p className="text-muted-foreground mt-3" data-legend-ship>
                Still to ship: orders due by {weekEnd(b.asof ?? TODAY)}.
              </p>
            </CardContent>
          </Card>
          <OtifChart suppliers={b.suppliers} />
        </>
      )}
      <SupplierSheet
        supplier={open}
        calling={calling}
        onCall={() => open && navigate(`/suppliers/${open.supplierId}/call`)}
        onBack={() => open && navigate(`/suppliers/${open.supplierId}`)}
        onClose={() => navigate("/suppliers")}
      />
    </div>
  )
}

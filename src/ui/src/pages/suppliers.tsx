import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { ChartColumn, Filter, PanelRightOpen, PhoneCall, PhoneOutgoing, Truck } from "lucide-react"
import { Bar, BarChart, CartesianGrid, ReferenceLine, XAxis, YAxis } from "recharts"
import { useNavigate, useParams } from "react-router"

import { StandingBadge, onTimeTone } from "@/components/badges"
import { CallDialog } from "@/components/call-dialog"
import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { SupplierSheet } from "@/components/supplier-sheet"
import { EmptyState, ErrorState, PageSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartLegend, ChartLegendContent, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Progress } from "@/components/ui/progress"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { useBoard, type Supplier } from "@/lib/api"
import { useCalls } from "@/lib/calls"
import { money } from "@/lib/format"

const chartConfig = {
  onTimePct: { label: "vs PO date", color: "var(--chart-1)" },
  onTimeVsCommittedPct: { label: "vs committed date", color: "var(--chart-5)" },
} satisfies ChartConfig

function OnTimeChart({ suppliers }: { suppliers: Supplier[] }) {
  const data = suppliers.map((s) => ({ ...s, short: s.name.length > 16 ? s.name.slice(0, 15) + "…" : s.name }))
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <ChartColumn className="size-5" aria-hidden /> On time per supplier
        </CardTitle>
        <CardDescription>Share of deliveries on or before the date asked for. The line marks 80%.</CardDescription>
      </CardHeader>
      <CardContent>
        <ChartContainer config={chartConfig} className="aspect-auto h-80 w-full">
          <BarChart data={data} layout="vertical" margin={{ left: 0, right: 12 }} accessibilityLayer>
            <CartesianGrid horizontal={false} />
            <YAxis dataKey="short" type="category" tickLine={false} axisLine={false} width={160} />
            <XAxis type="number" domain={[0, 100]} tickLine={false} axisLine={false} tickFormatter={(v) => `${v}%`} />
            <ChartTooltip content={<ChartTooltipContent labelKey="name" />} />
            <ChartLegend content={<ChartLegendContent />} />
            <ReferenceLine x={80} stroke="var(--destructive)" strokeDasharray="4 4" />
            <Bar dataKey="onTimePct" fill="var(--color-onTimePct)" radius={4} />
            <Bar dataKey="onTimeVsCommittedPct" fill="var(--color-onTimeVsCommittedPct)" radius={4} />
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
  const calls = useCalls()
  const [standing, setStanding] = React.useState("all")
  const open = b?.suppliers.find((s) => s.supplierId === id)

  const columns = React.useMemo<ColumnDef<Supplier, unknown>[]>(
    () => [
      {
        accessorKey: "name",
        meta: { label: "Supplier" },
        enableHiding: false,
        header: ({ column }) => <SortHeader column={column} title="Supplier" />,
        cell: ({ row }) => (
          <div className="flex items-center gap-2">
            <span className="font-medium">{row.original.name}</span>
            {calls[row.original.supplierId] && (
              <Tooltip>
                <TooltipTrigger asChild>
                  <Badge variant="secondary">
                    <PhoneCall aria-hidden /> Called
                  </Badge>
                </TooltipTrigger>
                <TooltipContent>Logged {new Date(calls[row.original.supplierId]).toLocaleString("en-GB")}</TooltipContent>
              </Tooltip>
            )}
          </div>
        ),
      },
      {
        accessorKey: "score",
        meta: { label: "Score", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Score" align="right" />,
        cell: ({ getValue }) => <span className="font-medium">{getValue() as number}</span>,
      },
      {
        accessorKey: "standing",
        meta: { label: "Standing" },
        header: "Standing",
        filterFn: "equalsString",
        cell: ({ row }) => <StandingBadge standing={row.original.standing} />,
      },
      {
        accessorKey: "onTimePct",
        meta: { label: "On time" },
        header: ({ column }) => <SortHeader column={column} title="On time" />,
        cell: ({ row }) => (
          <div className="flex min-w-36 items-center gap-2">
            <Progress value={row.original.onTimePct ?? 0} className="h-2" aria-label={`On time ${row.original.onTimePct}%`} />
            <span className={`w-14 text-right font-medium ${onTimeTone(row.original.onTimePct)}`}>{row.original.onTimePct}%</span>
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
        meta: { label: "POs due in 7 d", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="POs due in 7 d" align="right" />,
        cell: ({ row }) =>
          row.original.openPOsDueSoon ? (
            <Tooltip>
              <TooltipTrigger asChild>
                <Badge variant="outline" className="border-warning/40 bg-warning/15 text-warning">
                  {row.original.openPOsDueSoon}
                </Badge>
              </TooltipTrigger>
              <TooltipContent>{money(row.original.openPOValueDueSoon)} not shipped yet</TooltipContent>
            </Tooltip>
          ) : (
            <span className="text-muted-foreground">0</span>
          ),
      },
      {
        id: "actions",
        enableHiding: false,
        header: () => <span className="sr-only">Actions</span>,
        cell: ({ row }) => (
          <div className="flex justify-end gap-1" onClick={(e) => e.stopPropagation()} onKeyDown={(e) => e.stopPropagation()}>
            <CallDialog
              supplier={row.original}
              trigger={
                <Button size="sm" variant={row.original.openPOsDueSoon ? "default" : "outline"} aria-label={`Call ${row.original.name}`}>
                  <PhoneOutgoing /> <span className="max-md:sr-only">Call</span>
                </Button>
              }
            />
            <Tooltip>
              <TooltipTrigger asChild>
                <Button size="icon" variant="ghost" aria-label={`Open ${row.original.name}`} onClick={() => navigate(`/suppliers/${row.original.supplierId}`)}>
                  <PanelRightOpen />
                </Button>
              </TooltipTrigger>
              <TooltipContent>Late deliveries and open POs</TooltipContent>
            </Tooltip>
          </div>
        ),
      },
    ],
    [calls, navigate],
  )

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Truck} title="Suppliers" description="Whom to call: score, standing and on time against the date on the PO. Worst first." />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <PageSkeleton tiles={0} cards={2} />}
      {b && b.suppliers.length === 0 && <EmptyState icon={Truck} title="No suppliers in SCO yet" />}
      {b && b.suppliers.length > 0 && (
        <>
          <Card>
            <CardHeader>
              <CardTitle>Scorecard</CardTitle>
              <CardDescription>Select a row for its late deliveries and open POs. Score: on time and on time in full, weekly, recent weeks weigh more.</CardDescription>
            </CardHeader>
            <CardContent>
              <DataTable
                caption="Supplier scorecard"
                columns={columns}
                data={b.suppliers}
                searchColumns={["name"]}
                searchPlaceholder="Find a supplier"
                initialSorting={[{ id: "score", desc: false }]}
                columnFilters={standing === "all" ? [] : [{ id: "standing", value: standing }]}
                onRowClick={(s) => navigate(`/suppliers/${s.supplierId}`)}
                rowLabel={(s) => `${s.name}, open details`}
                emptyText="No supplier matches."
                toolbar={
                  <Select value={standing} onValueChange={setStanding}>
                    <SelectTrigger className="w-44" aria-label="Filter by standing">
                      <Filter className="text-muted-foreground" aria-hidden />
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      <SelectItem value="all">All standings</SelectItem>
                      <SelectItem value="Very poor">Very poor</SelectItem>
                      <SelectItem value="Poor">Poor</SelectItem>
                      <SelectItem value="Average">Average</SelectItem>
                      <SelectItem value="Excellent">Excellent</SelectItem>
                    </SelectContent>
                  </Select>
                }
              />
            </CardContent>
          </Card>
          <OnTimeChart suppliers={b.suppliers} />
        </>
      )}
      <SupplierSheet supplier={open} onClose={() => navigate("/suppliers")} />
    </div>
  )
}

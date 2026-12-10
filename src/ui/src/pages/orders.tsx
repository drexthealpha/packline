import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { ChartBar, CircleCheckBig, Clock, DollarSign, Gift, ShoppingCart, Store } from "lucide-react"
import { Bar, BarChart, CartesianGrid, LabelList, XAxis, YAxis } from "recharts"

import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, PageSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { useBoard, type LateOrder } from "@/lib/api"
import { day, money, money0, shortId, units } from "@/lib/format"

const revenueConfig = { revenue: { label: "Revenue", color: "var(--chart-1)" } } satisfies ChartConfig

export default function OrdersPage() {
  const { data: b, error, loading, reload } = useBoard()
  const [customer, setCustomer] = React.useState("all")
  const customers = React.useMemo(() => [...new Set(b?.lateSalesOrders.orders.map((o) => o.customerId))].sort(), [b])

  const columns = React.useMemo<ColumnDef<LateOrder, unknown>[]>(
    () => [
      { accessorKey: "orderId", meta: { label: "Order" }, enableHiding: false, header: "Order", cell: ({ getValue }) => <span className="font-mono">{shortId(getValue() as string)}</span> },
      {
        accessorKey: "customerId",
        meta: { label: "Store" },
        filterFn: "equalsString",
        header: ({ column }) => <SortHeader column={column} title="Store" />,
        cell: ({ getValue }) => (
          <span className="flex items-center gap-1.5">
            <Store className="text-muted-foreground size-4" aria-hidden /> {getValue() as string}
          </span>
        ),
      },
      { accessorKey: "status", meta: { label: "Status" }, header: "Status", cell: ({ getValue }) => <Badge variant="secondary">{getValue() === "PartialShip" ? "Part shipped" : (getValue() as string)}</Badge> },
      { accessorKey: "committedShipDate", meta: { label: "Promised ship" }, header: ({ column }) => <SortHeader column={column} title="Promised ship" />, cell: ({ getValue }) => day(getValue() as string) },
      {
        accessorKey: "daysLate",
        meta: { label: "Days late", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Days late" align="right" />,
        cell: ({ getValue }) => <Badge variant={(getValue() as number) >= 5 ? "destructive" : "outline"}>{getValue() as number}</Badge>,
      },
      { accessorKey: "value", meta: { label: "Value", className: "text-right" }, header: ({ column }) => <SortHeader column={column} title="Value" align="right" />, cell: ({ getValue }) => money(getValue() as number) },
    ],
    [],
  )

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={ShoppingCart} title="Orders" description="Store orders past the ship date promised, and what each basket has brought in." />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <PageSkeleton tiles={0} cards={2} />}
      {b && (
        <>
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Clock className="text-warning size-5" aria-hidden /> Late store orders
              </CardTitle>
              <CardDescription>
                Open or part shipped, promised ship date passed: {b.lateSalesOrders.count} orders, {money(b.lateSalesOrders.value)}. Most overdue first.
              </CardDescription>
            </CardHeader>
            <CardContent>
              {b.lateSalesOrders.count === 0 ? (
                <EmptyState icon={CircleCheckBig} title="No store order is late" />
              ) : (
                <DataTable
                  caption="Late store orders"
                  columns={columns}
                  data={b.lateSalesOrders.orders}
                  searchColumns={["orderId", "customerId"]}
                  searchPlaceholder="Find an order or store"
                  initialSorting={[{ id: "daysLate", desc: true }]}
                  pageSize={10}
                  columnFilters={customer === "all" ? [] : [{ id: "customerId", value: customer }]}
                  emptyText="No late order for that store."
                  toolbar={
                    <Select value={customer} onValueChange={setCustomer}>
                      <SelectTrigger className="w-44" aria-label="Filter by store">
                        <Store className="text-muted-foreground" aria-hidden />
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all">All stores</SelectItem>
                        {customers.map((c) => (
                          <SelectItem key={c} value={c}>
                            {c}
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  }
                />
              )}
            </CardContent>
          </Card>
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <ChartBar className="size-5" aria-hidden /> Revenue booked by basket
              </CardTitle>
              <CardDescription>Store order lines placed up to {day(b.asof)}.</CardDescription>
              <CardAction>
                <Badge variant="secondary" className="text-base">
                  <DollarSign aria-hidden /> {money0(b.revenue.total)}
                </Badge>
              </CardAction>
            </CardHeader>
            <CardContent>
              {b.revenue.products.length === 0 ? (
                <EmptyState icon={Gift} title="No revenue booked yet" />
              ) : (
                <ChartContainer config={revenueConfig} className="aspect-auto h-96 w-full">
                  <BarChart data={b.revenue.products} layout="vertical" margin={{ left: 0, right: 56 }} accessibilityLayer>
                    <CartesianGrid horizontal={false} />
                    <YAxis dataKey="name" type="category" tickLine={false} axisLine={false} width={170} tickFormatter={(v: string) => (v.length > 18 ? v.slice(0, 17) + "…" : v)} />
                    <XAxis type="number" hide />
                    <ChartTooltip content={<ChartTooltipContent formatter={(v, _n, p) => `${money(Number(v))} from ${units(p.payload.units)} baskets`} />} />
                    <Bar dataKey="revenue" fill="var(--color-revenue)" radius={4}>
                      <LabelList dataKey="revenue" position="right" formatter={(v: unknown) => `$${Math.round(Number(v) / 1000)}k`} className="fill-foreground" />
                    </Bar>
                  </BarChart>
                </ChartContainer>
              )}
            </CardContent>
          </Card>
        </>
      )}
    </div>
  )
}

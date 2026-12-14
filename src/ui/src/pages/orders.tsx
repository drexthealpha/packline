import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { ChartBar, CircleCheckBig, Clock, DollarSign, Gift, PackageX, ShoppingCart, Store } from "lucide-react"
import { Bar, BarChart, CartesianGrid, LabelList, XAxis, YAxis } from "recharts"

import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartLegend, ChartLegendContent, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { useBoard, type LateOrder } from "@/lib/api"
import { count, day, money, money0, shortId, units } from "@/lib/format"
import { useIsMobile } from "@/hooks/use-mobile"
import { WrapTick, wrappedChartHeight } from "@/components/wrap-tick"

const revenueConfig = {
  revenue: { label: "Booked", color: "var(--chart-1)" },
  shipped: { label: "Shipped", color: "var(--chart-5)" },
} satisfies ChartConfig

export default function OrdersPage() {
  const { data: b, error, loading, reload } = useBoard()
  const [customer, setCustomer] = React.useState("all")
  const mobile = useIsMobile()
  const store = (o: LateOrder) => o.customer ?? o.customerId
  const customers = React.useMemo(() => [...new Set(b?.lateSalesOrders.orders.map((o) => o.customer ?? o.customerId))].sort(), [b])
  const shown = b?.lateSalesOrders.orders.filter((o) => customer === "all" || store(o) === customer) ?? []

  const columns = React.useMemo<ColumnDef<LateOrder, unknown>[]>(
    () => [
      { accessorKey: "orderId", meta: { label: "Order" }, enableHiding: false, header: "Order", cell: ({ getValue }) => <span className="font-mono">{shortId(getValue() as string)}</span> },
      {
        id: "store",
        accessorFn: (o) => o.customer ?? o.customerId,
        meta: { label: "Store" },
        filterFn: "equalsString",
        header: ({ column }) => <SortHeader column={column} title="Store" />,
        cell: ({ getValue }) => (
          <span className="flex items-center gap-1.5">
            <Store className="text-muted-foreground size-4" aria-hidden /> {getValue() as string}
          </span>
        ),
      },
      {
        // What holds it up (board.hold_ups): its basket, and the part of it short on the shelf.
        id: "held",
        accessorFn: (o) => (o.short ?? []).map((p) => p.name).join(", "),
        meta: { label: "Held up by", className: "whitespace-normal" },
        header: ({ column }) => <SortHeader column={column} title="Held up by" />,
        cell: ({ row }) => (
          <span className="grid gap-0.5">
            <span>{(row.original.baskets ?? []).map((k) => (k.units === 1 ? k.name : `${units(k.units)} × ${k.name}`)).join(", ")}</span>
            {row.original.short?.length ? (
              <span className="text-destructive flex items-start gap-1 text-sm">
                <PackageX className="mt-0.5 size-4 shrink-0" aria-hidden /> Short: {row.original.short.map((p) => p.name).join(", ")}
              </span>
            ) : (
              <span className="text-muted-foreground text-sm">Every part on the shelf</span>
            )}
          </span>
        ),
      },
      { accessorKey: "status", meta: { label: "Status" }, header: "Status", cell: ({ getValue }) => <Badge variant="secondary">{getValue() === "PartialShip" ? "Part shipped" : (getValue() as string)}</Badge> },
      { accessorKey: "committedShipDate", meta: { label: "Promised ship" }, header: ({ column }) => <SortHeader column={column} title="Promised ship" />, cell: ({ getValue }) => day(getValue() as string) },
      {
        accessorKey: "daysLate",
        meta: { label: "Days late", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Days late" align="right" />,
        cell: ({ getValue }) =>
          (getValue() as number) >= 5 ? (
            <Badge variant="destructive" data-status>
              <Clock aria-hidden /> {getValue() as number}
            </Badge>
          ) : (
            <Badge variant="outline">{getValue() as number}</Badge>
          ),
      },
      { accessorKey: "unshipped", meta: { label: "Unshipped", className: "text-right" }, header: ({ column }) => <SortHeader column={column} title="Unshipped" align="right" />, cell: ({ getValue }) => money(getValue() as number) },
    ],
    [],
  )

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={ShoppingCart} title="Orders" description="Late store orders, and revenue by basket." />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <Loading what="the board" tiles={0} cards={2} />}
      {b && (
        <>
          <Card>
            <CardHeader>
              {/* On a phone the page title and the line below say it (few words on a first screen). */}
              <CardTitle className="flex items-center gap-2 max-sm:sr-only">
                <Clock className="text-warning size-5" aria-hidden /> Late store orders
              </CardTitle>
              <CardDescription>
                <span data-user-content>{shown.length}</span> late {shown.length === 1 ? "order" : "orders"}
                {customer === "all" ? "" : <> for <span data-user-content>{customer}</span></>}, <span data-user-content>{money(shown.reduce((t, o) => t + o.unshipped, 0))}</span> unshipped.
                {b.lateSalesOrders.heldByStock != null && customer === "all" ? (
                  <span data-held>
                    {" "}<span data-user-content>{b.lateSalesOrders.heldByStock}</span> wait on a part short on the shelf<span className="max-sm:hidden">; the rest have every part</span>.
                  </span>
                ) : null}
                <span className="max-sm:hidden"> Most overdue first.</span>
                {b.lateSalesOrders.shippedInFull ? (
                  <span data-shipped-in-full>
                    {" "}Not counted: <span data-user-content>{b.lateSalesOrders.shippedInFull}</span> shipped in full<span className="max-sm:hidden">, status not updated</span>.
                  </span>
                ) : null}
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
                  searchColumns={["orderId", "store"]}
                  searchPlaceholder="Find an order or store"
                  primarySearch
                  initialSorting={[{ id: "daysLate", desc: true }]}
                  // Status is in the order's row data; hidden so "Held up by" fits at 1280 px (Columns brings it back).
                  initialHidden={["status"]}
                  pageSize={10}
                  columnFilters={customer === "all" ? [] : [{ id: "store", value: customer }]}
                  emptyText="No late order for that store."
                  toolbar={
                    <Select value={customer} onValueChange={setCustomer}>
                      <SelectTrigger className="min-w-48" aria-label="Filter by store">
                        <Store className="text-muted-foreground" aria-hidden />
                        <SelectValue />
                      </SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all">All</SelectItem>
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
                <ChartBar className="size-5" aria-hidden /> Revenue by basket
              </CardTitle>
              <CardDescription className="max-sm:hidden">Store orders placed up to {day(b.asof)}; booked includes open orders.</CardDescription>
              <CardAction className="grid justify-items-end gap-1">
                <Badge variant="secondary" className="text-base">
                  <DollarSign aria-hidden /> {money0(b.revenue.total)} booked
                </Badge>
                <Badge variant="outline" className="text-base">
                  <DollarSign aria-hidden /> {money0(b.revenue.shipped)} shipped
                </Badge>
              </CardAction>
            </CardHeader>
            <CardContent>
              {b.revenue.products.length === 0 ? (
                <EmptyState icon={Gift} title="No revenue booked yet" />
              ) : (
                <ChartContainer
                  config={revenueConfig}
                  className="aspect-auto w-full"
                  style={{ height: wrappedChartHeight(b.revenue.products.map((p) => p.name), mobile ? 12 : 24) }}
                  data-user-content
                >
                  <BarChart data={b.revenue.products} layout="vertical" margin={{ left: 0, right: 64 }} accessibilityLayer title="Revenue booked and shipped by basket, bar chart">
                    <CartesianGrid horizontal={false} />
                    <YAxis dataKey="name" type="category" tickLine={false} axisLine={false} width={mobile ? 120 : 220} interval={0} tick={<WrapTick chars={mobile ? 12 : 24} />} />
                    <XAxis type="number" hide />
                    <ChartTooltip
                      content={<ChartTooltipContent formatter={(v, n, p) => (n === "revenue" ? `Booked ${money(Number(v))} from ${count(p.payload.units, "basket")}` : `Shipped ${money(Number(v))}`)} />}
                    />
                    <ChartLegend content={<ChartLegendContent />} />
                    <Bar dataKey="revenue" fill="var(--color-revenue)" radius={4}>
                      <LabelList dataKey="revenue" position="right" formatter={(v: unknown) => `$${Math.round(Number(v) / 1000)}k`} className="fill-foreground" />
                    </Bar>
                    <Bar dataKey="shipped" fill="var(--color-shipped)" radius={4}>
                      <LabelList dataKey="shipped" position="right" formatter={(v: unknown) => `$${Math.round(Number(v) / 1000)}k`} className="fill-foreground" />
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

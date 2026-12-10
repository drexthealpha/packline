import * as React from "react"
import { zodResolver } from "@hookform/resolvers/zod"
import type { ColumnDef } from "@tanstack/react-table"
import {
  CalendarX2,
  ChartColumn,
  CircleCheckBig,
  ClipboardCopy,
  ClipboardList,
  Hash,
  Hourglass,
  ListOrdered,
  MapPin,
  Package,
  PackageCheck,
  PackageOpen,
  PackageSearch,
  SkipForward,
  Trash2,
  TriangleAlert,
} from "lucide-react"
import { useForm } from "react-hook-form"
import { useNavigate, useParams } from "react-router"
import { Bar, BarChart, CartesianGrid, Cell, XAxis, YAxis } from "recharts"
import { toast } from "sonner"
import { z } from "zod"

import { LotStateBadge } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { ItemPicker } from "@/components/item-picker"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, PageSkeleton, TableSkeleton } from "@/components/states"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Form, FormControl, FormDescription, FormField, FormItem, FormLabel, FormMessage } from "@/components/ui/form"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { api, offline, useApi, useBoard, type Board, type NextLot } from "@/lib/api"
import { day, shortId, units } from "@/lib/format"

// ---------------------------------------------------------------- next lot
function NextLotCard({ item, b }: { item: string; b: Board }) {
  const res = useApi<NextLot>(offline ? null : `lots/next?item=${encodeURIComponent(item)}`)
  const fromBoard = b.nextLots.find((p) => p.productId === item)
  const data = res.data?.item === item ? res.data : undefined
  const lot = offline ? fromBoard?.lot ?? null : data?.lot
  return (
    <div className="grid grid-cols-1 gap-4">
      {res.error && <ErrorState error={res.error} onRetry={res.reload} />}
      {!offline && !data && !res.error && <TableSkeleton rows={3} />}
      {(offline || data) &&
        (lot ? (
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <Fact icon={Hash} label="Lot" value={<span className="font-mono">{shortId(lot.lotId)}</span>} />
            <Fact icon={CalendarX2} label="Expires" value={day(lot.expirationDate)} />
            <Fact icon={Package} label="On hand" value={units(lot.quantity)} />
            <Fact icon={Hourglass} label="Ships until" value={day(lot.removalDate)} />
            <div className="col-span-2 flex flex-wrap items-center gap-2 sm:col-span-4">
              <LotStateBadge state={lot.state} />
              <span className="text-muted-foreground flex items-center gap-1">
                <MapPin className="size-4" aria-hidden /> {lot.location}
              </span>
              {lot.state === "alert" && <span className="text-warning">Within 30 days of expiry: pack this one first.</span>}
            </div>
          </div>
        ) : (
          <Alert variant="destructive">
            <TriangleAlert />
            <AlertTitle>No lot of this item can ship</AlertTitle>
            <AlertDescription>Every lot is expired, empty or expires within the ship window. Order more.</AlertDescription>
          </Alert>
        ))}
      {data && data.skipped.length > 0 && (
        <div className="grid grid-cols-1 gap-2">
          <h3 className="flex items-center gap-2 font-medium">
            <SkipForward className="size-4" aria-hidden /> Skipped first ({data.skipped.length})
          </h3>
          <Table aria-label="Skipped lots">
            <TableHeader>
              <TableRow>
                <TableHead>Lot</TableHead>
                <TableHead>Expires</TableHead>
                <TableHead className="text-right">Qty</TableHead>
                <TableHead>Why</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {data.skipped.map((l) => (
                <TableRow key={l.lotId}>
                  <TableCell className="font-mono">{shortId(l.lotId)}</TableCell>
                  <TableCell>{day(l.expirationDate)}</TableCell>
                  <TableCell className="text-right">{units(l.quantity)}</TableCell>
                  <TableCell>
                    <LotStateBadge state={l.state} reason={l.reason} />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      )}
      {offline && fromBoard && fromBoard.skipped > 0 && (
        <p className="text-muted-foreground">{fromBoard.skipped} older lot(s) skipped. The reasons need the live lookup.</p>
      )}
    </div>
  )
}

function Fact({ icon: Icon, label, value }: { icon: typeof Hash; label: string; value: React.ReactNode }) {
  return (
    <div className="rounded-lg border p-3">
      <div className="text-muted-foreground flex items-center gap-1.5">
        <Icon className="size-4" aria-hidden /> {label}
      </div>
      <div className="text-lg font-semibold">{value}</div>
    </div>
  )
}

// ---------------------------------------------------------------- pick plan
const planSchema = z.object({
  qty: z
    .string()
    .trim()
    .min(1, "Enter how many units to pick.")
    .regex(/^\d+$/, "Whole units only, no letters or decimals.")
    .refine((v) => Number(v) >= 1, "At least 1 unit.")
    .refine((v) => Number(v) <= 1_000_000, "At most 1,000,000 units."),
  minDays: z.enum(["14", "21", "28"]),
})
type PlanForm = z.infer<typeof planSchema>

function PickPlan({ item }: { item: string }) {
  const form = useForm<PlanForm>({ resolver: zodResolver(planSchema), defaultValues: { qty: "", minDays: "21" } })
  const [plan, setPlan] = React.useState<NextLot | null>(null)
  const [busy, setBusy] = React.useState(false)
  React.useEffect(() => setPlan(null), [item])

  const onSubmit = async (v: PlanForm) => {
    setBusy(true)
    try {
      const res = await api<NextLot>(`lots/next?item=${encodeURIComponent(item)}&qty=${Number(v.qty)}&minDays=${v.minDays}`)
      setPlan(res)
      if (res.shortfall) toast.warning(`Short ${units(res.shortfall)} units`, { description: `Only ${units(res.picked ?? 0)} of ${units(Number(v.qty))} can ship.` })
      else toast.success(`Plan ready: ${res.plan?.length ?? 0} lot(s)`, { description: `${units(Number(v.qty))} units, oldest shippable lot first.` })
    } catch (e) {
      toast.error("Could not plan the pick", { description: (e as Error).message })
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="grid grid-cols-1 gap-4">
      <Form {...form}>
        <form onSubmit={form.handleSubmit(onSubmit)} className="grid grid-cols-1 gap-4 sm:grid-cols-[1fr_1fr_auto] sm:items-start" noValidate>
          <FormField
            control={form.control}
            name="qty"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Units to pick</FormLabel>
                <FormControl>
                  <Input inputMode="numeric" placeholder="e.g. 150" autoComplete="off" {...field} />
                </FormControl>
                <FormDescription>Whole units of this item.</FormDescription>
                <FormMessage />
              </FormItem>
            )}
          />
          <FormField
            control={form.control}
            name="minDays"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Must still have</FormLabel>
                <Select onValueChange={field.onChange} value={field.value}>
                  <FormControl>
                    <SelectTrigger className="w-full">
                      <SelectValue />
                    </SelectTrigger>
                  </FormControl>
                  <SelectContent>
                    <SelectItem value="14">14 days to expiry</SelectItem>
                    <SelectItem value="21">21 days (stores' rule)</SelectItem>
                    <SelectItem value="28">28 days</SelectItem>
                  </SelectContent>
                </Select>
                <FormDescription>Lots closer to expiry are skipped.</FormDescription>
                <FormMessage />
              </FormItem>
            )}
          />
          <Button type="submit" disabled={busy || offline} className="sm:mt-8">
            {busy ? <Spinner /> : <ListOrdered />} Plan the pick
          </Button>
        </form>
      </Form>
      {offline && <p className="text-muted-foreground">Pick plans need the running stack.</p>}
      {plan?.plan && (
        <div className="grid grid-cols-1 gap-3">
          {plan.shortfall ? (
            <Alert variant="destructive">
              <TriangleAlert />
              <AlertTitle>Short {units(plan.shortfall)} units</AlertTitle>
              <AlertDescription>All shippable lots together give {units(plan.picked ?? 0)}. Chase the open PO for this item.</AlertDescription>
            </Alert>
          ) : (
            <Alert>
              <CircleCheckBig />
              <AlertTitle>Covered from {plan.plan.length} lot(s)</AlertTitle>
              <AlertDescription>Take them in this order: oldest shippable first.</AlertDescription>
            </Alert>
          )}
          {plan.plan.length > 0 && (
            <Table aria-label="Pick plan">
              <TableHeader>
                <TableRow>
                  <TableHead>#</TableHead>
                  <TableHead>Lot</TableHead>
                  <TableHead>Expires</TableHead>
                  <TableHead className="text-right">Take</TableHead>
                  <TableHead />
                </TableRow>
              </TableHeader>
              <TableBody>
                {plan.plan.map((p, i) => (
                  <TableRow key={p.lotId}>
                    <TableCell>{i + 1}</TableCell>
                    <TableCell className="font-mono">{shortId(p.lotId)}</TableCell>
                    <TableCell>{day(p.expirationDate)}</TableCell>
                    <TableCell className="text-right font-medium">{units(p.take)}</TableCell>
                    <TableCell>{p.packFirst && <LotStateBadge state="alert" />}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------- stock bands and write-off
const BAND_COLOR: Record<string, string> = {
  expired: "var(--chart-3)",
  "cannot ship": "var(--chart-3)",
  "pack first": "var(--chart-2)",
}
const bandConfig = { units: { label: "Units", color: "var(--chart-1)" } } satisfies ChartConfig

function BandsChart({ b }: { b: Board }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <ChartColumn className="size-5" aria-hidden /> Stock by days to expiry
        </CardTitle>
        <CardDescription>
          Red cannot go to stores (expired, or under {b.expiring.windowDays} days left). Amber: pack first.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <ChartContainer config={bandConfig} className="aspect-auto h-72 w-full">
          <BarChart data={b.expiring.bands} margin={{ left: 24, right: 8, top: 8 }} accessibilityLayer>
            <CartesianGrid vertical={false} />
            <XAxis dataKey="band" tickLine={false} axisLine={false} interval={0} angle={-35} textAnchor="end" height={110} />
            <YAxis tickLine={false} axisLine={false} width={64} tickFormatter={(v) => (v >= 1000 ? `${Math.round(v / 1000)}k` : v)} />
            <ChartTooltip content={<ChartTooltipContent />} />
            <Bar dataKey="units" radius={4}>
              {b.expiring.bands.map((x) => (
                <Cell key={x.band} fill={BAND_COLOR[x.band] ?? "var(--color-units)"} />
              ))}
            </Bar>
          </BarChart>
        </ChartContainer>
      </CardContent>
    </Card>
  )
}

function WriteOff({ b }: { b: Board }) {
  const copy = () => {
    const text = b.writeOff.map((l) => `${l.name}\tlot ${shortId(l.lotId)}\texpired ${l.expirationDate}\t${l.quantity}`).join("\n")
    navigator.clipboard?.writeText(text).then(
      () => toast.success(`Pull list copied: ${b.writeOff.length} lots`),
      () => toast.error("Could not copy: select the rows instead"),
    )
  }
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <Trash2 className="text-destructive size-5" aria-hidden /> Pull today: expired lots
        </CardTitle>
        <CardDescription>{units(b.expiring.unitsExpired)} units still on the shelf, largest first.</CardDescription>
        {b.writeOff.length > 0 && (
          <CardAction>
            <Button variant="outline" size="sm" onClick={copy}>
              <ClipboardCopy /> <span className="max-sm:sr-only">Copy list</span>
            </Button>
          </CardAction>
        )}
      </CardHeader>
      <CardContent>
        {b.writeOff.length === 0 ? (
          <EmptyState icon={PackageCheck} title="Nothing expired on the shelf" />
        ) : (
          <Table aria-label="Expired lots to pull">
            <TableHeader>
              <TableRow>
                <TableHead>Item</TableHead>
                <TableHead>Lot</TableHead>
                <TableHead>Expired</TableHead>
                <TableHead className="text-right">Qty</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {b.writeOff.map((l) => (
                <TableRow key={l.lotId}>
                  <TableCell>{l.name}</TableCell>
                  <TableCell className="font-mono">{shortId(l.lotId)}</TableCell>
                  <TableCell>{day(l.expirationDate)}</TableCell>
                  <TableCell className="text-right font-medium">{units(l.quantity)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

type Row = Board["nextLots"][number]

function AllItems({ b, onPick }: { b: Board; onPick: (id: string) => void }) {
  const columns = React.useMemo<ColumnDef<Row, unknown>[]>(
    () => [
      { accessorKey: "name", meta: { label: "Item" }, enableHiding: false, header: ({ column }) => <SortHeader column={column} title="Item" />, cell: ({ row }) => <span className="font-medium">{row.original.name}</span> },
      { accessorKey: "productId", meta: { label: "Id" }, header: "Id" },
      {
        id: "expires",
        accessorFn: (r) => r.lot?.expirationDate ?? "",
        meta: { label: "Next lot expires" },
        header: ({ column }) => <SortHeader column={column} title="Next lot expires" />,
        cell: ({ row }) => (row.original.lot ? day(row.original.lot.expirationDate) : <Badge variant="destructive">No lot can ship</Badge>),
      },
      {
        id: "qty",
        accessorFn: (r) => r.lot?.quantity ?? 0,
        meta: { label: "Qty", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Qty" align="right" />,
        cell: ({ getValue }) => units(getValue() as number),
      },
      {
        accessorKey: "skipped",
        meta: { label: "Skipped", className: "text-right" },
        header: ({ column }) => <SortHeader column={column} title="Skipped" align="right" />,
      },
    ],
    [],
  )
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <ClipboardList className="size-5" aria-hidden /> Pack next, every item
        </CardTitle>
        <CardDescription>The oldest lot of each item that can still ship. Select a row to look closer.</CardDescription>
      </CardHeader>
      <CardContent>
        <DataTable
          caption="Next lot per item"
          columns={columns}
          data={b.nextLots}
          searchColumns={["name", "productId"]}
          searchPlaceholder="Find an item"
          initialSorting={[{ id: "expires", desc: false }]}
          onRowClick={(r) => onPick(r.productId)}
          rowLabel={(r) => `${r.name}, open`}
        />
      </CardContent>
    </Card>
  )
}

export default function LotsPage() {
  const { data: b, error, loading, reload } = useBoard()
  const { item: param } = useParams()
  const navigate = useNavigate()
  const item = param ?? b?.week.short[0]?.productId ?? b?.nextLots[0]?.productId
  const pick = (id: string) => {
    navigate(`/lots/${id}`)
    window.scrollTo({ top: 0, behavior: "smooth" })
  }
  const known = b?.nextLots.find((p) => p.productId === item)

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Package} title="Lots" description="Which lot to pack next, how to pick a quantity, and what to pull off the shelf." />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <PageSkeleton tiles={0} cards={3} />}
      {b && (
        <>
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <PackageSearch className="size-5" aria-hidden /> Pack next
              </CardTitle>
              <CardDescription>Oldest lot first, skipping lots that are expired or expire within 21 days (stores need 3 weeks).</CardDescription>
            </CardHeader>
            <CardContent className="grid grid-cols-1 gap-4">
              <div className="grid gap-2">
                <Label htmlFor="item-picker">Item</Label>
                <ItemPicker id="item-picker" items={b.nextLots.map((p) => ({ productId: p.productId, name: p.name }))} value={item} onChange={pick} />
              </div>
              {item && !known && <EmptyState icon={PackageOpen} title={`No item ${item}`}>Pick one from the list.</EmptyState>}
              {item && known && (
                <Tabs defaultValue="next" className="gap-4">
                  <TabsList>
                    <TabsTrigger value="next">
                      <PackageCheck aria-hidden /> Next lot
                    </TabsTrigger>
                    <TabsTrigger value="plan">
                      <ListOrdered aria-hidden /> Pick plan
                    </TabsTrigger>
                  </TabsList>
                  <TabsContent value="next">
                    <NextLotCard item={item} b={b} />
                  </TabsContent>
                  <TabsContent value="plan">
                    <PickPlan item={item} />
                  </TabsContent>
                </Tabs>
              )}
            </CardContent>
          </Card>
          <div className="grid min-w-0 grid-cols-1 gap-6 2xl:grid-cols-2">
            <BandsChart b={b} />
            <WriteOff b={b} />
          </div>
          <AllItems b={b} onPick={pick} />
        </>
      )}
    </div>
  )
}


import * as React from "react"
import { zodResolver } from "@hookform/resolvers/zod"
import type { ColumnDef } from "@tanstack/react-table"
import {
  CalendarClock,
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
import { Bar, BarChart, CartesianGrid, Cell, LabelList, XAxis, YAxis } from "recharts"
import { toast } from "sonner"
import { z } from "zod"

import { LotStateBadge } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { Fold } from "@/components/fold"
import { ItemPicker } from "@/components/item-picker"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading, TableSkeleton } from "@/components/states"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Form, FormControl, FormField, FormItem, FormLabel, FormMessage } from "@/components/ui/form"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { api, cancelOrder, lineDone, offline, placeOrder, useApi, useAsOf, useBoard, useTicks, withAsOf, type Board, type NextLot } from "@/lib/api"
import { NO_LOT_NUMBERS, SAMPLE_PLACES, count, day, units } from "@/lib/format"

// ---------------------------------------------------------------- next lot
function NextLotCard({ item, b }: { item: string; b: Board }) {
  const res = useApi<NextLot>(offline ? null : withAsOf(`lots/next?item=${encodeURIComponent(item)}`, useAsOf()))
  const fromBoard = b.nextLots.find((p) => p.productId === item)
  const data = res.data?.item === item ? res.data : undefined
  const lot = offline ? fromBoard?.lot ?? null : data?.lot
  return (
    <div className="grid grid-cols-1 gap-4">
      {res.error && <ErrorState error={res.error} onRetry={res.reload} />}
      {!offline && !data && !res.error && <TableSkeleton rows={3} what="the lots" />}
      {(offline || data) &&
        (lot ? (
          <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,9rem),1fr))] gap-3" data-user-content>
            {/* What the floor can match on a case first: expiry, quantity, site. */}
            <Fact icon={CalendarX2} label="Expires" value={day(lot.expirationDate)} />
            <Fact icon={Package} label="On hand" value={units(lot.quantity)} />
            {lot.place && <Fact icon={MapPin} label="Bin" value={<>{lot.place}<span className="text-muted-foreground block text-sm font-normal">lot <span className="whitespace-nowrap">{lot.lotNumber}</span></span></>} />}
            {/* Stores take a lot only while it has more than the rule's days left, so this is
                weeks before it expires: said under the date. */}
            <Fact icon={Hourglass} label="Last day for stores" value={<>{day(lot.lastShipDate)}<span className="text-muted-foreground block text-sm font-normal">stores want over {b.shipRule.windowDays} days left</span></>} />
            <div className="col-span-full flex flex-wrap items-center gap-2">
              <LotStateBadge state={lot.state} />
              <span className="text-muted-foreground flex items-center gap-1">
                <MapPin className="size-5" aria-hidden /> {b.sites?.[lot.location] ?? lot.location}
              </span>
            </div>
            {/* How to find the case and why lots are skipped: under Skipped when there are any. */}
            {lot.place ? <p className="text-muted-foreground col-span-full">{SAMPLE_PLACES}</p>
              : !(data && data.skipped.length > 0) && <p className="text-muted-foreground col-span-full">{NO_LOT_NUMBERS}</p>}
          </div>
        ) : (
          <Alert variant="destructive">
            <TriangleAlert />
            <AlertTitle>No lot of this item can ship</AlertTitle>
            <AlertDescription>Every lot is expired, empty or expires within the ship window. Order more.</AlertDescription>
          </Alert>
        ))}
      {data && data.skipped.length > 0 && (
        <Fold icon={<SkipForward className="size-5 shrink-0" aria-hidden />} title={<>Skipped: <span data-user-content>{count(data.skipped.length, "older lot")}</span></>}>
          {lot && (
            <div className="text-muted-foreground mb-2 grid gap-2">
              {!lot.place && <p>{NO_LOT_NUMBERS}</p>}
              <ShipRule b={b} />
            </div>
          )}
          <Table aria-label="Skipped lots" data-user-content>
            <TableHeader>
              <TableRow>
                <TableHead>Expires</TableHead>
                <TableHead className="text-right">Qty</TableHead>
                <TableHead>Why</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {data.skipped.map((l) => (
                <TableRow key={l.lotId}>
                  <TableCell>{day(l.expirationDate)}</TableCell>
                  <TableCell className="text-right">{units(l.quantity)}</TableCell>
                  <TableCell>
                    <LotStateBadge state={l.state} reason={l.reason} />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </Fold>
      )}
      {offline && fromBoard && fromBoard.skipped > 0 && (
        <p className="text-muted-foreground">{count(fromBoard.skipped, "older lot")} skipped. The reasons need the live lookup.</p>
      )}
    </div>
  )
}

function Fact({ icon: Icon, label, value }: { icon: typeof Hash; label: string; value: React.ReactNode }) {
  return (
    <div className="rounded-lg border p-3">
      <div className="text-muted-foreground flex items-center gap-1.5">
        <Icon className="size-5 shrink-0" aria-hidden /> {label}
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
    .regex(/^\d+$/, "Whole units only.")
    .refine((v) => Number(v) >= 1, "At least 1 unit.")
    .refine((v) => Number(v) <= 1_000_000, "At most 1,000,000 units."),
})
type PlanForm = z.infer<typeof planSchema>

/** Task 2's 21-day boundary in one line: the reading every count uses, and where to change it. */
function ShipRule({ b }: { b: Board }) {
  return (
    <details className="text-muted-foreground" data-ship-rule>
      <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">The store rule</summary>
      <p className="max-w-[75ch] pb-2" data-user-content>
        {b.shipRule.text} Settings can change this.
      </p>
    </details>
  )
}

function PickPlan({ item, b }: { item: string; b: Board }) {
  const window = b.shipRule.windowDays
  const name = b.nextLots.find((p) => p.productId === item)?.name ?? item
  const asof = useAsOf()
  const form = useForm<PlanForm>({ resolver: zodResolver(planSchema), defaultValues: { qty: "" } })
  const [plan, setPlan] = React.useState<NextLot | null>(null)
  const [busy, setBusy] = React.useState(false)
  const [failed, setFailed] = React.useState<string | null>(null)
  React.useEffect(() => setPlan(null), [item])

  const onSubmit = async (v: PlanForm) => {
    setBusy(true)
    setFailed(null)
    try {
      // One rule for stores, as on the plan and in the shelf numbers: the ship rule in Settings.
      setPlan(await api<NextLot>(withAsOf(`lots/next?item=${encodeURIComponent(item)}&qty=${Number(v.qty)}&minDays=${window}`, asof)))
    } catch (e) {
      setPlan(null)
      setFailed((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  // A plan for the last good number would read as the answer to the bad one: clear it.
  const onInvalid = () => {
    setPlan(null)
    setFailed(null)
  }

  return (
    <div className="grid grid-cols-1 gap-4">
      <Form {...form}>
        <form onSubmit={form.handleSubmit(onSubmit, onInvalid)} className="grid grid-cols-[repeat(auto-fit,minmax(min(100%,14rem),1fr))] items-start gap-4" noValidate>
          <FormField
            control={form.control}
            name="qty"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Units to pick</FormLabel>
                <FormControl>
                  <Input inputMode="numeric" placeholder="150" autoComplete="off" {...field} />
                </FormControl>
                <FormMessage />
              </FormItem>
            )}
          />
          <Button type="submit" disabled={busy || offline} className="sm:mt-9">
            {busy ? <Spinner /> : <ListOrdered aria-hidden />} {busy ? "Planning…" : "Plan the pick"}
          </Button>
        </form>
      </Form>
      <ShipRule b={b} />
      {offline && <p className="text-muted-foreground">Pick plans need the running stack.</p>}
      {failed && (
        <Alert variant="destructive" role="alert">
          <TriangleAlert />
          <AlertTitle>Could not plan the pick</AlertTitle>
          <AlertDescription>{failed} Your number is kept: press Plan the pick to try again.</AlertDescription>
        </Alert>
      )}
      {plan?.plan && (
        <div className="grid min-w-0 grid-cols-1 gap-3" role="status" data-user-content>
          {plan.shortfall ? (
            <Alert variant="destructive">
              <TriangleAlert />
              <AlertTitle>Short {count(plan.shortfall, "unit")}</AlertTitle>
              <AlertDescription>
                Lots that can ship give {units(plan.picked ?? 0)}.{" "}
                {plan.arrivals?.length ? "Chase what comes next, by PO:" : "Nothing more is on order: order it."}
                {plan.arrivals && plan.arrivals.length > 0 && (
                  <ul className="mt-1 grid gap-1" data-arrivals>
                    {plan.arrivals.map((a) => (
                      <li key={a.ref}>
                        {a.ref}, {a.supplier}: {units(a.quantity)} due {day(a.date)}
                        {a.daysOverdue ? ` (${count(a.daysOverdue, "day")} overdue)` : ""}
                      </li>
                    ))}
                  </ul>
                )}
                {/* A new order only for what the open orders listed above do not cover (it once
                    ordered 267 while 390 were due that day on two open POs). */}
                {(() => {
                  const coming = (plan.arrivals ?? []).filter((a) => !a.daysOverdue).reduce((n, a) => n + a.quantity, 0)
                  const rest = Math.max(0, plan.shortfall - coming)
                  return rest > 0 ? (
                    <OrderTheRest item={plan.item} qty={rest} />
                  ) : (
                    <p className="mt-1" data-no-order>Covered: chase these orders.</p>
                  )
                })()}
              </AlertDescription>
            </Alert>
          ) : (
            <Alert>
              <CircleCheckBig />
              <AlertTitle>Covered from {count(plan.plan.length, "lot")}</AlertTitle>
              <AlertDescription>Take them in this order.</AlertDescription>
            </Alert>
          )}
          {plan.skipped.length > 0 && (
            // The newest lot skipped, as README step 6 names it: the one with 21 days left.
            <p className="text-muted-foreground" data-skipped-lots>
              Skipped: {count(plan.skipped.length, "older lot")}; the newest has {count(plan.skipped[plan.skipped.length - 1].daysLeft ?? 0, "day")} left.
            </p>
          )}
          {plan.plan.length > 0 && (
            <p data-find-lots>
              {plan.plan.every((k) => k.find?.startsWith("lot "))
                ? `Find each lot by the lot number and bin below. ${SAMPLE_PLACES}`
                : `Find each lot of ${name} by its expiry date and the quantity on hand.`}
            </p>
          )}
          {/* Its own scroll box: text at 200% scrolls the table, never the page. */}
          {plan.plan.length > 0 && (
            <div className="max-w-full min-w-0 overflow-x-auto">
            <Table aria-label="Pick plan" data-user-content>
              <TableHeader>
                <TableRow>
                  <TableHead>#</TableHead>
                  <TableHead>Expires</TableHead>
                  {plan.plan?.some((p) => p.lotNumber) && <TableHead>Lot</TableHead>}
                  {plan.plan?.some((p) => p.place) && <TableHead>Bin</TableHead>}
                  <TableHead className="text-right">Take</TableHead>
                  <TableHead className="text-right">Of</TableHead>
                  <TableHead>Note</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {plan.plan.map((p, i) => (
                  <TableRow key={p.lotId}>
                    <TableCell>{i + 1}</TableCell>
                    <TableCell>{day(p.expirationDate)}</TableCell>
                    {plan.plan?.some((x) => x.lotNumber) && <TableCell className="whitespace-nowrap">{p.lotNumber}</TableCell>}
                    {plan.plan?.some((x) => x.place) && <TableCell className="whitespace-nowrap">{p.place}</TableCell>}
                    <TableCell className="text-right font-medium">{units(p.take)}</TableCell>
                    <TableCell className="text-right">{p.onHand != null ? units(p.onHand) : ""}</TableCell>
                    <TableCell>{p.packFirst ? <LotStateBadge state="alert" /> : null}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
            </div>
          )}
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------- stock bands and write-off
const BAND_COLOR: Record<string, string> = {
  expired: "var(--chart-3)",
  "mark down": "var(--chart-3)",
  "pack first": "var(--chart-2)",
}
/** A band's name as Sam reads it: "pack first" is the lots to ship first. */
const BAND_LABEL: Record<string, string> = { "pack first": "ship first" }
const bandConfig = { units: { label: "Units", color: "var(--chart-1)" } } satisfies ChartConfig

export function BandsChart({ b }: { b: Board }) {
  // Folded: the title says the number that matters (the units stores can no longer take).
  return (
    <Card>
      <CardContent data-user-content>
        <Fold heading="h2" icon={<ChartColumn className="size-5 shrink-0" aria-hidden />} title="Expiry:" summary={<span data-user-content>{units(b.expiring.unitsExpiring)} units can't reach stores in time</span>}>
        <ChartContainer config={bandConfig} className="aspect-auto h-80 w-full">
          <BarChart data={b.expiring.bands} layout="vertical" margin={{ left: 0, right: 56, top: 4 }} accessibilityLayer title="Units on hand by days to expiry, bar chart">
            <CartesianGrid horizontal={false} />
            <YAxis dataKey="band" type="category" tickLine={false} axisLine={false} width={120} interval={0} tickFormatter={(v: string) => BAND_LABEL[v] ?? v} />
            <XAxis type="number" hide />
            <ChartTooltip content={<ChartTooltipContent />} />
            <Bar dataKey="units" radius={4}>
              {b.expiring.bands.map((x) => (
                <Cell key={x.band} fill={BAND_COLOR[x.band] ?? "var(--color-units)"} />
              ))}
              <LabelList dataKey="units" position="right" className="fill-foreground" formatter={(v: unknown) => units(Number(v))} />
            </Bar>
          </BarChart>
        </ChartContainer>
        </Fold>
      </CardContent>
    </Card>
  )
}

function WriteOff({ b }: { b: Board }) {
  // Monday's "Pull expired stock" line ticked done: the pull list says so here too.
  const ticks = useTicks()
  // A preview names its day; "today" is only the contest's today, where the ticks are.
  const preview = !!useAsOf()
  const done = !preview && b.actionItems.some((a) => a.kind === "pull" && lineDone(a, ticks))
  const copy = () => {
    const text = b.writeOff.map((l) => `${l.name}\texpired ${day(l.expirationDate)}\t${units(l.quantity)} units\t${b.sites?.[l.location] ?? l.location}`).join("\n")
    navigator.clipboard?.writeText(text).then(
      () => toast.success(`Pull list copied: ${count(b.writeOff.length, "lot")}`),
      () => toast.error("Could not copy: select the rows instead"),
    )
  }
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <Trash2 className="text-destructive size-5" aria-hidden /> {preview ? `Pull on ${day(b.asof)}` : done ? "Pulled today" : "Pull today"}
        </CardTitle>
        <CardDescription data-pull-done={done || undefined}>
          <span data-user-content>{count(b.expiring.unitsExpired, "expired unit")}</span>
          {done ? (
            <>
              {": "}
              <Badge variant="secondary" data-status>
                <CircleCheckBig aria-hidden /> Done, closed in SCO
              </Badge>
            </>
          ) : (
            "."
          )}
        </CardDescription>
        {b.writeOff.length > 0 && (
          <CardAction>
            <Button variant="outline" size="sm" onClick={copy}>
              <ClipboardCopy aria-hidden /> Copy
            </Button>
          </CardAction>
        )}
      </CardHeader>
      <CardContent>
        {b.writeOff.length === 0 ? (
          <EmptyState icon={PackageCheck} title="Nothing expired on the shelf" />
        ) : (
          <>
          <Fold title="Pull list:" summary={<span data-user-content>{count(b.writeOff.length, "lot")}</span>}>
          <p className="text-muted-foreground mb-2" data-user-content>
            All at {[...new Set(b.writeOff.map((l) => b.sites?.[l.location] ?? l.location))].join(", ")}. {NO_LOT_NUMBERS}
          </p>
          <Table aria-label="Expired lots to pull" data-user-content>
            <TableHeader>
              <TableRow>
                <TableHead>Item</TableHead>
                <TableHead>Expired</TableHead>
                <TableHead className="text-right">Qty</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {b.writeOff.map((l) => (
                <TableRow key={l.lotId}>
                  <TableCell>{l.name}</TableCell>
                  <TableCell>{day(l.expirationDate)}</TableCell>
                  <TableCell className="text-right font-medium">{units(l.quantity)}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
          </Fold>
          </>
        )}
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------- last day to ship
/** The next lots whose last day to go to stores (lastShipDate: the last day lots/next offers
 * the lot, packline.lots.ship_dates) falls within the next 3 days: on Friday, through Monday.
 * Up to 4, soonest first. */
const SHIP_DAYS = 3
function LastDayToShip({ b, onPick }: { b: Board; onPick: (id: string) => void }) {
  const to = (iso: string) => Math.round((Date.parse(iso) - Date.parse(b.asof)) / 86400000)
  const preview = !!useAsOf()
  const due = b.nextLots
    .filter((p) => p.lot?.lastShipDate && to(p.lot.lastShipDate) >= 0 && to(p.lot.lastShipDate) <= SHIP_DAYS)
    .sort((a, c) => (a.lot!.lastShipDate! < c.lot!.lastShipDate! ? -1 : 1))
  return (
    <section data-ships aria-labelledby="ships" className="grid gap-2">
      <h3 id="ships" className="flex items-center gap-2 font-medium">
        <CalendarClock className="size-5" aria-hidden /> Send to stores
      </h3>
      {due.length === 0 ? (
        <p className="text-muted-foreground" data-user-content>Every next lot ships after {day(addDays(b.asof, SHIP_DAYS))}.</p>
      ) : (
        <ul className="grid gap-2" data-user-content>
          {due.slice(0, 4).map((p) => (
            <li key={p.productId}>
              <Button variant="link" className="h-auto min-h-12 px-0 text-left whitespace-normal" onClick={() => onPick(p.productId)}>
                <span className="grid">
                  <span>{p.name}: send to stores by {to(p.lot!.lastShipDate!) === 0 && !preview ? "today" : day(p.lot!.lastShipDate)}</span>
                  <span className="text-muted-foreground">{units(p.lot!.quantity)} units expiring {day(p.lot!.expirationDate)}</span>
                </span>
              </Button>
            </li>
          ))}
        </ul>
      )}
      {due.length > 4 && <p className="text-muted-foreground">And {count(due.length - 4, "more item")}: see Items below.</p>}
    </section>
  )
}

const addDays = (iso: string, n: number) => new Date(Date.parse(iso) + n * 86400000).toISOString().slice(0, 10)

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
        cell: ({ row }) =>
          row.original.lot ? (
            day(row.original.lot.expirationDate)
          ) : (
            <Badge variant="destructive" data-status>
              <TriangleAlert aria-hidden /> No lot can ship
            </Badge>
          ),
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
      <CardContent>
        <Fold heading="h2" icon={<ClipboardList className="size-5 shrink-0" aria-hidden />} title="Items:" summary={<span data-user-content>{count(b.nextLots.length, "item")}, next lot of each</span>}>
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
        </Fold>
      </CardContent>
    </Card>
  )
}

/** The item the page opens on: its next lot and pick plan show the 21-day rule at work
 *  (the README walk uses it too). */
const EXAMPLE = "PART004"

export default function LotsPage() {
  const { data: b, error, loading, reload } = useBoard()
  const { item: param } = useParams()
  const navigate = useNavigate()
  const item = param ?? (b?.nextLots.some((p) => p.productId === EXAMPLE) ? EXAMPLE : b?.nextLots[0]?.productId)
  const pick = (id: string) => {
    navigate(`/lots/${id}`)
    window.scrollTo({ top: 0, behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" })
  }
  const known = b?.nextLots.find((p) => p.productId === item)

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Package} title="Lots" description="Which lot to pack, and what to pull." />

      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <Loading what="the board" tiles={0} cards={3} />}
      {b && (
        <>
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <PackageSearch className="size-5" aria-hidden /> Pack next
              </CardTitle>
            </CardHeader>
            <CardContent className="grid grid-cols-1 gap-4">
              <div className="grid grid-cols-1 gap-2">
                <Label htmlFor="item-picker">Item</Label>
                <ItemPicker id="item-picker" primary items={b.nextLots.map((p) => ({ productId: p.productId, name: p.name }))} value={item} onChange={pick} />
              </div>
              {item && !known && <EmptyState icon={PackageOpen} title={`No item ${item}`}>Pick one from the list.</EmptyState>}
              {item && known && (
                <Tabs defaultValue="next" className="min-w-0 gap-4">
                  <TabsList>
                    <TabsTrigger value="next">
                      <PackageCheck aria-hidden /> Next lot
                    </TabsTrigger>
                    <TabsTrigger value="plan">
                      <ListOrdered aria-hidden /> Pick plan
                    </TabsTrigger>
                  </TabsList>
                  <TabsContent value="next" className="min-w-0">
                    <NextLotCard item={item} b={b} />
                  </TabsContent>
                  {/* Mounted from the start, so the tab opens at once on a slow phone (UX law U1 R1). */}
                  <TabsContent value="plan" forceMount className="min-w-0 data-[state=inactive]:hidden">
                    <PickPlan item={item} b={b} />
                  </TabsContent>
                </Tabs>
              )}
              <LastDayToShip b={b} onPick={pick} />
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


/** "Order the rest": a real purchase order in SCO for the units still short, from the supplier
 * most reliable for this item (POST orders); the toast can cancel it again (DELETE orders/uid). */
function OrderTheRest({ item, qty }: { item: string; qty: number }) {
  const [busy, setBusy] = React.useState(false)
  const [placed, setPlaced] = React.useState<string | null>(null)
  if (offline || preview()) return null
  const order = async () => {
    setBusy(true)
    try {
      const po = await placeOrder(item, qty)
      setPlaced(`Ordered from ${po.supplier}, due ${day(po.requestedDeliveryDate)}.`)
      toast.success(`Order placed in SCO: ${units(po.quantity)} units`, {
        description: `${po.supplier}, due ${day(po.requestedDeliveryDate)}, $${Math.round(po.value).toLocaleString("en-US")}.`,
        action: {
          label: "Cancel order",
          onClick: () =>
            void cancelOrder(po.uid).then(
              () => (setPlaced(null), toast.success("Order cancelled in SCO")),
              (e: Error) => toast.error("SCO did not cancel it", { description: e.message }),
            ),
        },
        duration: 10000,
      })
    } catch (e) {
      toast.error("SCO did not take the order", { description: (e as Error).message })
    } finally {
      setBusy(false)
    }
  }
  return placed ? (
    <p className="text-foreground mt-2 font-medium" data-order-placed>{placed}</p>
  ) : (
    <Button variant="outline" className="text-foreground mt-2 min-h-12" disabled={busy} onClick={() => void order()} data-order-rest>
      {busy ? <Spinner /> : <ListOrdered aria-hidden />} Order the {units(qty)} short
    </Button>
  )
}

const preview = () => typeof window !== "undefined" && new URLSearchParams(window.location.search).has("asof")

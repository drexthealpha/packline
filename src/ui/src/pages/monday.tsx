import * as React from "react"
import type { LucideIcon } from "lucide-react"
import {
  ArrowRight,
  BarChart3,
  CalendarCheck,
  Check,
  CircleCheckBig,
  Clock,
  CloudFog,
  Droplets,
  Gift,
  Hourglass,
  Monitor,
  PackageX,
  Phone,
  ShoppingCart,
  Trash2,
  Truck,
  Undo2,
  UserRound,
  Warehouse,
} from "lucide-react"
import { Link } from "react-router"
import { toast } from "sonner"

import { Tone, thresholdLevel, type Level } from "@/components/badges"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { Spinner } from "@/components/ui/spinner"
import { BI_DASHBOARD, closeIssue, lineDone, offline, reopenIssue, setTick, useAsOf, useBoard, useTicks, type ActionItem, type ActionKind, type Board, type Kpi as ScoKpi, type ShortPart } from "@/lib/api"
import { count, day, hour, money0, pct, units } from "@/lib/format"
import { cn } from "@/lib/utils"

const KIND: Record<ActionKind, { icon: LucideIcon; label: string; tone: string; link: (ref: string | null) => string; go: string }> = {
  short: { icon: PackageX, label: "Short for this week", tone: "text-destructive bg-destructive/10", link: (r) => `/lots/${r}`, go: "Open the item" },
  call: { icon: Phone, label: "Call a supplier", tone: "text-warning bg-warning/15", link: (r) => `/suppliers/${r}`, go: "Open the supplier" },
  pull: { icon: Trash2, label: "Pull expired stock", tone: "text-destructive bg-destructive/10", link: () => "/lots", go: "See the lots" },
  expiring: { icon: Hourglass, label: "Expiring soon", tone: "text-warning bg-warning/15", link: () => "/issues", go: "See the mark-down order" },
  late: { icon: Clock, label: "Late store orders", tone: "text-warning bg-warning/15", link: () => "/orders", go: "See the orders" },
  damp: { icon: Droplets, label: "Damp air coming", tone: "text-chart-4 bg-chart-4/15", link: () => "/weather", go: "See the forecast" },
  zone: { icon: Warehouse, label: "Damp in a zone", tone: "text-chart-4 bg-chart-4/15", link: () => "/weather", go: "See the zone sensors" },
}

/** Lines ticked off this morning. Each line is an SCO issue: "Done" closes it in SCO and
 * "Not done" opens it again, so everyone sees the same ticks. The offline board file has
 * no SCO behind it; there ticks last for this visit. */
function useDone(b: Board | undefined, reload: () => void) {
  const local = useTicks()
  const setLocal = (f: (m: Record<string, boolean>) => Record<string, boolean>) => {
    const next = f(local)
    for (const [k, v] of Object.entries(next)) if (local[k] !== v) setTick(k, v)
  }
  const [busy, setBusy] = React.useState<string | null>(null)
  React.useEffect(() => {
    if (!offline) setTick(null)
  }, [b])
  const isDone = (a: ActionItem) => lineDone(a, local)
  const set = async (a: ActionItem, done: boolean) => {
    if (offline || !a.uid) {
      setLocal((m) => ({ ...m, [a.text]: done }))
      return true
    }
    setBusy(a.text)
    try {
      // A line can stand for several SCO issues (the pack-first lots): all of them change.
      for (const uid of a.uids ?? [a.uid]) {
        await (done ? closeIssue(uid, `Done on the Monday page: ${KIND[a.kind].label.toLowerCase()}.`) : reopenIssue(uid))
      }
      setLocal((m) => ({ ...m, [a.text]: done }))
      reload()
      return true
    } catch (e) {
      toast.error("SCO did not take the change", { description: (e as Error).message })
      return false
    } finally {
      setBusy(null)
    }
  }
  return { isDone, set, busy }
}

/** The SCO Business KPI behind a card: its value is shown once, on the card. */
const CARD_KPI: Partial<Record<ActionKind, { name: string; value: (k: ScoKpi) => string }>> = {
  expiring: { name: "StockExpiringRate", value: (k) => (k.base ? pct(Math.round((1000 * (k.raw ?? 0)) / k.base) / 10) : pct(k.value)) + " of stock" },
  late: { name: "LateStoreOrders", value: (k) => count(k.value ?? 0, "order") },
  damp: { name: "WarehouseHumidityHigh", value: (k) => count(k.value ?? 0, "damp hour") },
}

/** SCO's KPIs are posted for the data date. On another date they leave the cards (a card
 * never sets Friday's KPI beside Monday's count) and are all tiles, labelled with their date. */
const postedFor = (b: Board) => (b.kpisPostedFor && b.kpisPostedFor !== b.asof ? b.kpisPostedFor : null)

function KpiChip({ kpi, value }: { kpi: ScoKpi; value: string }) {
  const level = kpi.error ? undefined : thresholdLevel(kpi.value, kpi.watching, kpi.warning)
  return (
    <span className="text-muted-foreground inline-flex flex-wrap items-center gap-x-1.5" data-kpi={kpi.name} data-value={kpi.value ?? ""} data-watching={kpi.watching ?? ""} data-warning={kpi.warning ?? ""} data-level={level ?? "none"}>
      <BarChart3 className="size-5" aria-hidden /> SCO KPI {kpi.label ?? kpi.name}:{" "}
      <Tone level={level} className="font-medium">
        {kpi.error ? "n/a" : value}
      </Tone>
    </span>
  )
}

/** A short part's card opens the supplier sheet of the overdue shipment or PO to chase,
 * where that shipment is listed; without one, the item's lots. */
function chaseLink(b: Board, item: ActionItem): { to: string; go: string } | undefined {
  if (item.kind !== "short") return undefined
  const c = b.week.atRisk.find((r) => r.productId === item.ref)?.cover.find((x) => x.overdue)
  return c ? { to: `/suppliers/${c.supplierId}`, go: c.kind === "shipment" ? "Open the shipment to chase" : "Open the PO to chase" } : undefined
}

function ActionCard({ item, n, done, busy, primary, onToggle, kpis, chase }: { item: ActionItem; n: number; done: boolean; busy: boolean; primary: boolean; onToggle: () => void; kpis?: ScoKpi[]; chase?: { to: string; go: string } }) {
  const k = KIND[item.kind]
  const ck = CARD_KPI[item.kind]
  const kpi = ck && kpis?.find((x) => x.name === ck.name)
  return (
    <Card className={cn("gap-3 py-4", done && "bg-muted/60")} data-action-card>
      <CardHeader className="px-4">
        {/* On a phone the sentence runs under the icon, across the whole card. */}
        <div className="grid grid-cols-[auto_minmax(0,1fr)] items-center gap-x-3 gap-y-1 sm:items-start">
          <div className={cn("flex size-10 shrink-0 items-center justify-center rounded-lg sm:row-span-2", k.tone)}>
            <k.icon className="size-5" aria-hidden />
          </div>
          <div className="contents">
            <CardDescription className="flex flex-wrap items-center gap-x-2">
              <span className="font-medium">{n}.</span> {k.label}
              {item.owner && (
                <span className="inline-flex items-center gap-1 max-sm:hidden">
                  <UserRound className="size-5" aria-hidden /> {item.owner}
                </span>
              )}
              {done && (
                <Badge variant="secondary" data-status>
                  <Check aria-hidden /> Done
                </Badge>
              )}
            </CardDescription>
            <CardTitle className="col-span-2 text-lg leading-relaxed font-medium sm:col-span-1 sm:col-start-2" data-user-content>
              {item.text}
            </CardTitle>
          </div>
        </div>
      </CardHeader>
      {/* The next step is shown at every width; on a phone it follows the buttons, so the
          main action stays whole and mid-screen on the first screen (screen check U5 R9). */}
      {(item.nextStep || (kpi && ck)) && (
        <div className="grid gap-1 px-4 max-sm:order-last sm:pl-17">
          {item.nextStep && (
            <p className="text-muted-foreground" data-user-content data-next-step>
              Next: {item.nextStep}
              {done && item.note ? ` SCO note: ${item.note}` : ""}
            </p>
          )}
          {kpi && ck && (
            <p>
              <KpiChip kpi={kpi} value={ck.value(kpi)} />
            </p>
          )}
        </div>
      )}
      <CardContent className="grid grid-cols-1 gap-2 px-4 sm:flex sm:flex-wrap sm:pl-17">
        <Button asChild variant={primary ? "default" : "outline"} size="sm" data-primary={primary || undefined}>
          <Link to={chase?.to ?? k.link(item.ref)}>
            {chase?.go ?? k.go} <ArrowRight />
          </Link>
        </Button>
        <Button variant="outline" size="sm" onClick={onToggle} aria-pressed={done} disabled={busy} title={offline ? "Kept for this visit" : "Closes or opens the line's issue in SCO"}>
          {busy ? <Spinner /> : done ? <Undo2 /> : <Check />} {done ? "Not done" : "Done"}
        </Button>
      </CardContent>
    </Card>
  )
}

function Kpi({ icon: Icon, label, value, sub, to, level, kpi }: { icon: LucideIcon; label: string; value: React.ReactNode; sub: string; to: string; level?: Level; kpi?: ScoKpi }) {
  return (
    <Link
      to={to}
      className="focus-visible:ring-ring/50 rounded-xl outline-none focus-visible:ring-[3px]"
      {...(kpi ? { "data-kpi": kpi.name, "data-value": kpi.value ?? "", "data-watching": kpi.watching ?? "", "data-warning": kpi.warning ?? "", "data-level": level ?? "none" } : {})}
    >
      <Card className="hover:bg-accent/50 h-full gap-1 py-4 transition-colors">
        <CardHeader className="px-4">
          <CardDescription>{label}</CardDescription>
          <CardAction>
            <Icon className="text-muted-foreground size-5" aria-hidden />
          </CardAction>
          <CardTitle className="text-2xl font-semibold tabular-nums">
            <Tone level={level}>{value}</Tone>
          </CardTitle>
        </CardHeader>
        <CardContent className="text-muted-foreground px-4" data-user-content>
          {sub}
        </CardContent>
      </Card>
    </Link>
  )
}

/** Packline's Business KPIs, as SCO's KPI API reports them, coloured by SCO's own two
 * thresholds (watching: amber, warning: red). A KPI whose card is on the list above shows
 * its value on that card; only the others are tiles here, so each number is on the page once. */
function ScoKpis({ kpis, onCards, revenueShipped, posted }: { kpis: ScoKpi[]; onCards: Set<string>; revenueShipped: number; posted?: string | null }) {
  const show: Record<string, { icon: LucideIcon; to: string; sub: (k: ScoKpi) => string; value: (k: ScoKpi) => string }> = {
    SupplierOnTimeRate: {
      icon: Truck,
      to: "/suppliers",
      value: (k) => pct(k.value),
      sub: (k) => (k.base ? `${units(k.raw ?? 0)} of ${units(k.base)} deliveries on time, all suppliers` : "all suppliers"),
    },
    LateSupplierDeliveries: { icon: Clock, to: "/suppliers", value: (k) => units(k.value ?? 0), sub: () => "deliveries after the PO date, all suppliers" },
    StockExpiringRate: {
      icon: Hourglass,
      to: "/lots",
      value: (k) => (k.base ? pct(Math.round((1000 * (k.raw ?? 0)) / k.base) / 10) : pct(k.value)),
      sub: (k) => `${units(k.raw ?? 0)} units within 21 days cannot go to stores`,
    },
    LateStoreOrders: { icon: ShoppingCart, to: "/orders", value: (k) => units(k.value ?? 0), sub: () => "store orders past the promised ship date" },
    RevenueByBasket: { icon: Gift, to: "/orders", value: (k) => money0(k.value ?? 0), sub: () => `booked; ${money0(revenueShipped)} shipped. By basket on Orders` },
    WarehouseHumidityHigh: { icon: Droplets, to: "/weather", value: (k) => units(k.value ?? 0), sub: () => "damp hours in the forecast; one issue per spell" },
    OutdoorHumidityHigh: { icon: CloudFog, to: "/weather", value: (k) => units(k.value ?? 0), sub: () => "hours at 85% or more outdoors (watch); damp air inside is the alert" },
  }
  const rest = kpis.filter((k) => show[k.name] && !onCards.has(k.name))
  return (
    <section aria-labelledby="in-sco" className="grid grid-cols-1 gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 id="in-sco" className="flex items-center gap-2 text-xl font-semibold">
            <BarChart3 className="size-5" aria-hidden /> SCO KPIs
          </h2>
          {posted && <p className="text-muted-foreground" data-kpi-posted={posted}>Posted to SCO for {day(posted)}; the date control does not change them.</p>}
          {onCards.size > 0 && <p className="text-muted-foreground">The others are on their cards above.</p>}
        </div>
        {!offline && (
          // On a phone the link is in the menu, marked as a desktop view.
          <a href={BI_DASHBOARD} target="_blank" rel="noopener" className="inline-flex min-h-12 items-center gap-1.5 underline underline-offset-4 max-sm:hidden">
            <Monitor className="size-5" aria-hidden /> IRIS BI dashboard
          </a>
        )}
      </div>
      <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,15rem),1fr))] gap-4" data-user-content>
        {rest.map((k) => {
          const v = show[k.name]
          return <Kpi key={k.name} icon={v.icon} label={k.label ?? k.name} value={k.error ? "n/a" : v.value(k)} sub={k.error ? "SCO did not answer" : v.sub(k)} to={v.to} level={k.error ? undefined : thresholdLevel(k.value, k.watching, k.warning)} kpi={k} />
        })}
      </div>
    </section>
  )
}

/** If the overdue cover does not come: the on-time arrivals (not from a Poor or Very poor
 * supplier) that cover the gap, a backup order for what they leave short, and the best
 * source for the part (all worked out in packweek.reorder, the same numbers as card 1). */
function Fallback({ r }: { r: ShortPart }) {
  const o = r.reorder!
  const lead = r.cover.some((c) => c.overdue) ? "If that fails: " : ""
  const covers = o.covers ?? []
  const got = covers.map((c) => `${units(c.quantity)} from ${c.supplier} due ${day(c.date)}`).join(", ")
  return (
    <p className="text-muted-foreground py-1" data-reorder>
      {o.quantity > 0
        ? `${lead || "Order now: "}${got ? `${got}, then ` : ""}${lead ? "order a backup of " : ""}${units(o.quantity)}${o.supplier ? ` from ${o.supplier}` : ""}.`
        : got
          ? `${lead}${got} cover${covers.length === 1 ? "s" : ""} it.`
          : ""}
      {o.supplier && o.leadDays != null ? ` Best source: ${o.supplier}, ${pct(o.onTimePct)} on time, about ${count(o.leadDays, "day")} from order to delivery.` : ""}
    </p>
  )
}

function ShortThisWeek({ b }: { b: Board }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <PackageX className="text-destructive size-5" aria-hidden /> Short this week
        </CardTitle>
      </CardHeader>
      <CardContent>
        {b.week.short.length === 0 ? (
          <EmptyState icon={CircleCheckBig} title="Every part is covered">
            Shippable stock covers all store orders due within {b.week.days} days.
          </EmptyState>
        ) : (
          <Table aria-label="Parts short this week">
            <TableHeader>
              <TableRow>
                <TableHead>Part</TableHead>
                <TableHead className="text-right">Need</TableHead>
                <TableHead className="text-right">Shippable</TableHead>
                <TableHead className="text-right">Arriving</TableHead>
                <TableHead className="text-right">Short</TableHead>
                <TableHead>What covers the gap</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {b.week.short.map((r) => (
                <TableRow key={r.productId}>
                  <TableCell>
                    <Link to={`/lots/${r.productId}`} className="inline-flex min-h-12 items-center font-medium underline underline-offset-4">
                      {r.name}
                    </Link>
                  </TableCell>
                  <TableCell className="text-right">{units(r.need)}</TableCell>
                  <TableCell className="text-right">{units(r.shippable)}</TableCell>
                  <TableCell className="text-right">
                    {units(r.arriving)}
                    <span className="text-muted-foreground block text-xs">{units(r.inTransit)} on the way</span>
                  </TableCell>
                  <TableCell className="text-right whitespace-normal">
                    {/* One truth with card 1: the part is short; the cell says whether what
                        arrives covers it in time, or only an overdue shipment or PO does. */}
                    {r.shortfall ? (
                      <Badge variant="destructive" data-status>
                        <PackageX aria-hidden /> {units(r.shortfall)} short, nothing arrives in time
                      </Badge>
                    ) : r.cover.some((c) => c.overdue) ? (
                      // Why short although enough is arriving: the shipment that covers it is
                      // overdue, and has not come.
                      <Tone level="bad">
                        {units(r.gap)} short now; the shipment that covers it is {count(r.cover.find((c) => c.overdue)!.daysOverdue, "day")} overdue.
                      </Tone>
                    ) : (
                      <Tone level="warn">{units(r.gap)} short; arrives in time</Tone>
                    )}
                  </TableCell>
                  {/* Wraps, one cover per line, so the column that answers card 1 stays in the card at 1280. */}
                  <TableCell className="whitespace-normal sm:min-w-64">
                    {r.cover.length ? (
                      r.cover.map((c) => (
                        <Tooltip key={(c.shipmentId ?? "") + c.poId + c.date}>
                          <TooltipTrigger asChild>
                            <Link to={`/suppliers/${c.supplierId}`} className="flex min-h-12 items-center gap-1.5 py-1 underline underline-offset-4">
                              <Truck className="text-muted-foreground size-5 shrink-0" aria-hidden />
                              {c.kind === "shipment"
                                ? `${c.carrier} shipment ${c.shipmentId?.slice(0, 8)}: ${units(c.quantity)}, ETA ${day(c.date)}`
                                : `${c.supplier} PO ${c.poId.slice(0, 8)}: ${units(c.quantity)} due ${day(c.date)}`}
                              {c.overdue ? ` (${c.daysOverdue} days overdue)` : ""}
                            </Link>
                          </TooltipTrigger>
                          <TooltipContent>
                            {c.kind === "shipment" ? `In transit from ${c.supplier}: chase the carrier` : "Still to ship: chase the supplier"}
                          </TooltipContent>
                        </Tooltip>
                      ))
                    ) : (
                      <Badge variant="destructive" data-status>
                        <PackageX aria-hidden /> Nothing arrives in time: order now
                      </Badge>
                    )}
                    {r.reorder && <Fallback r={r} />}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

export default function MondayPage() {
  const { data: b, error, loading, reload } = useBoard()
  const { isDone, set, busy } = useDone(b, reload)
  const toggle = async (item: ActionItem) => {
    const was = isDone(item)
    if (!(await set(item, !was)) || was || !b) return
    const n = b.actionItems.filter((a) => a === item || isDone(a)).length
    toast.success(`Done: ${KIND[item.kind].label.toLowerCase()}`, {
      description: offline ? `${n} of ${b.actionItems.length} done this morning.` : `${n} of ${b.actionItems.length} done. Closed in SCO.`,
      action: { label: "Undo", onClick: () => void set(item, false) },
    })
  }
  const firstOpen = b?.actionItems.findIndex((a) => !isDone(a)) ?? -1
  const now = b?.humidity?.now
  const chosen = useAsOf()
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader
        icon={CalendarCheck}
        title="Monday morning"
        description={
          b ? (
            // Which date each part is from, first at every width: the stock is the contest's
            // today, 11 Dec, as the organiser allowed (or the day picked in the menu), the
            // weather a forecast from this hour.
            <>
              <span className="text-foreground font-medium" data-asof-line>
                {chosen ? `Showing ${day(b.asof)}, picked in the menu.` : `Today: ${day(b.asof)} (the contest's today).`}
              </span>
              <span className="max-sm:hidden">
                {" "}Most urgent first.{chosen ? "" : " The menu picks another day."} Weather: {b.humidity?.source === "mock" ? "recorded forecast, replayed" : "live forecast"} from {now ? hour(now) : "the last check"}.
              </span>
            </>
          ) : (
            "Most urgent first."
          )
        }
      />
      {error && <ErrorState error={error} onRetry={reload} title="Could not load the board" />}
      {loading && !b && <Loading what="the board" tiles={6} cards={3} />}
      {b && (
        <>
          <section aria-labelledby="do-first" className="grid grid-cols-1 gap-3">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 id="do-first" className="text-xl font-semibold">
                Do first
              </h2>
              <Badge variant="secondary" className="text-base" data-status>
                <CircleCheckBig aria-hidden /> {b.actionItems.filter(isDone).length} of {b.actionItems.length} done
              </Badge>
            </div>
            {b.actionItems.length === 0 ? (
              <EmptyState icon={CircleCheckBig} title="Nothing urgent">
                No shortfall, no supplier to chase, nothing expired.
              </EmptyState>
            ) : (
              <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,30rem),1fr))] gap-3" data-user-content>
                {b.actionItems.map((a, i) => (
                  <ActionCard key={a.text} item={a} n={i + 1} done={isDone(a)} busy={busy === a.text} primary={i === firstOpen} onToggle={() => void toggle(a)} kpis={postedFor(b) ? undefined : (b.kpis ?? undefined)} chase={chaseLink(b, a)} />
                ))}
              </div>
            )}
          </section>
          <ShortThisWeek b={b} />
          {b.kpis && b.kpis.length > 0 ? (
            <ScoKpis kpis={b.kpis} posted={postedFor(b)} revenueShipped={b.revenue.shipped} onCards={new Set(postedFor(b) ? [] : b.actionItems.map((a) => CARD_KPI[a.kind]?.name).filter((n): n is string => !!n))} />
          ) : (
            // The offline board has no SCO KPIs. Booked: order value, open orders included; shipped: units sent.
            <p className="text-muted-foreground">
              <Link to="/orders" className="inline-flex min-h-12 items-center underline underline-offset-4">
                Revenue: {money0(b.revenue.total)} booked, {money0(b.revenue.shipped)} shipped
              </Link>
            </p>
          )}
        </>
      )}
    </div>
  )
}

import * as React from "react"
import type { LucideIcon } from "lucide-react"
import {
  ArrowRight,
  BarChart3,
  CalendarCheck,
  Check,
  ChevronDown,
  CircleCheckBig,
  Clock,
  CloudFog,
  Droplets,
  Gift,
  Hourglass,
  Monitor,
  PackageCheck,
  PackageX,
  Phone,
  ShoppingCart,
  Trash2,
  Truck,
  Undo2,
  UserRound,
} from "lucide-react"
import { Link } from "react-router"
import { toast } from "sonner"

import { SeverityBadge, Tone, thresholdLevel, type Level } from "@/components/badges"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { Spinner } from "@/components/ui/spinner"
import { BI_DASHBOARD, closeIssue, lineDone, offline, readyIssue, reopenIssue, setAsOf, setTick, useApi, useAsOf, useBoard, useTicks, type ActionItem, type Board, type CardKind, type PlanCard, type Kpi as ScoKpi, type ShortPart } from "@/lib/api"
import { TERMS, TODAY, count, day, hour, money0, pct, shipRef, units } from "@/lib/format"
import { cn } from "@/lib/utils"

/** The contest data's last day, Fri 11 Dec 2026, which the organiser said may be treated as today. */
const CONTEST_DAY = "2026-12-11"

/** The Monday after a day (the judges ask about a Monday; the data stops on Friday 11 Dec). */
function mondayAfter(iso: string): string {
  const d = new Date(`${iso.slice(0, 10)}T12:00:00Z`)
  d.setUTCDate(d.getUTCDate() + (((8 - d.getUTCDay()) % 7) || 7))
  return d.toISOString().slice(0, 10)
}

const KIND: Record<CardKind, { icon: LucideIcon; label: string; tone: string; link: (ref: string | null) => string; go: string }> = {
  short: { icon: PackageX, label: "Short on the shelf", tone: "text-destructive bg-destructive/10", link: (r) => `/lots/${r}`, go: "Open the item" },
  chase: { icon: Truck, label: "Overdue shipments", tone: "text-warning bg-warning/15", link: () => "/suppliers", go: "See the suppliers" },
  call: { icon: Phone, label: "Call a supplier", tone: "text-warning bg-warning/15", link: (r) => `/suppliers/${r}`, go: "Open the supplier" },
  pull: { icon: Trash2, label: "Pull expired stock", tone: "text-destructive bg-destructive/10", link: () => "/lots", go: "See the lots" },
  expiring: { icon: Hourglass, label: "Expiring soon", tone: "text-warning bg-warning/15", link: () => "/issues", go: "See the lots to mark down" },
  late: { icon: Clock, label: "Late store orders", tone: "text-warning bg-warning/15", link: () => "/orders", go: "See the orders" },
  damp: { icon: Droplets, label: "Damp air coming", tone: "text-chart-4 bg-chart-4/15", link: () => "/weather", go: "See the forecast" },
  suppliers: { icon: Phone, label: "Supplier calls", tone: "text-warning bg-warning/15", link: () => "/suppliers", go: "See the suppliers" },
}

/** A card's title. The damp-air card follows the act-now rule: "Damp air now" once a zone
 * reads at the damp line or over (the server's actNow), else "Damp air coming". */
const cardLabel = (c: PlanCard) => (c.kind === "damp" && c.actNow ? "Damp air now" : KIND[c.kind].label)

/** Cards ticked off this morning (today only). A card stands for "Do first" lines and each
 * line for SCO issues: "Done" closes them all in SCO and "Not done" opens them again, so
 * everyone sees the same ticks. A card is done when all its lines are. The offline board
 * file has no SCO behind it; there ticks last for this visit. */
function useDone(b: Board | undefined, reload: () => void) {
  const local = useTicks()
  const [busy, setBusy] = React.useState<string | null>(null)
  React.useEffect(() => {
    if (!offline) setTick(null)
  }, [b])
  const items = (c: PlanCard) => c.members.map((i) => b?.actionItems[i]).filter((a): a is ActionItem => !!a)
  const isDone = (c: PlanCard) => items(c).length > 0 && items(c).every((a) => lineDone(a, local))
  const set = async (c: PlanCard, done: boolean) => {
    setBusy(c.headline)
    try {
      for (const a of items(c)) {
        // A line can stand for several SCO issues (the mark-down lots): all of them change.
        if (!offline && a.uid && lineDone(a, local) !== done) {
          for (const uid of a.uids ?? [a.uid]) {
            await (done ? closeIssue(uid, `Done on the plan page: ${cardLabel(c).toLowerCase()}.`) : reopenIssue(uid))
          }
        }
        setTick(a.text, done)
      }
      if (!offline) reload()
      return true
    } catch (e) {
      toast.error("SCO did not take the change", { description: (e as Error).message })
      reload()
      return false
    } finally {
      setBusy(null)
    }
  }
  const note = (c: PlanCard) => items(c).find((a) => a.note)?.note
  /** A card for a later day: its issues stay open, and SCO notes the precaution is in hand. */
  const ready = async (c: PlanCard) => {
    setBusy(c.headline)
    try {
      for (const a of items(c)) for (const uid of a.uids ?? (a.uid ? [a.uid] : [])) await readyIssue(uid)
      toast.success("Noted in SCO: precautions taken", { description: "The card clears by itself once the damp air has passed." })
      reload()
    } catch (e) {
      toast.error("SCO did not take the note", { description: (e as Error).message })
    } finally {
      setBusy(null)
    }
  }
  return { isDone, set, busy, note, ready }
}

/** A percentage KPI as every page shows it: its exact share, raw / base to one decimal. SCO's
 * own value is rounded up to a whole number (1,989 of 2,455: 82); it is shown only when SCO
 * gives no counts, and then says so. */
const share = (k: ScoKpi) => (k.base ? pct((100 * (k.raw ?? 0)) / k.base) : `${k.value ?? "n/a"}% (SCO's rounded value)`)

/** The SCO Business KPI behind a card: its value is shown once, on the card. */
const CARD_KPI: Partial<Record<CardKind, { name: string; value: (k: ScoKpi) => string }>> = {
  expiring: { name: "StockExpiringRate", value: (k) => share(k) + ` of stock (${units(k.raw ?? 0)} units)` },
  late: { name: "LateStoreOrders", value: (k) => count(k.value ?? 0, "order") },
  damp: { name: "WarehouseHumidityHigh", value: (k) => count(k.value ?? 0, "spell") + " open" },
}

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

/** Where a card's main button goes: a short part's card to the supplier sheet of the overdue
 * shipment or PO to chase (else the item's lots); the supplier card to the first supplier
 * to call, whose sheet starts with what to ask. In a preview the mark-down card opens the
 * lots: this week's lots to mark down are a row of today's SCO issues on the Issues page. */
/** A card's Details lines as blocks: a line starting "- " is a list item, and items in a row
 * form one short list (the server writes the counts behind a chance or the options that way). */
function detailBlocks(lines: string[]): (string | string[])[] {
  const out: (string | string[])[] = []
  for (const l of lines) {
    if (!l.startsWith("- ")) out.push(l)
    else if (Array.isArray(out[out.length - 1])) (out[out.length - 1] as string[]).push(l.slice(2))
    else out.push([l.slice(2)])
  }
  return out
}

function cardLink(b: Board, card: PlanCard, preview: boolean): { to: string; go: string } | undefined {
  if (preview && card.kind === "expiring") return { to: "/lots", go: "See the lots" }
  // The mark-down card opens Issues, where this week's lots are one row, soonest expiry first.
  const week = b.expiring?.summary?.weeks?.[0]?.lots
  if (card.kind === "expiring" && week) return { to: "/issues", go: `See the ${week} lots` }
  if (card.kind === "suppliers" && card.lines[0]) return { to: `/suppliers/${card.lines[0].supplierId}`, go: "Open the first call" }
  if (card.kind !== "short") return undefined
  const c = b.week.atRisk.find((r) => r.productId === card.ref)?.cover.find((x) => x.overdue)
  return c ? { to: `/suppliers/${c.supplierId}`, go: c.kind === "shipment" ? "Open the shipment to chase" : "Open the PO to chase" } : undefined
}

/** One plan card: what to do (headline), who does it, the one next step, and the rest behind
 * "Details": the reasons, the supplier list, the SCO KPI behind it. */
function ActionCard({ card: given, n, done, busy, primary, onToggle, onReady, kpis, link, preview, note, asof }: { card: PlanCard; n: number; done: boolean; busy: boolean; primary: boolean; onToggle: () => void; onReady?: () => void; kpis?: ScoKpi[]; link?: { to: string; go: string }; preview: boolean; note?: string | null; asof?: string }) {
  // The supplier card comes from the server as it is: GET /board already counts only the
  // calls still open (board.calls_logged), so the page recounts nothing.
  const card = given
  const k = KIND[card.kind]
  const ck = CARD_KPI[card.kind]
  const kpi = ck && kpis?.find((x) => x.name === ck.name)
  const more = !!card.figure || !!card.rule || card.details.length > 0 || (card.oddsTables?.length ?? 0) > 0 || card.lines.length > 0 || (card.chaseLines?.length ?? 0) > 0 || !!(kpi && ck)
  // The details are drawn only while open, so a closed card holds no hidden links.
  const [open, setOpen] = React.useState(false)
  const [moreOpen, setMoreOpen] = React.useState(false)
  // Details opens with two short sentences at most; a few more lines are under "More about
  // this" (board.card_more, six at most); the rest is on the page the card's button opens.
  const brief = card.brief ?? []
  const moreLines = card.more ?? [card.rule, ...card.details.filter((d) => !brief.includes(d))].filter((d): d is string => !!d)
  // The overdue shipments are listed on the card only when they are the card (no call due).
  const chase = card.kind === "chase" ? (card.chaseLines ?? []) : []
  const hasMore = moreLines.length > 0 || (card.oddsTables?.length ?? 0) > 0 || card.lines.length > 0 || chase.length > 0 || !!(kpi && ck)
  // A card for an event still ahead is not done before its day (it can be opened again if it was).
  const later = !done && !!card.startsOn && !!asof && card.startsOn > asof.slice(0, 10)
  return (
    <Card className={cn("gap-2 py-3 sm:gap-3 sm:py-4", done && "bg-muted/60")} data-action-card data-card-kind={card.kind} data-headline={card.headline}>
      <CardHeader className="px-4">
        {/* On a phone the sentence runs under the icon, across the whole card. */}
        {/* On a phone the face is compact (screen check S6: half the screen at most): no icon
            box, so the label, owner and severity share one line above the number. */}
        <div className="grid grid-cols-1 items-center gap-x-3 gap-y-1 sm:grid-cols-[auto_minmax(0,1fr)] sm:items-start">
          <div className={cn("flex size-10 shrink-0 items-center justify-center rounded-lg max-sm:hidden sm:row-span-2", k.tone)}>
            <k.icon className="size-5" aria-hidden />
          </div>
          <div className="contents">
            <CardDescription className="flex flex-wrap items-center gap-x-2">
              <span className="font-medium">{n}.</span> {cardLabel(card)}
              {/* Who acts, at every width: the line a manager forwarding work needs. */}
              <span className="inline-flex items-center gap-1" data-owner>
                <UserRound className="size-5" aria-hidden /> {card.owner}
              </span>
              {/* High severity (as its SCO issue): the mark-down at SCO's warning level, an order that cannot wait. */}
              {!done && card.severity <= 1 && <SeverityBadge severity={card.severity} />}
              {/* The damp-air estimate alone is a watch, one level under High (only a reading makes it High). */}
              {!done && card.kind === "damp" && card.severity === 2 && <SeverityBadge severity={2} watch />}
              {done && (
                <Badge variant="secondary" data-status>
                  <Check aria-hidden /> Done
                </Badge>
              )}
            </CardDescription>
            {/* One number and a few words; the sentence and its cause are under Details. */}
            <CardTitle className="flex flex-wrap items-baseline gap-x-2 leading-snug font-medium sm:col-span-1 sm:col-start-2" data-user-content data-figure>
              {card.figure ? (
                <>
                  {/* A modelled figure says so in the same large type as its number. */}
                  {card.figure.qualifier && <span className="text-2xl font-semibold sm:text-3xl" data-qualifier>{card.figure.qualifier}</span>}
                  <span className="text-2xl font-semibold tabular-nums sm:text-3xl">{card.figure.value}</span>{" "}
                  <span className="text-base sm:text-lg">{card.figure.label}</span>
                </>
              ) : (
                <span className="text-lg">{card.headline}</span>
              )}
            </CardTitle>
          </div>
        </div>
      </CardHeader>
      {/* The next step is shown at every width; on a phone it follows the buttons, so the
          main action stays whole and mid-screen on the first screen (screen check U5 R9). */}
      <div className="grid gap-1 px-4 max-sm:order-last sm:pl-17">
        <p className="text-muted-foreground" data-user-content data-next-step>
          {/* A step that already says when ("Now: ...") is not prefixed again. */}
          {card.nextStep.startsWith("Now: ") ? card.nextStep : `Next: ${card.nextStep}`}
          {done && note ? ` SCO note: ${note}` : ""}
        </p>
        {more && (
          <details className="group" data-card-details open={open} onToggle={(e) => setOpen((e.currentTarget as HTMLDetailsElement).open)}>
            <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">Details</summary>
            {open && (
            <div className="text-muted-foreground grid max-w-[75ch] gap-2" data-user-content data-card-brief>
              {/* Two short sentences at most (board.card_brief); the rest one more click away. */}
              {brief.map((t) => (
                <p key={t}>{t}</p>
              ))}
              {hasMore && (
                <details className="group/more" data-card-more open={moreOpen} onToggle={(e) => setMoreOpen((e.currentTarget as HTMLDetailsElement).open)}>
                  <summary className="text-foreground inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">More about this</summary>
                  {moreOpen && (
                  <div className="grid gap-2">
              {detailBlocks(moreLines).map((b) =>
                typeof b === "string" ? (
                  <p key={b}>{b}</p>
                ) : (
                  <ul key={b.join("|")} className="grid list-disc gap-1 pl-5" data-detail-list>
                    {b.map((d) => (
                      <li key={d}>{d}</li>
                    ))}
                  </ul>
                ),
              )}
              {card.oddsTables?.map((t) => (
                // An overdue arrival's chance by day. The last column counts the supplier's past
                // deliveries that ran as late (the line above says which), not open orders.
                <div key={t.label} className="grid gap-1" data-odds-table>
                  <p className="text-foreground">{t.label}. {t.basis.replace(/\.$/, ":")}</p>
                  <table className="w-auto border-collapse tabular-nums" aria-label={`${t.label}: chance it is in, by day`}>
                    <thead>
                      <tr className="border-b">
                        <th scope="col" className="py-1 pr-4 text-left font-medium">By</th>
                        <th scope="col" className="py-1 pr-4 text-right font-medium">Chance</th>
                        <th scope="col" className="py-1 pr-4 text-right font-medium">Could be</th>
                        <th scope="col" className="py-1 text-right font-medium">Of those {t.rows[0]?.of}, in</th>
                      </tr>
                    </thead>
                    <tbody>
                      {t.rows.map((r) => (
                        <tr key={r.day} className="border-b last:border-0">
                          <td className="py-1 pr-4">{r.day === asof?.slice(0, 10) ? "Today" : day(r.day)}</td>
                          <td className="py-1 pr-4 text-right">{r.pct}%</td>
                          <td className="py-1 pr-4 text-right">{r.low != null && r.high != null ? `${r.low} to ${r.high}%` : r.pct >= 100 ? "sure" : "n/a"}</td>
                          <td className="py-1 text-right">{r.came}</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              ))}
              {card.lines.length > 0 && (
                <ul className="grid gap-1" aria-label="Suppliers to call, in order">
                  {card.lines.map((l, i) => (
                    <React.Fragment key={l.supplierId}>
                      {/* The reason heads its run, as on Suppliers: chase today, then review. */}
                      {l.group && card.groups && l.group !== card.lines[i - 1]?.group && (
                        <li className="text-foreground mt-1 font-medium" data-call-group={l.group}>{card.groups[l.group]}</li>
                      )}
                      <li>
                        <Link to={`/suppliers/${l.supplierId}`} className="text-foreground inline-flex min-h-12 items-center underline underline-offset-4">
                          {l.text}
                        </Link>
                      </li>
                    </React.Fragment>
                  ))}
                </ul>
              )}
              {chase.length > 0 && (
                // One line per supplier, its shipments oldest first; each opens that supplier's sheet.
                <ul className="grid gap-1" aria-label="Overdue shipments by supplier" data-chase-lines>
                  {chase.map((l) => (
                    <li key={l.supplierId}>
                      <Link to={`/suppliers/${l.supplierId}`} className="text-foreground inline-flex min-h-12 items-center underline underline-offset-4">
                        {l.text}
                      </Link>
                    </li>
                  ))}
                </ul>
              )}
              {kpi && ck && (
                <p>
                  <KpiChip kpi={kpi} value={ck.value(kpi)} />
                </p>
              )}
              {/* The words a first-time reader may not know, in one line where they first appear. */}
              {card.kind === "suppliers" && <p data-legend>{TERMS.otif} {TERMS.bands}</p>}
              {card.kind === "damp" && <p data-legend>{TERMS.dewPoint}</p>}
                  </div>
                  )}
                </details>
              )}
            </div>
            )}
          </details>
        )}
      </div>
      {/* On a phone the main action of the page is a full-width button; on the other cards the
          button and Done share one row, so the cards stay short, unless Done waits for a later
          day: its longer label then takes a row of its own, so neither button is squeezed. */}
      <CardContent className={cn("gap-2 px-4 sm:flex sm:flex-wrap sm:pl-17", primary || (later && !preview) ? "grid grid-cols-1" : "flex")}>
        <Button asChild variant={primary ? "default" : "outline"} size="sm" className="max-sm:flex-1" data-primary={primary || undefined}>
          <Link to={link?.to ?? k.link(card.ref)}>
            {link?.go ?? k.go} <ArrowRight />
          </Link>
        </Button>
        {!preview && (
          later ? (
            // Damp air still ahead: what Sam does now is take the precautions and say so; the
            // card (its SCO issue) clears by itself once the damp air has passed.
            <span className="grid gap-1" data-later>
              {note?.startsWith("Precautions taken") || note?.startsWith("Ready:") ? (
                <Badge variant="secondary" data-status data-ready className="w-fit">
                  <Check aria-hidden /> Precautions taken: noted in SCO
                </Badge>
              ) : (
                <Button variant="outline" size="sm" className="w-fit" onClick={onReady} disabled={busy || offline} title="Notes in SCO that the dock doors are shut and soft stock is covered">
                  {busy ? <Spinner /> : <Check />} Precautions taken
                </Button>
              )}
              <span className="text-muted-foreground text-sm" data-later-why>
                {card.when ?? `${card.startsAt ? `Do it before ${hour(card.startsAt)}. ` : ""}Clears by itself ${card.endsAt ? `after ${hour(card.endsAt)}` : "once the damp air passes"}.`}
              </span>
            </span>
          ) : (
          <Button variant="outline" size="sm" onClick={onToggle} aria-pressed={done} disabled={busy} title={offline ? "Kept for this visit" : "Closes or opens the card's issues in SCO"}>
            {busy ? <Spinner /> : done ? <Undo2 /> : <Check />} {done ? "Not done" : "Done"}
          </Button>
          )
        )}
      </CardContent>
    </Card>
  )
}

/** True from 640 px up (Tailwind's sm), known on the first render so nothing jumps. */
function useWide() {
  const q = "(min-width: 640px)"
  const [wide, setWide] = React.useState(() => typeof window === "undefined" || window.matchMedia(q).matches)
  React.useEffect(() => {
    const m = window.matchMedia(q)
    const on = () => setWide(m.matches)
    m.addEventListener("change", on)
    return () => m.removeEventListener("change", on)
  }, [])
  return wide
}

/** On a phone a section below the plan is folded behind one line, so the first screens are
 * what Sam acts on; from 640 px up it is shown as is, unless always (folded at every width:
 * the SCO KPIs, whose figures the cards already carry). Drawn only while open. */
function PhoneFold({ title, children, always = false }: { title: string; children: React.ReactNode; always?: boolean }) {
  const wide = useWide()
  const [open, setOpen] = React.useState(false)
  if (wide && !always) return <>{children}</>
  return (
    <details className="group rounded-xl border px-4" data-phone-fold open={open} onToggle={(e) => setOpen((e.currentTarget as HTMLDetailsElement).open)}>
      <summary className="flex min-h-12 cursor-pointer items-center justify-between gap-2 font-medium">
        {title} <ChevronDown className="size-5 transition-transform group-open:rotate-180" aria-hidden />
      </summary>
      {open && <div className="grid gap-4 pb-4">{children}</div>}
    </details>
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
          <CardDescription title={label.includes("OTIF") ? TERMS.otif : undefined}>{label}</CardDescription>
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
function ScoKpis({ kpis, onCards, revenueShipped }: { kpis: ScoKpi[]; onCards: Set<string>; revenueShipped: number }) {
  const show: Record<string, { icon: LucideIcon; to: string; sub: (k: ScoKpi) => string; value: (k: ScoKpi) => string }> = {
    // SCO rounds a percentage KPI up, so its share is raw / base, to one decimal. SupplierOTIF
    // is a raw KPI whose value is that share already (81.0): shown as SCO gives it.
    SupplierOTIF: {
      icon: Truck,
      to: "/suppliers",
      value: (k) => (k.value != null ? pct(Number(k.value)) : share(k)),
      sub: (k) => (k.base ? `${units(k.raw ?? 0)} of ${units(k.base)} PO lines on time in full` : "all suppliers"),
    },
    LatePOLines: { icon: Clock, to: "/suppliers", value: (k) => units(k.value ?? 0), sub: () => "PO lines due, not on time in full: late or not in" },
    StockExpiringRate: {
      icon: Hourglass,
      to: "/lots",
      value: (k) => share(k),
      sub: (k) => `${units(k.raw ?? 0)} units can't reach stores in time`,
    },
    StockPackFirst: {
      icon: PackageCheck,
      to: "/issues",
      value: (k) => share(k),
      sub: (k) => `${units(k.raw ?? 0)} units to pick first`,
    },
    LateStoreOrders: { icon: ShoppingCart, to: "/orders", value: (k) => units(k.value ?? 0), sub: () => "store orders past their ship date" },
    RevenueByBasket: { icon: Gift, to: "/orders", value: (k) => money0(k.value ?? 0), sub: () => `booked; ${money0(revenueShipped)} shipped` },
    WarehouseHumidityHigh: { icon: Droplets, to: "/weather", value: (k) => units(k.value ?? 0), sub: () => "damp-air spells open (forecast and zone sensors)" },
    OutdoorHumidityHigh: { icon: CloudFog, to: "/weather", value: (k) => units(k.value ?? 0), sub: () => "hours at 85% or more outdoors" },
  }
  const rest = kpis.filter((k) => show[k.name] && !onCards.has(k.name))
  return (
    <section aria-labelledby="in-sco" className="grid grid-cols-1 gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 id="in-sco" className="flex items-center gap-2 text-xl font-semibold">
            <BarChart3 className="size-5" aria-hidden /> SCO KPIs
          </h2>
          {onCards.size > 0 && <p className="text-muted-foreground max-sm:hidden">The rest are on the cards above.</p>}
        </div>
      </div>
      <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,15rem),1fr))] gap-4" data-user-content>
        {rest.map((k) => {
          const v = show[k.name]
          return <Kpi key={k.name} icon={v.icon} label={k.label ?? k.name} value={k.error ? "n/a" : v.value(k)} sub={k.error ? "SCO did not answer" : v.sub(k)} to={v.to} level={k.error ? undefined : thresholdLevel(k.value, k.watching, k.warning)} kpi={k} />
        })}
      </div>
      <BiTiles />
    </section>
  )
}

type BiTile = { name: string; label: string; format: string; value: number | null; who?: string }

/** The IRIS BI dashboard's "Warehouse today" numbers, read through IRIS BI from the same KPI
 * (GET /bi: Packline/Warehouse), so Sam sees them here without the dashboard's own sign-in. */
function BiTiles() {
  const { data } = useApi<{ caption: string; tiles: BiTile[] }>(offline ? null : "bi")
  if (offline || !data?.tiles?.length) return null
  const isPct = (t: BiTile) => t.label.includes("%")
  const label = (t: BiTile) => t.label.replace(/^% |\s%$/g, "").replace(/^./, (c) => c.toUpperCase())
  const value = (t: BiTile) =>
    t.value == null ? "n/a" : t.format.startsWith("$") ? money0(t.value) : isPct(t) ? pct(t.value) : units(t.value)
  return (
    // From 640 px up, as the dashboard itself (a desktop view); a phone has the SCO KPIs above.
    <div className="grid gap-2 max-sm:hidden" data-bi-tiles>
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-semibold">{data.caption}, as on the warehouse dashboard (IRIS BI)</h3>
        {/* On a phone the link is in the menu, marked as a desktop view. */}
        <a href={BI_DASHBOARD} className="inline-flex min-h-12 items-center gap-1.5 underline underline-offset-4 max-sm:hidden">
          <Monitor className="size-5" aria-hidden /> Warehouse dashboard
        </a>
      </div>
      <dl className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,11rem),1fr))] gap-x-4 gap-y-3 rounded-xl border p-4" data-user-content>
        {data.tiles.map((t) => (
          <div key={t.name} data-bi-tile={t.name}>
            <dt className="text-muted-foreground" title={t.label.includes("OTIF") ? TERMS.otif : undefined}>
              {label(t)}
              {t.who ? `: ${t.who}` : ""}
            </dt>
            <dd className="text-xl font-semibold tabular-nums">{value(t)}</dd>
          </div>
        ))}
      </dl>
    </div>
  )
}

/** If the overdue cover does not come: the on-time arrivals (not from a Poor or Very poor
 * supplier) that cover the gap, a backup order for what they leave short, and the best
 * source, by its on-time record for this part, else overall (all worked out in
 * packweek.reorder, the same numbers as card 1). */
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
      {o.supplier && o.leadDays != null
        ? ` Best source: ${o.supplier}, ${pct(o.onTimePct)} on time ${o.onTimeFor === "part" ? `for ${r.name} over ${count(o.deliveries ?? 0, "delivery", "deliveries")}` : "overall"}, about ${count(o.leadDays, "day")} from order to delivery.`
        : ""}
    </p>
  )
}

function ShortThisWeek({ b }: { b: Board }) {
  // The end of the week by name (a preview names its own days, never "today" or "now").
  const by = day(new Date(Date.parse(b.asof) + b.week.days * 864e5).toISOString())
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2">
          <PackageX className="text-destructive size-5" aria-hidden /> Short on the shelf
        </CardTitle>
        <CardDescription>
          Parts that store orders due by <span data-user-content>{by}</span> need, beyond the stock that can still ship to stores.
        </CardDescription>
      </CardHeader>
      <CardContent>
        {b.week.short.length === 0 ? (
          <EmptyState icon={CircleCheckBig} title="Every part is covered">
            Shippable stock covers all store orders due within {b.week.days} days.
          </EmptyState>
        ) : (
          <Table aria-label="Parts short on the shelf">
            <TableHeader>
              <TableRow>
                <TableHead>Part</TableHead>
                <TableHead>Short now</TableHead>
                <TableHead>On the way</TableHead>
                <TableHead>When it is in</TableHead>
                <TableHead>Late deliveries to chase</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {b.week.short.map((r) => {
                // Each cell is one plain fact, so a row reads once, left to right.
                const late = r.cover.filter((c) => c.overdue)
                return (
                  <TableRow key={r.productId} data-short-row>
                    <TableCell className="whitespace-normal">
                      <Link to={`/lots/${r.productId}`} className="inline-flex min-h-12 items-center font-medium underline underline-offset-4">
                        {r.name}
                      </Link>
                    </TableCell>
                    <TableCell className="whitespace-normal">
                      <Tone level="bad" className="font-medium">
                        {units(r.gap)} short now
                      </Tone>
                      <span className="text-muted-foreground block text-xs">
                        needs {units(r.need)}, has {units(r.shippable)}
                      </span>
                    </TableCell>
                    <TableCell className="whitespace-normal">{units(r.arriving)} on the way</TableCell>
                    <TableCell className="min-w-36 whitespace-normal">
                      {/* One truth with card 1 (the shortfall maths): what is due this week
                          covers the gap, or leaves a shortfall to order. */}
                      {r.shortfall ? (
                        <Badge variant="destructive" data-status>
                          <PackageX aria-hidden /> {units(r.shortfall)} will not come by {by}: order now
                        </Badge>
                      ) : (
                        // The same phrase as the cards (cover.when): one rule, one date.
                        <Tone level="warn">{r.when ?? `in by ${by}`}</Tone>
                      )}
                    </TableCell>
                    {/* Every text cell wraps (one delivery per line), so the table stays in the card at 1280. */}
                    <TableCell className="whitespace-normal sm:min-w-64">
                      {late.length
                        ? late.map((c) => (
                            <Tooltip key={(c.shipmentId ?? "") + c.poId + c.date}>
                              <TooltipTrigger asChild>
                                <Link
                                  to={`/suppliers/${c.supplierId}`}
                                  aria-label={`Chase ${shipRef(c)}: ${units(c.quantity)} from ${c.supplier}, ${count(c.daysOverdue, "day")} late`}
                                  className="flex min-h-12 items-center gap-1.5 py-1 underline underline-offset-4"
                                >
                                  <Truck className="text-muted-foreground size-5 shrink-0" aria-hidden />
                                  {`${units(c.quantity)} from ${c.supplier}, ${count(c.daysOverdue, "day")} late`}
                                </Link>
                              </TooltipTrigger>
                              <TooltipContent>
                                {c.kind === "shipment" ? `${shipRef(c)}: in transit, chase the carrier` : `${shipRef(c)}: still to ship, chase the supplier`}
                              </TooltipContent>
                            </Tooltip>
                          ))
                        : r.cover.length === 0 && (
                            <Badge variant="destructive" data-status>
                              <PackageX aria-hidden /> Nothing arrives in time: order now
                            </Badge>
                          )}
                      {late.length === 0 && r.cover.length > 0 && <span className="text-muted-foreground">None</span>}
                      {/* The backup plan and best source, one tap away, so the row reads at a glance. */}
                      {r.reorder && (
                        <details className="mt-2" data-reorder-details>
                          <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">Details</summary>
                          <Fallback r={r} />
                        </details>
                      )}
                    </TableCell>
                  </TableRow>
                )
              })}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

export default function MondayPage() {
  const { data: b, error, loading, reload } = useBoard()
  const { isDone, set, busy, note, ready } = useDone(b, reload)
  const toggle = async (card: PlanCard) => {
    const was = isDone(card)
    if (!(await set(card, !was)) || was || !b) return
    const n = b.cards.filter((c) => c === card || isDone(c)).length
    toast.success(`Done: ${cardLabel(card).toLowerCase()}`, {
      description: offline ? `${n} of ${b.cards.length} done this morning.` : `${n} of ${b.cards.length} done. Closed in SCO.`,
      action: { label: "Undo", onClick: () => void set(card, false) },
    })
  }
  const preview = !!useAsOf()
  const done = (c: PlanCard) => !preview && isDone(c)
  const firstOpen = b?.cards.findIndex((c) => !done(c)) ?? -1
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader
        icon={CalendarCheck}
        phoneDescription
        title="Plan for the day"
        description={
          b ? (
            // Which date it is, first at every width: the contest's today, 11 Dec, as the
            // organiser allowed, or a preview of Monday (the button below).
            <>
              <span className="text-foreground font-medium" data-asof-line>
                {preview ? "Preview of " : ""}
                <span data-user-content>{day(b.asof)}</span>
                {/* Why that day: the contest data ends on Fri 11 Dec (on a phone, a short form). */}
                {preview ? "." : b.asof.slice(0, 10) !== CONTEST_DAY ? ": today." : (
                  <>
                    <span className="max-sm:hidden" data-asof-why>, the last day of the contest data.</span>
                    <span className="sm:hidden">: the contest&apos;s today.</span>
                  </>
                )}
              </span>
            </>
          ) : (
            "What to act on today comes first."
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
                Tasks, in order
              </h2>
              {!preview && (
                <Badge variant="secondary" className="text-base" data-status>
                  <CircleCheckBig aria-hidden /> <span data-user-content>{b.cards.filter(isDone).length}/{b.cards.length}</span> done
                </Badge>
              )}
            </div>
            {b.cards.length === 0 ? (
              <EmptyState icon={CircleCheckBig} title="Nothing urgent">
                No shortfall, no supplier to chase, nothing expired.
              </EmptyState>
            ) : (
              <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,30rem),1fr))] gap-3" data-user-content>
                {b.cards.map((c, i) => (
                  <ActionCard key={c.kind + (c.ref ?? "")} card={c} n={i + 1} done={done(c)} busy={busy === c.headline} primary={i === firstOpen} onToggle={() => void toggle(c)} onReady={() => void ready(c)} kpis={b.kpis ?? undefined} link={cardLink(b, c, preview)} preview={preview} note={note(c)} asof={b.asof} />
                ))}
              </div>
            )}
            {/* No damp spell forecast: said where the damp-air card would be, never just left out. */}
            {b.dampNote && !preview && (
              <p className="text-muted-foreground flex items-start gap-2" data-damp-note data-user-content>
                <Droplets className="mt-0.5 size-5 shrink-0" aria-hidden /> {b.dampNote}
              </p>
            )}
            {/* One control: Monday's view of Friday's data, read only (the banner says so). */}
            {!preview && !offline && (
              <Button variant="outline" className="min-h-12 justify-self-start" onClick={() => setAsOf(mondayAfter(TODAY))} data-monday-preview>
                <CalendarCheck aria-hidden /> See {day(mondayAfter(TODAY))}
              </Button>
            )}
            {/* A gap this week's arrivals cover is a row of "Short on the shelf" below, with
                its date and the late delivery to chase: not repeated here as a line of its own. */}
          </section>
          <PhoneFold title={`Short on the shelf: ${count(b.week.short.length, "part")}`}>
            <ShortThisWeek b={b} />
          </PhoneFold>
          {b.kpis && b.kpis.length > 0 ? (
            <PhoneFold title="SCO KPIs" always>
              <ScoKpis kpis={b.kpis} revenueShipped={b.revenue.shipped} onCards={new Set(b.cards.map((c) => CARD_KPI[c.kind]?.name).filter((n): n is string => !!n))} />
            </PhoneFold>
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

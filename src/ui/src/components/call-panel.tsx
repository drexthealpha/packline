import * as React from "react"
import { ArrowLeft, CalendarDays, CircleCheck, ClipboardCopy, FileText, PhoneCall, Truck } from "lucide-react"
import { toast } from "sonner"

import { Button } from "@/components/ui/button"
import { ScrollArea } from "@/components/ui/scroll-area"
import { SheetDescription, SheetFooter, SheetHeader, SheetTitle } from "@/components/ui/sheet"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { logCall, offline, reopenIssue, undoDate, useBoard, type CallAnswer, type Supplier, type SupplierDetail } from "@/lib/api"
import { TODAY, count, day, logged, money, num1, pct, poName, shipRef, units, weekEnd } from "@/lib/format"

// The call sheet opens on the right: its messages show bottom left, so they cover none of it.
const SHEET_SIDE = "bottom-left" as const

type OpenPO = SupplierDetail["openPOs"][number]

/** How many of the orders to ask about show open; the rest are folded (about four things held
 * in mind at once, UX law U3 R2). */
const FIRST = 4

/** What the call's count is made of, so it reads beside the Suppliers page's "Due this week":
 * "3 overdue shipments and 11 orders due this week". */
function askedWords(asks: { kind: "PO" | "shipment" }[]): string {
  const ships = asks.filter((a) => a.kind === "shipment").length
  const pos = asks.length - ships
  const out = [ships ? count(ships, "overdue shipment") : "", pos ? `${count(pos, "order")} due this week` : ""].filter(Boolean).join(" and ")
  return out.charAt(0).toUpperCase() + out.slice(1)
}

/** What Sam says on the phone, at most four points (UX law U3 R2: about four things held in
 * mind): the record, the POs due this week (listed in full below the points), and what is
 * on the way but already late. */
function talkingPoints(s: Supplier, due: OpenPO[] | undefined, by: string, d?: SupplierDetail): string[] {
  const lines = [
    `On time in full: ${pct(s.otifPct)}, ${s.linesOtif ?? 0} of ${count(s.linesDue ?? 0, "PO line")} due came on time in full; ${count(s.lateDeliveries, "late delivery", "late deliveries")}, ${num1(s.avgDaysLate)} days late on average.`,
  ]
  // Everything it still owes by the end of the week, part-shipped balances too (board.owed_pos).
  const n = due?.length ?? s.openPOsDueSoon
  const left = due ? due.reduce((t, p) => t + (p.unitsLeft ?? 0), 0) : s.unitsOwedSoon ?? 0
  const part = due ? due.filter((p) => p.partShipped).length : s.partShippedDueSoon ?? 0
  if (n) lines.push(`Confirm a ship date for ${n === 1 ? "the PO" : `each of the ${n} POs`} due by ${by}: ${count(left, "unit")} still to ship${part ? `, ${part} of them part-shipped balances` : ""}.`)
  // Oldest first, by PO and carrier (as the plan's overdue line names them): what they know it by.
  // The PO and tracking numbers of each are in the answer list below, not in the points.
  if (d?.overdueInTransit.length) lines.push(`${count(d.overdueInTransit.length, "shipment")} on the way and past the PO date, the oldest ${count(Math.max(...d.overdueInTransit.map((t) => t.daysLate)), "day")} late.`)
  return lines
}

/** "380 × Gingerbread House Kit, 63 of 180 × Candy Canes (12 ct)": what is still to ship. */

/** The next 60 days from the Plan's today, as ISO dates (local calendar, no time zone shift). */
function nextDays(today: string): string[] {
  const [y, m, d] = today.split("-").map(Number)
  return Array.from({ length: 60 }, (_, i) => {
    const t = new Date(Date.UTC(y, m - 1, d + i))
    return t.toISOString().slice(0, 10)
  })
}

export const poLines = (p: OpenPO) =>
  p.lines.map((l) => `${l.ordered != null && l.ordered > l.quantity ? `${units(l.quantity)} of ${units(l.ordered)}` : units(l.quantity)} × ${l.name}`).join(", ")
const poItems = poLines

const poLine = (p: OpenPO) =>
  `${poName(p.poId)}, due ${day(p.requestedDeliveryDate)}, ${p.partShipped && p.unitsOrdered != null ? `part-shipped: ${units(p.unitsLeft ?? 0)} of ${units(p.unitsOrdered)} units still to ship` : "not shipped yet"}, ${money(p.value)}`

/** What this supplier owes for this week's short parts and is overdue (carrier, shipment
 * id, part, due date): the same list as Monday's card 1, the thing to chase on the call. */
export function ChaseList({ supplierId }: { supplierId: string }) {
  const { data: b } = useBoard()
  // The board's one chase list (board.chase_by_supplier): every arrival card 1 says to chase.
  const chase = b?.suppliers.find((s) => s.supplierId === supplierId)?.chase ?? []
  if (!chase.length) return null
  return (
    <ul className="text-warning mb-3 grid gap-1" aria-label="To chase for this week's short parts" data-user-content data-chase>
      {chase.map((c) => (
        <li key={(c.shipmentId ?? "") + c.poId} className="flex items-start gap-2">
          <Truck className="mt-1 size-5 shrink-0" aria-hidden />
          {/* What it is on the face; its PO and tracking numbers under Details. */}
          <span className="grid">
            <span>{`Chase the ${c.kind === "shipment" && c.carrier ? `${c.carrier} shipment` : "PO"} of ${units(c.quantity)} ${c.part}, due ${day(c.date)} (${count(c.daysOverdue, "day")} overdue).`}</span>
            <details>
              <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Details</summary>
              <span>{shipRef(c)}</span>
            </details>
          </span>
        </li>
      ))}
    </ul>
  )
}

/** The call, on the supplier's own sheet: the sheet's details give way to what to say, the
 * orders to ask about and the answers, so the call is one surface (no window on top of the
 * sheet). Logging it saves the call and its dates in SCO; the sheet closes once every order has
 * an answer, and stays open on the rest until then. */
export function CallPanel({ supplier, detail, onBack, onLogged, onSaved }: { supplier: Supplier; detail?: SupplierDetail; onBack: () => void; onLogged: () => void; onSaved?: () => void }) {
  const { reload, data: b } = useBoard()
  const by = weekEnd(b?.asof ?? TODAY)
  const d = detail
  const due = d?.openPOs.filter((p) => p.dueSoon)
  const points = talkingPoints(supplier, due, by, d)
  const [note, setNote] = React.useState("")
  // The answers given on this call, by order: a new date (saved in SCO's PO or shipment) or
  // "onTime" (on time as planned); rest: every other order it asks about is on time.
  const [answers, setAnswers] = React.useState<Record<string, string>>({})
  const [rest, setRest] = React.useState(false)
  const [moreOpen, setMoreOpen] = React.useState(false)
  const asks = d?.asks ?? [
    ...(d?.overdueInTransit ?? []).map((t) => ({ ref: t.shipmentId, kind: "shipment" as const, label: shipRef(t) })),
    ...(due ?? []).map((p) => ({ ref: p.poId, kind: "PO" as const, label: poName(p.poId) })),
  ]
  const before = d?.answers ?? {}
  const open_ = asks.filter((a) => !before[a.ref])
  const given = Object.entries(answers).filter(([, v]) => v)
  const today = b?.asof ?? TODAY
  const [busy, setBusy] = React.useState(false)
  // What the line under the answers says once SCO has the call (it said "Not saved
  // yet" for the 6 s the save took).
  const [saved, setSaved] = React.useState("")
  // A double click fires twice before the button re-renders disabled: one call at a time.
  const sending = React.useRef(false)
  const id = `call-note-${supplier.supplierId}`
  const set = (ref: string, v: string) => (setSaved(""), setAnswers((a) => ({ ...a, [ref]: a[ref] === v ? "" : v })))
  // The call goes into SCO; its line closes once every order it asks about has an answer.
  const log = async () => {
    if (sending.current) return
    sending.current = true
    setBusy(true)
    setSaved("")
    try {
      const sent: CallAnswer[] = given.map(([ref, v]) => (v === "onTime" ? { ref, onTime: true } : { ref, date: v }))
      const r = await logCall(supplier.supplierId, note.trim(), sent, rest)
      setNote("")
      setAnswers({})
      setRest(false)
      reload()
      // The sheet's own answers and dates come from the supplier's record: read again, so its
      // "Answered" line and each order's date show what SCO now holds.
      onSaved?.()
      // Every order answered: the call is done and the sheet closes. Orders still to answer: the
      // sheet stays open on them, its line saying what SCO saved (it closed unsaid).
      // By the orders left, not the issue's status word: SCO's own words for an open issue vary
      // (the sheet closed after a partial call on the real stack).
      const stillOpen = (r.left?.length ?? 0) > 0
      if (!stillOpen) onLogged()
      const progress = r.asked ? `${r.answered} of ${r.asked} answered.` : ""
      setSaved(`Saved in SCO. ${progress}`.trim())
      // New dates written into SCO can be put back: each change stays on record, marked undone.
      const dates = r.savedInSco?.changeIds ?? []
      const undoDates = dates.length
        ? {
            label: dates.length > 1 ? "Undo the dates" : "Undo the date",
            onClick: () =>
              void (async () => {
                try {
                  for (const id of [...dates].reverse()) await undoDate(id)
                  reload()
                  toast.success(dates.length > 1 ? "Dates put back in SCO" : "Date put back in SCO", { position: SHEET_SIDE, description: `${supplier.name}. The call stays logged.` })
                } catch (e) {
                  toast.error("SCO did not take the date back", { position: SHEET_SIDE, description: (e as Error).message })
                }
              })(),
          }
        : undefined
      // Short, one or two lines: the sheet itself lists the orders still to confirm.
      if (stillOpen) {
        toast.success(`Saved in SCO: ${progress}`, { position: SHEET_SIDE, description: supplier.name, action: undoDates })
      } else {
        toast.success(r.asked ? `Call saved in SCO: all ${r.asked} answered` : "Call logged in SCO", { position: SHEET_SIDE,
          description: supplier.name,
          action: undoDates ?? { label: "Undo", onClick: () => void reopenIssue(r.uid).then(reload) },
        })
      }
    } catch (e) {
      toast.error("SCO did not take the call", { position: SHEET_SIDE, description: `${(e as Error).message} Your note is kept: try again.` })
    } finally {
      sending.current = false
      setBusy(false)
    }
  }
  const late = (ref: string) =>
    !!d?.overdueInTransit.some((x) => x.shipmentId === ref) || !!d?.openPOs.some((x) => x.poId === ref && !!x.requestedDeliveryDate && x.requestedDeliveryDate < today)
  // Late orders the "All others" answer would leave without a new date: said before saving.
  const lateLeft = open_.filter((a) => !answers[a.ref] && late(a.ref)).length
  const owedLine = (ref: string) => {
    const p = d?.openPOs.find((x) => x.poId === ref)
    if (p) return `Due ${day(p.requestedDeliveryDate)}: ${poItems(p)}`
    const t = d?.overdueInTransit.find((x) => x.shipmentId === ref)
    return t ? `${count(t.daysLate, "day")} late` : ""
  }
  const askRow = (a: (typeof asks)[number]) => (
    <li key={a.ref} className="grid gap-2" data-ask={a.ref}>
      <span>
        {a.label}
        {before[a.ref] && <span className="text-muted-foreground"> · {before[a.ref] === "onTime" ? (late(a.ref) ? "still coming" : "on time") : day(before[a.ref])}</span>}
        {/* What the order is, so Sam can say it on the phone: its due date and what it holds. */}
        {owedLine(a.ref) && <span className="text-muted-foreground block text-base" data-ask-what>{owedLine(a.ref)}</span>}
      </span>
      <span className="grid grid-cols-[1fr_auto] gap-2">
        {/* A list of days, not the browser's date box: the same words in every language and
            on every phone ("Thu 17 Dec"), with no date format to type. */}
        <Select value={answers[a.ref] && answers[a.ref] !== "onTime" ? answers[a.ref] : ""} onValueChange={(v) => setAnswers((x) => ({ ...x, [a.ref]: v }))}>
          <SelectTrigger aria-label={`New date for ${a.label}`} className="h-auto min-h-12 w-full">
            <SelectValue placeholder={<span className="inline-flex items-center gap-2"><CalendarDays className="size-5" aria-hidden />Date</span>} />
          </SelectTrigger>
          <SelectContent>
            {nextDays(today).map((d) => (
              <SelectItem key={d} value={d}>
                {day(d)}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
        {/* An order already late cannot be "on time": its button says it is still coming, as planned. */}
        <Button type="button" variant={answers[a.ref] === "onTime" ? "default" : "outline"} className="min-h-12" aria-pressed={answers[a.ref] === "onTime"} onClick={() => set(a.ref, "onTime")}>
          {late(a.ref) ? "Still coming" : "On time"}
        </Button>
      </span>
    </li>
  )
  return (
    <>
      <SheetHeader className="border-b">
        <SheetTitle className="flex items-center gap-2 pr-28 text-xl">
          <PhoneCall className="size-5" aria-hidden /> Call <span data-user-content>{supplier.name}</span>
        </SheetTitle>
        {/* Starts below the Close button, which reaches below the title. */}
        <SheetDescription className="mt-3" data-user-content>
          {supplier.callWhy ? `Call today: ${supplier.callWhy}. ` : ""}
          {supplier.advice}
        </SheetDescription>
      </SheetHeader>
      <ScrollArea className="min-h-0 flex-1">
        <div className="grid grid-cols-1 gap-4 p-4" data-call>
          {/* Called already: said first, so a second call is a choice, not a slip. */}
          {supplier.called && supplier.lastCall && (
            <p className="bg-muted/50 flex items-start gap-2 rounded-md px-3 py-2" data-last-call>
              <PhoneCall className="mt-1 size-5 shrink-0" aria-hidden />
              <span>
                Already called: logged in SCO <span data-user-content>{logged(supplier.lastCall.when)}{supplier.lastCall.note ? `: ${supplier.lastCall.note}` : ""}</span>
              </span>
            </p>
          )}
          <ChaseList supplierId={supplier.supplierId} />
          {!offline && asks.length > 0 && (
            // A date is saved on SCO's own PO (committed delivery date) or shipment (updated arrival).
            // The most urgent first (the server's order: overdue shipments, then POs by due date);
            // the rest folded, so the answers and Log the call come before a long list.
            <fieldset className="grid gap-3" data-new-date>
              <legend className="font-medium">
                Answered: {asks.length - open_.length} of {asks.length}.
              </legend>
              <p className="text-muted-foreground mb-2" data-asked>{askedWords(asks)}.</p>
              <ul className="grid gap-3" data-user-content>
                {asks.slice(0, FIRST).map(askRow)}
              </ul>
              {asks.length > FIRST && (
                <details data-more-asks open={moreOpen} onToggle={(e) => setMoreOpen((e.currentTarget as HTMLDetailsElement).open)}>
                  <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">
                    {asks.length - FIRST} more {asks.length - FIRST === 1 ? "order" : "orders"}
                  </summary>
                  {/* Drawn only when open: a closed fold's fields would still be in the page. */}
                  {moreOpen && (
                    <ul className="grid gap-3 pt-2" data-user-content>
                      {asks.slice(FIRST).map(askRow)}
                    </ul>
                  )}
                </details>
              )}
              <Button type="button" variant={rest ? "default" : "outline"} className="min-h-12 justify-self-start" aria-pressed={rest} onClick={() => (setSaved(""), setRest((v) => !v))}>
                {rest ? <CircleCheck aria-hidden /> : null} All others on time
              </Button>
              {/* An answer is kept only with the call: said as soon as one is chosen. */}
              {/* Saving at once, saved when SCO answers; an answer not yet sent says so. */}
              {busy ? (
                <p className="text-muted-foreground flex items-center gap-2 text-sm" role="status" data-saving>
                  <Spinner /> Saving to SCO…
                </p>
              ) : rest || given.length > 0 ? (
                <p className="text-muted-foreground text-sm" role="status" data-not-saved>
                  {rest && lateLeft > 0 ? `${count(lateLeft, "late order")} with no new date. ` : ""}Not saved yet: press Log the call.
                </p>
              ) : saved ? (
                <p className="text-muted-foreground flex items-center gap-2 text-sm" role="status" data-saved>
                  <CircleCheck className="size-4" aria-hidden /> {saved}
                </p>
              ) : null}
            </fieldset>
          )}
          {!offline && (
            <div className="grid gap-2">
              <Label htmlFor={id}>What they said</Label>
              <Input id={id} value={note} maxLength={300} autoComplete="off" placeholder="e.g. ships Monday" onChange={(e) => setNote(e.target.value)} />
            </div>
          )}
          {/* What to say and the order lines: one press away, for the call itself. */}
          <details data-talking-points open={offline}>
            <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">What to say</summary>
            <ol className="grid list-decimal gap-2 pl-5" data-user-content>
              {points.map((p) => (
                <li key={p}>{p}</li>
              ))}
            </ol>
          </details>
          {supplier.openPOsDueSoon > 0 && (
            <details data-order-lines>
              <summary id={`${id}-pos`} className="inline-flex min-h-12 cursor-pointer items-center gap-2 font-medium underline underline-offset-4">
                <FileText className="size-5" aria-hidden /> Orders to ship by {by}
              </summary>
              {due ? (
                <ul className="grid gap-2" data-user-content>
                  {due.map((p) => (
                    <li key={p.poId} className="bg-muted/50 rounded-md px-3 py-2">
                      <span className="block font-medium">{poLine(p)}</span>
                      <span className="text-muted-foreground block">{poItems(p)}</span>
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="text-muted-foreground flex items-center gap-2" role="status">
                  <Spinner /> Fetching the POs from SCO…
                </p>
              )}
            </details>
          )}
        </div>
      </ScrollArea>
      <SheetFooter className="grid grid-cols-2 gap-2 border-t sm:flex sm:flex-row sm:justify-end">
        <Button variant="ghost" onClick={onBack} className="max-sm:col-span-2 sm:mr-auto">
          <ArrowLeft aria-hidden /> Back to details
        </Button>
        <Button
          variant="outline"
          onClick={() => {
            navigator.clipboard?.writeText(`${supplier.name}\n` + points.map((p, i) => `${i + 1}. ${p}`).join("\n") + (due ?? []).map((p) => `\n- ${poLine(p)}: ${poItems(p)}`).join("")).then(
              () => toast.success("Talking points copied", { position: SHEET_SIDE }),
              () => toast.error("Could not copy: select the text instead", { position: SHEET_SIDE }),
            )
          }}
        >
          <ClipboardCopy aria-hidden /> Copy
        </Button>
        {/* In the footer, always in view: no scrolling past a long list of orders to save. */}
        {!offline && (
          <Button onClick={() => void log()} disabled={busy} className="min-h-12" data-primary>
            {busy ? <Spinner /> : <PhoneCall aria-hidden />} {busy ? "Saving…" : supplier.called ? "Log another call" : "Log the call"}
          </Button>
        )}
      </SheetFooter>
    </>
  )
}

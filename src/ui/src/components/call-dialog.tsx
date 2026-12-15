import * as React from "react"
import { ClipboardCopy, FileText, PhoneCall, PhoneOutgoing, Truck } from "lucide-react"
import { toast } from "sonner"

import { Button } from "@/components/ui/button"
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Spinner } from "@/components/ui/spinner"
import { logCall, offline, reopenIssue, useApi, useAsOf, useBoard, type CallAnswer, type Supplier, type SupplierDetail } from "@/lib/api"
import { CONTEST_TODAY, count, day, logged, money, num1, pct, shipRef, shortId, units, weekEnd } from "@/lib/format"

type OpenPO = SupplierDetail["openPOs"][number]

/** What Sam says on the phone, at most four points (UX law U3 R2: about four things held in
 * mind): the record, the POs due this week (listed in full below the points), and what is
 * on the way but already late. */
function talkingPoints(s: Supplier, due: OpenPO[] | undefined, by: string, d?: SupplierDetail): string[] {
  const lines = [
    `OTIF ${pct(s.otifPct)}: ${s.linesOtif ?? 0} of ${count(s.linesDue ?? 0, "PO line")} due came on time in full; ${count(s.lateDeliveries, "late delivery", "late deliveries")}, ${num1(s.avgDaysLate)} days late on average.`,
  ]
  // Everything it still owes by the end of the week, part-shipped balances too (board.owed_pos).
  const n = due?.length ?? s.openPOsDueSoon
  const left = due ? due.reduce((t, p) => t + (p.unitsLeft ?? 0), 0) : s.unitsOwedSoon ?? 0
  const part = due ? due.filter((p) => p.partShipped).length : s.partShippedDueSoon ?? 0
  if (n) lines.push(`Confirm a ship date for ${n === 1 ? "the PO" : `each of the ${n} POs`} owed by ${by}: ${count(left, "unit")} still to ship${part ? `, ${part} of them part-shipped balances` : ""}.`)
  // Oldest first, by PO and carrier (as the plan's overdue line names them): what they know it by.
  // The PO and tracking numbers of each are in the answer list below, not in the points.
  if (d?.overdueInTransit.length) lines.push(`${count(d.overdueInTransit.length, "shipment")} on the way and past the PO date, the oldest ${count(Math.max(...d.overdueInTransit.map((t) => t.daysLate)), "day")} late.`)
  return lines
}

/** "380 × Gingerbread House Kit, 63 of 180 × Candy Canes (12 ct)": what is still to ship. */
export const poLines = (p: OpenPO) =>
  p.lines.map((l) => `${l.ordered != null && l.ordered > l.quantity ? `${units(l.quantity)} of ${units(l.ordered)}` : units(l.quantity)} × ${l.name}`).join(", ")
const poItems = poLines

const poLine = (p: OpenPO) =>
  `PO ${shortId(p.poId)}, due ${day(p.requestedDeliveryDate)}, ${p.partShipped && p.unitsOrdered != null ? `part-shipped: ${units(p.unitsLeft ?? 0)} of ${units(p.unitsOrdered)} units still to ship` : "not shipped yet"}, ${money(p.value)}`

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
              <span className="font-mono">{shipRef(c)}</span>
            </details>
          </span>
        </li>
      ))}
    </ul>
  )
}

export function CallDialog({ supplier, detail, trigger }: { supplier: Supplier; detail?: SupplierDetail; trigger?: React.ReactNode }) {
  const { reload, data: b } = useBoard()
  const by = weekEnd(b?.asof ?? CONTEST_TODAY)
  const preview = useAsOf()
  const [open, setOpen] = React.useState(false)
  // Opened from the scorecard there is no detail yet: fetch the POs when the dialog opens.
  const fetched = useApi<SupplierDetail>(open && !detail ? `suppliers/${encodeURIComponent(supplier.supplierId)}` : null)
  const d = detail ?? (fetched.data?.supplierId === supplier.supplierId ? fetched.data : undefined)
  const due = d?.openPOs.filter((p) => p.dueSoon)
  const points = talkingPoints(supplier, due, by, d)
  const [note, setNote] = React.useState("")
  // The answers given on this call, by order: a new date (saved in SCO's PO or shipment) or
  // "onTime" (on time as planned); rest: every other order it asks about is on time.
  const [answers, setAnswers] = React.useState<Record<string, string>>({})
  const [rest, setRest] = React.useState(false)
  const asks = d?.asks ?? [
    ...(d?.overdueInTransit ?? []).map((t) => ({ ref: t.shipmentId, kind: "shipment" as const, label: shipRef(t) })),
    ...(due ?? []).map((p) => ({ ref: p.poId, kind: "PO" as const, label: `PO ${shortId(p.poId)}` })),
  ]
  const before = d?.answers ?? {}
  const open_ = asks.filter((a) => !before[a.ref])
  const given = Object.entries(answers).filter(([, v]) => v)
  const today = b?.asof ?? CONTEST_TODAY
  const [busy, setBusy] = React.useState(false)
  // A double click fires twice before the button re-renders disabled: one call at a time.
  const sending = React.useRef(false)
  const id = `call-note-${supplier.supplierId}`
  const set = (ref: string, v: string) => setAnswers((a) => ({ ...a, [ref]: a[ref] === v ? "" : v }))
  // The call goes into SCO; its line closes once every order it asks about has an answer.
  const log = async () => {
    if (sending.current) return
    sending.current = true
    setBusy(true)
    try {
      const sent: CallAnswer[] = given.map(([ref, v]) => (v === "onTime" ? { ref, onTime: true } : { ref, date: v }))
      const r = await logCall(supplier.supplierId, note.trim(), sent, rest)
      setOpen(false)
      setNote("")
      setAnswers({})
      setRest(false)
      reload()
      const progress = r.asked ? `${r.answered} of ${count(r.asked, "order")} answered.` : ""
      if (r.status === "open") {
        toast.success("Call logged in SCO; the call stays open", {
          description: `${supplier.name}. ${progress} Still to confirm: ${(r.left ?? []).slice(0, 3).join(", ")}${(r.left?.length ?? 0) > 3 ? ` and ${r.left!.length - 3} more` : ""}.${r.savedInSco ? ` Full id: ${r.savedInSco.uid}.` : ""}`,
        })
      } else {
        toast.success(given.length || rest ? "Call and answers saved in SCO" : "Call logged in SCO", {
          // The full id, ready to copy (the pages show its first 8 characters): what SQL needs.
          description: `${supplier.name}. ${progress} ${r.note}${r.savedInSco ? ` Full id: ${r.savedInSco.uid}.` : ""}`,
          action: { label: "Undo", onClick: () => void reopenIssue(r.uid).then(reload) },
        })
      }
    } catch (e) {
      toast.error("SCO did not take the call", { description: `${(e as Error).message} Your note is kept: try again.` })
    } finally {
      sending.current = false
      setBusy(false)
    }
  }
  // A call is logged for today: a preview of another day has no Call button.
  if (preview) return null
  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        {trigger ?? (
          <Button size="sm">
            <PhoneOutgoing aria-hidden /> Call
          </Button>
        )}
      </DialogTrigger>
      <DialogContent className="max-h-[calc(100dvh-2rem)] overflow-y-auto">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2 pr-28">
            <PhoneCall className="size-5" aria-hidden /> Call <span data-user-content>{supplier.name}</span>
          </DialogTitle>
          <DialogDescription data-user-content>
            {supplier.callWhy ? `Call today: ${supplier.callWhy}. ` : ""}
            {supplier.advice}
          </DialogDescription>
        </DialogHeader>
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
        <ol className="grid list-decimal gap-2 pl-5" data-user-content>
          {points.map((p) => (
            <li key={p}>{p}</li>
          ))}
        </ol>
        {supplier.openPOsDueSoon > 0 && (
          <section aria-labelledby={`${id}-pos`} className="grid gap-2">
            <h3 id={`${id}-pos`} className="flex items-center gap-2 font-semibold">
              <FileText className="size-5" aria-hidden /> POs owed by {by}
            </h3>
            {due ? (
              <ul className="grid gap-2" data-user-content>
                {due.map((p) => (
                  <li key={p.poId} className="bg-muted/50 rounded-md px-3 py-2">
                    <span className="block font-medium">{poLine(p)}</span>
                    <span className="text-muted-foreground block">{poItems(p)}</span>
                  </li>
                ))}
              </ul>
            ) : fetched.error ? (
              <p className="text-muted-foreground">Could not load the POs: open Details.</p>
            ) : (
              <p className="text-muted-foreground flex items-center gap-2" role="status">
                <Spinner /> Fetching the POs from SCO…
              </p>
            )}
          </section>
        )}
        {!offline && (
          <div className="grid gap-2">
            <Label htmlFor={id}>What they said (goes into SCO with the call)</Label>
            <Input id={id} value={note} maxLength={300} autoComplete="off" placeholder="e.g. PO ships Monday, arrives Tue" onChange={(e) => setNote(e.target.value)} />
          </div>
        )}
        {!offline && asks.length > 0 && (
          // A date is saved on SCO's own PO (committed delivery date) or shipment (updated arrival).
          <fieldset className="grid gap-3" data-new-date>
            <legend className="mb-2 font-medium">
              Answers (saved in SCO): {asks.length - open_.length} of {count(asks.length, "order")} answered so far
            </legend>
            <ul className="grid gap-2" data-user-content>
              {asks.map((a) => (
                <li key={a.ref} className="grid gap-2 sm:grid-cols-[1fr_auto_auto] sm:items-center" data-ask={a.ref}>
                  <span>
                    {a.label}
                    {before[a.ref] && <span className="text-muted-foreground"> · {before[a.ref] === "onTime" ? "on time" : day(before[a.ref])}</span>}
                  </span>
                  <Input
                    type="date"
                    aria-label={`New date for ${a.label}`}
                    className="min-h-12"
                    min={today}
                    value={answers[a.ref] && answers[a.ref] !== "onTime" ? answers[a.ref] : ""}
                    onChange={(e) => setAnswers((x) => ({ ...x, [a.ref]: e.target.value }))}
                  />
                  <Button type="button" variant={answers[a.ref] === "onTime" ? "default" : "outline"} className="min-h-12" aria-pressed={answers[a.ref] === "onTime"} onClick={() => set(a.ref, "onTime")}>
                    On time
                  </Button>
                </li>
              ))}
            </ul>
            <Button type="button" variant={rest ? "default" : "outline"} className="min-h-12 justify-self-start" aria-pressed={rest} onClick={() => setRest((v) => !v)}>
              Rest on time as planned
            </Button>
          </fieldset>
        )}
        <DialogFooter className="gap-2 max-sm:grid max-sm:grid-cols-2">
          <Button
            variant="outline"
            onClick={() => {
              navigator.clipboard?.writeText(`${supplier.name}\n` + points.map((p, i) => `${i + 1}. ${p}`).join("\n") + (due ?? []).map((p) => `\n- ${poLine(p)}: ${poItems(p)}`).join("")).then(
                () => toast.success("Talking points copied"),
                () => toast.error("Could not copy: select the text instead"),
              )
            }}
          >
            <ClipboardCopy aria-hidden /> Copy
          </Button>
          {offline ? (
            <DialogClose asChild>
              <Button variant="outline">Close</Button>
            </DialogClose>
          ) : (
            <Button onClick={() => void log()} disabled={busy}>
              {busy ? <Spinner /> : <PhoneCall aria-hidden />} {supplier.called ? "Log another call" : "Log the call"}
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

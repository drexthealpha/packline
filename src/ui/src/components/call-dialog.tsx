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
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { logCall, offline, reopenIssue, useApi, useAsOf, useBoard, type Supplier, type SupplierDetail } from "@/lib/api"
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
  if (d?.overdueInTransit.length) lines.push(`${count(d.overdueInTransit.length, "shipment")} on the way and past the PO date: ${d.overdueInTransit.map((t) => `${shipRef(t)} ${count(t.daysLate, "day")}`).join(", ")}.`)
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
          {`Chase ${shipRef(c)}: ${units(c.quantity)} ${c.part}, due ${day(c.date)} (${count(c.daysOverdue, "day")} overdue).`}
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
  // A new date the supplier gives for one PO or shipment: written into SCO with the call.
  const [ref, setRef] = React.useState("")
  const [date, setDate] = React.useState("")
  const dated = [
    ...(d?.overdueInTransit ?? []).map((t) => ({ id: t.shipmentId, label: `${shipRef(t)} (on its way)` })),
    ...(due ?? []).map((p) => ({ id: p.poId, label: `PO ${shortId(p.poId)}, due ${day(p.requestedDeliveryDate)}` })),
  ]
  const today = b?.asof ?? CONTEST_TODAY
  const half = !!ref !== !!date
  const [busy, setBusy] = React.useState(false)
  // A double click fires twice before the button re-renders disabled: one call at a time.
  const sending = React.useRef(false)
  const id = `call-note-${supplier.supplierId}`
  // The call goes into SCO: the supplier's "Call" line is closed with what was agreed.
  const log = async () => {
    if (sending.current) return
    sending.current = true
    setBusy(true)
    try {
      const r = await logCall(supplier.supplierId, note.trim(), date ? ref : "", ref ? date : "")
      setOpen(false)
      setNote("")
      setRef("")
      setDate("")
      reload()
      toast.success(date && ref ? "Call and new date saved in SCO" : "Call logged in SCO", {
        // The full id, ready to copy (the pages show its first 8 characters): what SQL needs.
        description: `${supplier.name}. ${r.note}${r.savedInSco ? ` Full id: ${r.savedInSco.uid}.` : ""}`,
        action: { label: "Undo", onClick: () => void reopenIssue(r.uid).then(reload) },
      })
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
        {!offline && dated.length > 0 && (
          // Saved on SCO's own PO (committed delivery date) or shipment (updated arrival).
          <fieldset className="grid gap-2 sm:grid-cols-[1fr_auto]" data-new-date>
            <legend className="mb-2 font-medium">New date they gave (optional, saved in SCO)</legend>
            <Select value={ref} onValueChange={setRef}>
              <SelectTrigger aria-label="Which order" className="min-h-12 w-full">
                <SelectValue placeholder="Which order" />
              </SelectTrigger>
              <SelectContent>
                {dated.map((o) => (
                  <SelectItem key={o.id} value={o.id} className="min-h-12">
                    {o.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <Input type="date" aria-label="New date" className="min-h-12" value={date} min={today} onChange={(e) => setDate(e.target.value)} />
            {half && <p className="text-muted-foreground sm:col-span-2">Pick the order and the date, or neither.</p>}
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
            <Button onClick={() => void log()} disabled={busy || half}>
              {busy ? <Spinner /> : <PhoneCall aria-hidden />} {supplier.called ? "Log another call" : "Log the call"}
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

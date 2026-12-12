import * as React from "react"
import { ClipboardCopy, PhoneCall, PhoneOutgoing } from "lucide-react"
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
import { logCall, offline, reopenIssue, useBoard, type Supplier, type SupplierDetail } from "@/lib/api"
import { count, day, money, num1, pct, shortId, units, when } from "@/lib/format"

/** What Sam says on the phone, at most four points (UX law U3 R2: about four things held in
 * mind): the record, then the POs due this week, the rest folded into the last point. */
function talkingPoints(s: Supplier, d?: SupplierDetail): string[] {
  const due = d?.openPOs.filter((p) => p.dueSoon) ?? []
  const po = (p: SupplierDetail["openPOs"][number]) =>
    `PO ${shortId(p.poId)}, due ${day(p.requestedDeliveryDate)}, ${money(p.value)}: ${p.lines.map((l) => `${units(l.quantity)} × ${l.name}`).join(", ")}.`
  const lines = [
    `On time ${pct(s.onTimePct)} of ${count(s.delivered, "delivery", "deliveries")} against the PO date; ${count(s.lateDeliveries, "late delivery", "late deliveries")}, ${num1(s.avgDaysLate)} days late on average.`,
  ]
  const rest: string[] = []
  if (due.length) {
    due.slice(0, 2).forEach((p) => lines.push(`${po(p)} Confirm the ship date.`))
    if (due.length > 2) rest.push(`Also confirm ${due.slice(2).map((p) => `PO ${shortId(p.poId)} (${day(p.requestedDeliveryDate)})`).join(", ")}.`)
  } else if (s.openPOsDueSoon) {
    lines.push(`${count(s.openPOsDueSoon, "open PO")} due within 7 days, not shipped yet: confirm the ship dates.`)
  }
  if (d?.overdueInTransit.length) rest.push(`${count(d.overdueInTransit.length, "shipment")} on the way and already past the PO date.`)
  if (rest.length) lines.push(rest.join(" "))
  return lines
}

export function CallDialog({ supplier, detail, trigger }: { supplier: Supplier; detail?: SupplierDetail; trigger?: React.ReactNode }) {
  const points = talkingPoints(supplier, detail)
  const { reload } = useBoard()
  const [open, setOpen] = React.useState(false)
  const [note, setNote] = React.useState("")
  const [busy, setBusy] = React.useState(false)
  const id = `call-note-${supplier.supplierId}`
  // The call goes into SCO: the supplier's "Call" line is closed with what was agreed.
  const log = async () => {
    setBusy(true)
    try {
      const r = await logCall(supplier.supplierId, note.trim())
      setOpen(false)
      setNote("")
      reload()
      toast.success("Call logged in SCO", {
        description: `${supplier.name}. ${r.note}`,
        action: { label: "Undo", onClick: () => void reopenIssue(r.uid).then(reload) },
      })
    } catch (e) {
      toast.error("SCO did not take the call", { description: `${(e as Error).message} Your note is kept: try again.` })
    } finally {
      setBusy(false)
    }
  }
  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        {trigger ?? (
          <Button size="sm">
            <PhoneOutgoing aria-hidden /> Call
          </Button>
        )}
      </DialogTrigger>
      <DialogContent>
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2 pr-28">
            <PhoneCall className="size-5" aria-hidden /> Call {supplier.name}
          </DialogTitle>
          <DialogDescription>{supplier.advice}</DialogDescription>
        </DialogHeader>
        <ol className="grid list-decimal gap-2 pl-5" data-user-content>
          {points.map((p) => (
            <li key={p}>{p}</li>
          ))}
        </ol>
        {supplier.lastCall && (
          <p className="text-muted-foreground" data-user-content>
            Last call in SCO: {when(supplier.lastCall.when)}. {supplier.lastCall.note}
          </p>
        )}
        {!offline && (
          <div className="grid gap-2">
            <Label htmlFor={id}>What they said (goes into SCO with the call)</Label>
            <Input id={id} value={note} maxLength={300} autoComplete="off" placeholder="e.g. PO ships Monday, arrives Tue" onChange={(e) => setNote(e.target.value)} />
          </div>
        )}
        <DialogFooter className="gap-2 max-sm:grid max-sm:grid-cols-2">
          <Button
            variant="outline"
            onClick={() => {
              navigator.clipboard?.writeText(`${supplier.name}\n` + points.map((p, i) => `${i + 1}. ${p}`).join("\n")).then(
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
              {busy ? <Spinner /> : <PhoneCall aria-hidden />} Log the call
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

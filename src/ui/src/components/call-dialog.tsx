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
import type { Supplier, SupplierDetail } from "@/lib/api"
import { logCall, unlogCall } from "@/lib/calls"
import { count, day, money, num1, pct, shortId, units } from "@/lib/format"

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
  return (
    <Dialog>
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
          <DialogClose asChild>
            <Button
              onClick={() => {
                logCall(supplier.supplierId)
                toast.success(`Call to ${supplier.name} logged`, {
                  description: "Shown as called on the supplier list in this browser.",
                  action: { label: "Undo", onClick: () => unlogCall(supplier.supplierId) },
                })
              }}
            >
              <PhoneCall aria-hidden /> Log the call
            </Button>
          </DialogClose>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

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
import { day, money, shortId, units } from "@/lib/format"

/** What Sam says on the phone: the POs due this week and the record that backs it up. */
function talkingPoints(s: Supplier, d?: SupplierDetail): string[] {
  const due = d?.openPOs.filter((p) => p.dueSoon) ?? []
  const lines = [
    `On time ${s.onTimePct}% of ${s.delivered} deliveries against the PO date (score ${s.score}, ${s.standing}).`,
    `${s.lateDeliveries} late deliveries, ${s.avgDaysLate} days late on average.`,
  ]
  if (due.length) {
    for (const p of due)
      lines.push(
        `PO ${shortId(p.poId)} due ${day(p.requestedDeliveryDate)} (${money(p.value)}): ${p.lines.map((l) => `${units(l.quantity)} x ${l.name}`).join(", ")}. Confirm the ship date.`,
      )
  } else if (s.openPOsDueSoon) {
    lines.push(`${s.openPOsDueSoon} open PO(s) due within 7 days, not shipped yet: confirm the ship dates.`)
  }
  if (d?.overdueInTransit.length) lines.push(`${d.overdueInTransit.length} shipment(s) on the way and already past the PO date.`)
  return lines
}

export function CallDialog({ supplier, detail, trigger }: { supplier: Supplier; detail?: SupplierDetail; trigger?: React.ReactNode }) {
  const points = talkingPoints(supplier, detail)
  return (
    <Dialog>
      <DialogTrigger asChild>
        {trigger ?? (
          <Button size="sm">
            <PhoneOutgoing /> Call
          </Button>
        )}
      </DialogTrigger>
      <DialogContent>
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2">
            <PhoneCall className="size-5" aria-hidden /> Call {supplier.name}
          </DialogTitle>
          <DialogDescription>{supplier.advice}</DialogDescription>
        </DialogHeader>
        <ol className="grid list-decimal gap-2 pl-5">
          {points.map((p) => (
            <li key={p}>{p}</li>
          ))}
        </ol>
        <DialogFooter className="gap-2">
          <Button
            variant="outline"
            onClick={() => {
              navigator.clipboard?.writeText(`${supplier.name}\n` + points.map((p, i) => `${i + 1}. ${p}`).join("\n")).then(
                () => toast.success("Talking points copied"),
                () => toast.error("Could not copy: select the text instead"),
              )
            }}
          >
            <ClipboardCopy /> Copy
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
              <PhoneCall /> Log the call
            </Button>
          </DialogClose>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

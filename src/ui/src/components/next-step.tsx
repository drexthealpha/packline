import type { LucideIcon } from "lucide-react"

import { Card, CardContent } from "@/components/ui/card"

/** The one thing to do on this screen, said in a line, with its button: placed under the
 * title so it sits in the middle of a phone screen, where thumbs reach (UX law U5 R9). */
export function NextStep({ icon: Icon, children, action }: { icon: LucideIcon; children: React.ReactNode; action: React.ReactNode }) {
  return (
    <Card className="border-primary/40 bg-primary/5 py-4">
      <CardContent className="grid grid-cols-1 items-center gap-3 sm:flex sm:justify-between">
        <p className="flex min-w-0 flex-1 items-start gap-2">
          <Icon className="text-primary mt-1 size-5 shrink-0" aria-hidden />
          <span>{children}</span>
        </p>
        {/* The action keeps one line while it fits; with 200% text it wraps instead of widening the page. */}
        <div className="max-w-full min-w-0 shrink-0 [&_button]:h-auto [&_button]:min-h-12 [&_button]:whitespace-normal">{action}</div>
      </CardContent>
    </Card>
  )
}

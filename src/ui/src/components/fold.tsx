import * as React from "react"
import { ChevronRight } from "lucide-react"

import { Button } from "@/components/ui/button"
import { cn } from "@/lib/utils"

/** A folded block: a header button that always shows the title and its count, and the body
 * below drawn only while open (so a folded table costs no height and holds no hidden links).
 * The button says whether it is open (aria-expanded) and which block it opens (aria-controls). */
export function Fold({
  title,
  summary,
  icon,
  children,
  defaultOpen = false,
  className,
  heading = "h3",
}: {
  title: React.ReactNode
  summary?: React.ReactNode
  icon?: React.ReactNode
  children: React.ReactNode
  defaultOpen?: boolean
  className?: string
  heading?: "h2" | "h3"
}) {
  const [open, setOpen] = React.useState(defaultOpen)
  const id = React.useId()
  const H = heading
  return (
    <div className={cn("grid min-w-0 grid-cols-1 gap-2", className)} data-fold data-open={open || undefined}>
      <H className="font-medium">
        <Button
          type="button"
          variant="ghost"
          className="-mx-2 h-auto w-[calc(100%+1rem)] justify-start px-2 text-left text-base whitespace-normal"
          aria-expanded={open}
          aria-controls={id}
          onClick={() => setOpen((v) => !v)}
        >
          <ChevronRight className={cn("size-5 shrink-0 transition-transform motion-reduce:transition-none", open && "rotate-90")} aria-hidden />
          {icon}
          <span className="min-w-0">
            {title}
            {summary != null && <span className="text-muted-foreground font-normal"> {summary}</span>}
          </span>
        </Button>
      </H>
      <div id={id} hidden={!open} className="min-w-0">
        {open && children}
      </div>
    </div>
  )
}

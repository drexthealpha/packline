import type { LucideIcon } from "lucide-react"

export function PageHeader({ icon: Icon, title, description, children, phoneDescription = false }: {
  icon: LucideIcon
  title: string
  description: React.ReactNode
  children?: React.ReactNode
  /** Phones leave the line off (the default): the title and the screen's first action say it,
   * in the few words a first phone screen holds (UX law U2 R1, U3 R3: aim 12). */
  phoneDescription?: boolean
}) {
  return (
    <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
      <div className="flex min-w-0 gap-3">
        <div className="bg-primary/10 text-primary flex size-11 shrink-0 items-center justify-center rounded-lg">
          <Icon className="size-6" aria-hidden />
        </div>
        <div className="min-w-0">
          <h1 className="text-2xl font-semibold tracking-tight">{title}</h1>
          <p className={phoneDescription ? "text-muted-foreground" : "text-muted-foreground max-sm:hidden"}>{description}</p>
        </div>
      </div>
      {children && <div className="flex flex-wrap gap-2">{children}</div>}
    </div>
  )
}

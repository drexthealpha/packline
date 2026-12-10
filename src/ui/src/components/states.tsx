import type { LucideIcon } from "lucide-react"
import { CircleAlert, RefreshCw, WifiOff } from "lucide-react"

import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardHeader } from "@/components/ui/card"
import { Empty, EmptyDescription, EmptyHeader, EmptyMedia, EmptyTitle } from "@/components/ui/empty"
import { Skeleton } from "@/components/ui/skeleton"
import { Spinner } from "@/components/ui/spinner"
import { OfflineError } from "@/lib/api"

export function ErrorState({ error, onRetry, title = "Could not load this" }: { error: Error; onRetry?: () => void; title?: string }) {
  const off = error instanceof OfflineError
  const Icon = off ? WifiOff : CircleAlert
  return (
    <Alert variant={off ? "default" : "destructive"} role="alert">
      <Icon />
      <AlertTitle>{off ? "Not in the offline file" : title}</AlertTitle>
      <AlertDescription>
        <p>{error.message}</p>
        {onRetry && !off && (
          <Button variant="outline" size="sm" className="mt-2" onClick={onRetry} data-next-step>
            <RefreshCw aria-hidden /> Try again
          </Button>
        )}
      </AlertDescription>
    </Alert>
  )
}

export function EmptyState({ icon: Icon, title, children }: { icon: LucideIcon; title: string; children?: React.ReactNode }) {
  return (
    <Empty className="border border-dashed">
      <EmptyHeader>
        <EmptyMedia variant="icon">
          <Icon />
        </EmptyMedia>
        <EmptyTitle>{title}</EmptyTitle>
        {children && <EmptyDescription>{children}</EmptyDescription>}
      </EmptyHeader>
    </Empty>
  )
}

/** Waiting: a line that says what is being fetched, with the one turning sign (U1 R12,
 * R19, R23), then faint shapes that hold the page's place so nothing jumps (U1 R6). */
export function Loading({ what, text, tiles = 4, cards = 2 }: { what?: string; text?: string; tiles?: number; cards?: number }) {
  return (
    <div className="grid grid-cols-1 gap-4">
      <p role="status" className="text-muted-foreground flex items-center gap-2">
        <Spinner /> {text ?? `Fetching ${what} from SCO…`}
      </p>
      <PageSkeleton tiles={tiles} cards={cards} />
    </div>
  )
}

/** Placeholder shaped like a page: a row of tiles and a few cards. */
export function PageSkeleton({ tiles = 4, cards = 2 }: { tiles?: number; cards?: number }) {
  return (
    <div className="grid grid-cols-1 gap-4 opacity-60" aria-hidden>
      {tiles > 0 && (
        <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
          {Array.from({ length: tiles }, (_, i) => (
            <Skeleton key={i} className="h-28 rounded-xl" />
          ))}
        </div>
      )}
      {Array.from({ length: cards }, (_, i) => (
        <Card key={i}>
          <CardHeader>
            <Skeleton className="h-6 w-1/3" />
          </CardHeader>
          <CardContent className="grid grid-cols-1 gap-3">
            <Skeleton className="h-5 w-full" />
            <Skeleton className="h-5 w-11/12" />
            <Skeleton className="h-5 w-4/5" />
          </CardContent>
        </Card>
      ))}
    </div>
  )
}

export function TableSkeleton({ rows = 5, what = "the details" }: { rows?: number; what?: string }) {
  return (
    <div className="grid grid-cols-1 gap-2">
      <p role="status" className="text-muted-foreground flex items-center gap-2">
        <Spinner /> Fetching {what} from SCO…
      </p>
      {Array.from({ length: rows }, (_, i) => (
        <Skeleton key={i} className="h-9 w-full opacity-60" aria-hidden />
      ))}
    </div>
  )
}

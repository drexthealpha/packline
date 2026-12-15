import { CloudRain, Gauge, TriangleAlert, Workflow, Wrench } from "lucide-react"

import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { offline, useApi, type Humidity, type ProductionErrors } from "@/lib/api"
import { WAREHOUSE_ZONE, clock, count, day, forecastFrom, hour, logged } from "@/lib/format"

/** For IT: what the hourly weather check logged, counted by kind (InterSystems Ideas DPI-I-772,
 * an error stats view for a production), and where the forecast comes from. Kept off Sam's
 * pages: the Weather page tells Sam in one line whether the damp-air warning is current, and
 * points here when it is not. */
export default function ItPage() {
  const errs = useApi<ProductionErrors>(offline ? null : "production/errors")
  const hum = useApi<Humidity>(offline ? null : "humidity")
  const e = errs.data
  const h = hum.data
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Wrench} title="For IT" description="When the weather check fails: what was logged, by kind, and where the forecast comes from." />
      {offline && <EmptyState icon={Wrench} title="Needs the running stack">This page reads SCO's production log.</EmptyState>}
      {errs.error && <ErrorState error={errs.error} onRetry={errs.reload} title="Could not load the error counts" />}
      {!offline && !e && !errs.error && <Loading what="the error counts" tiles={0} cards={1} />}
      {e && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <Workflow className="size-5" aria-hidden /> Errors by kind, last {count(e.days, "day")}
            </CardTitle>
            <CardDescription data-user-content>{e.weatherCheck?.text}</CardDescription>
          </CardHeader>
          <CardContent className="grid gap-3">
            <p data-user-content>{e.text}</p>
            {e.groups.length === 0 ? (
              <p className="text-muted-foreground">Nothing logged.</p>
            ) : (
              <ul aria-label="Errors and warnings by kind" className="grid gap-3" data-user-content>
                {e.groups.map((g) => (
                  <li key={g.component + g.type + g.kind} className="grid gap-1 break-words">
                    <span>
                      <Badge variant={g.type === "error" ? "destructive" : "secondary"} data-status>
                        {g.type === "error" ? <TriangleAlert aria-hidden /> : <Gauge aria-hidden />} {g.count}x {g.type}
                      </Badge>{" "}
                      {g.said}
                    </span>
                    <span className="text-muted-foreground text-sm">
                      First logged {logged(g.first)}, last {logged(g.last)}.
                    </span>
                    {/* The log's own words (part, code, message) are for IT: folded, so the page reads plainly. */}
                    <details className="text-muted-foreground text-sm" data-log-text>
                      <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Log text</summary>
                      <span className="block">{g.component}</span>
                      <span className="block">
                        {g.code ? `Code ${g.code}. ` : ""}
                        {g.label}
                      </span>
                    </details>
                  </li>
                ))}
              </ul>
            )}
            <p className="text-muted-foreground text-sm" data-user-content>
              Times are when the log kept them.{e.production ? ` Production: ${e.production}.` : ""}
            </p>
          </CardContent>
        </Card>
      )}
      {h && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <CloudRain className="size-5" aria-hidden /> Forecast feed
            </CardTitle>
          </CardHeader>
          <CardContent>
            <p className="max-w-[65ch]" data-user-content data-forecast-line>
              {h.source === "mock"
                ? `Forecast: issued${h.issuedAt ? ` ${day(h.issuedAt.slice(0, 10))}` : ""} for the warehouse's grid point; its hours are moved by whole days onto the contest's week, as the contest data ends Fri 11 Dec. Now is ${hour(h.now)}. Not live.`
                : `Forecast: ${forecastFrom(h)}${h.fetchedAt ? `, fetched at ${clock(h.fetchedAt)}` : ""}; now is ${hour(h.now)}.`}{" "}
              Times are warehouse time ({WAREHOUSE_ZONE}). Stock and orders are the contest&apos;s Fri 11 Dec.
            </p>
          </CardContent>
        </Card>
      )}
    </div>
  )
}

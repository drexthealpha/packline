import * as React from "react"
import { Check, CloudDownload, Cpu, CloudRain, Droplets, Gauge, ShieldCheck, ThermometerSun, TriangleAlert, Warehouse, Workflow } from "lucide-react"
import { Area, ComposedChart, CartesianGrid, Line, ReferenceArea, ReferenceLine, XAxis, YAxis } from "recharts"
import { toast } from "sonner"

import { AlertStateBadge, SeverityBadge } from "@/components/badges"
import { NextStep } from "@/components/next-step"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading, TableSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { api, offline, useApi, useAsOf, useBoard, type Humidity, type Issue, type ProductionErrors, type Zones, type ZoneFeed } from "@/lib/api"
import { TERMS, WAREHOUSE_ZONE, clock, count, day, forecastFrom, hour, hourAfter, logged, span } from "@/lib/format"

const config = {
  inRH: { label: "Inside, at the warehouse temperature", color: "var(--chart-4)" },
  rh: { label: "Outdoors", color: "var(--muted-foreground)" },
} satisfies ChartConfig

function ForecastChart({ h }: { h: Humidity }) {
  const data = h.readings.filter((r) => r.time >= h.now.slice(0, 11) + "00:00")
  // One tick per day, at midnight, named like the rest of the screens: "Fri 11 Dec".
  const ticks = data.map((r) => r.time).filter((t) => t.endsWith("T00:00"))
  return (
    <ChartContainer config={config} className="aspect-auto h-80 w-full">
      <ComposedChart data={data} margin={{ left: 0, right: 16 }} accessibilityLayer title="Hourly humidity forecast: inside at the warehouse temperature (area) and outdoors (line)">
        <defs>
          <linearGradient id="rhFill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="5%" stopColor="var(--color-inRH)" stopOpacity={0.5} />
            <stop offset="95%" stopColor="var(--color-inRH)" stopOpacity={0.05} />
          </linearGradient>
        </defs>
        <CartesianGrid vertical={false} />
        {h.spells.map((s) => (
          <ReferenceArea key={s.start} x1={s.start} x2={s.end} fill="var(--destructive)" fillOpacity={0.1} />
        ))}
        <XAxis dataKey="time" ticks={ticks} tickLine={false} axisLine={false} minTickGap={8} tickFormatter={(t: string) => day(t, Number(t.slice(0, 4))).replace(/ \w+$/, "")} />
        <YAxis domain={[0, 100]} ticks={[0, 50, h.threshold, 100]} tickLine={false} axisLine={false} width={56} tickFormatter={(v) => `${v}%`} />
        <ChartTooltip content={<ChartTooltipContent labelFormatter={(_, p) => hour(String(p?.[0]?.payload?.time ?? ""))} />} />
        <ReferenceLine y={h.threshold} stroke="var(--destructive)" strokeDasharray="6 4" />
        <ReferenceLine x={h.now} stroke="var(--foreground)" strokeOpacity={0.5} />
        <Line dataKey="rh" type="monotone" stroke="var(--color-rh)" strokeWidth={1.5} strokeDasharray="3 3" dot={false} connectNulls />
        <Area dataKey="inRH" type="monotone" stroke="var(--color-inRH)" fill="url(#rhFill)" strokeWidth={2} connectNulls />
      </ComposedChart>
    </ChartContainer>
  )
}

/** The inside-sensor card: none connected yet, or the readings your sensors sent. */
function feedTitle(f?: ZoneFeed): string {
  if (!f) return "…"
  return f.state === "none" ? "None connected" : "Your readings"
}

function feedLine(f?: ZoneFeed): string {
  if (!f) return "loading"
  if (f.state === "none") return "Damp-air alerts use the weather forecast."
  return `${f.rows.toLocaleString("en-US")} hours sent.${f.last ? ` Last sent ${logged(f.last)}.` : ""}`
}

export default function WeatherPage() {
  const board = useBoard()
  const hum = useApi<Humidity>(offline ? null : "humidity")
  const issues = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const zones = useApi<Zones>(offline ? null : "zones")
  const errs = useApi<ProductionErrors>(offline ? null : "production/errors")
  const [checksOpen, setChecksOpen] = React.useState(false)
  const [checking, setChecking] = React.useState(false)
  const preview = useAsOf()
  const h = hum.data
  const spells = h?.spells ?? board.data?.humidity?.spells ?? []
  const threshold = h?.threshold ?? board.data?.humidity?.threshold ?? 65
  const rule = h?.rule ?? board.data?.humidity?.rule
  const damp = issues.data?.issues.filter((i) => i.kind === "damp") ?? []
  const openDamp = damp.filter((i) => i.status !== "closed")
  // The forecast's spells are records of the whole warehouse (ALL-...); the others are past
  // spells a zone sensor measured, so the card names both kinds instead of "one per spell ahead".
  const aheadN = openDamp.filter((i) => /(^|-)ALL-/.test(i.objectId)).length
  const sensedN = openDamp.length - aheadN

  const check = async () => {
    setChecking(true)
    try {
      const r = await api<{ issuesRaised: number; issuesUpdated?: number; issuesClosed?: number; watchRaised?: number; dampIssuesOpen?: number; summary?: string }>("humidity/check", { method: "POST" })
      const moved = [
        r.issuesUpdated ? `${count(r.issuesUpdated, "issue")} moved to the new hours` : "",
        r.issuesClosed ? `${count(r.issuesClosed, "issue")} closed: spell passed or gone` : "",
        r.watchRaised ? `${count(r.watchRaised, "outdoor-humidity watch issue")} raised (low severity)` : "",
      ].filter(Boolean)
      toast.success(r.issuesRaised ? `${count(r.issuesRaised, "new damp-air issue")} raised in SCO` : "Forecast fetched: no new damp spell", {
        // The server's own sentence: the counts and the damp-air issues already open in SCO.
        description: r.summary ?? (moved.length ? `${moved.join("; ")}. One issue per spell.` : "Readings and issues are up to date."),
      })
      hum.reload()
      issues.reload()
      board.reload()
    } catch (e) {
      toast.error("Could not fetch the forecast", { description: (e as Error).message })
      errs.reload()
    } finally {
      setChecking(false)
    }
  }

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader
        icon={CloudRain}
        title="Weather"
        description={`Damp air: ${threshold}% or more inside at ${rule?.insideC ?? 12} °C for ${rule?.minHours ?? 3} hours.`}
      />
      {!offline && !preview && (
        <NextStep
          icon={Droplets}
          action={
            <Button onClick={check} disabled={checking} data-primary className="max-sm:w-full">
              {checking ? <Spinner /> : <CloudDownload aria-hidden />} {checking ? "Fetching the forecast…" : "Check the forecast now"}
            </Button>
          }
        >
          {spells[0]
            ? <>Damp air <span data-user-content>{span(spells[0].start, hourAfter(spells[0].end))}</span>. {rule?.advice}</>
            : "No damp spell in the forecast."}
        </NextStep>
      )}
      {hum.error && <ErrorState error={hum.error} onRetry={hum.reload} title="Could not load the forecast" />}
      {!offline && !h && !hum.error && <Loading what="the forecast" tiles={3} cards={1} />}
      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Droplets className="size-5" aria-hidden /> Damp spells
          </CardTitle>
        </CardHeader>
        <CardContent>
          {board.loading && !board.data && !h ? (
            <TableSkeleton rows={4} what="the damp spells" />
          ) : spells.length === 0 ? (
            <EmptyState icon={ShieldCheck} title="No damp spell in the forecast">
              No {rule?.minHours ?? 3} hours in a row at {threshold}% or more inside.
            </EmptyState>
          ) : (
            <Table aria-label="Damp spells" data-user-content>
              <TableHeader>
                <TableRow>
                  <TableHead>From</TableHead>
                  <TableHead>Until</TableHead>
                  <TableHead className="text-right">Hours</TableHead>
                  <TableHead className="text-right">Est. peak</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {spells.map((s) => (
                  <TableRow key={s.start}>
                    <TableCell>{hour(s.start)}</TableCell>
                    <TableCell>{hour(hourAfter(s.end))}</TableCell>
                    <TableCell className="text-right">{s.hours}</TableCell>
                    <TableCell className="text-right">
                      {s.peak >= 80 ? (
                        <Badge variant="destructive" data-status>
                          <Droplets aria-hidden /> {s.peak}%
                        </Badge>
                      ) : (
                        <Badge variant="secondary">{s.peak}%</Badge>
                      )}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          )}
          {/* How the estimate is worked out, in one line, in view: it is a model, not a reading. */}
          {h?.method && spells.length > 0 && <p className="text-muted-foreground mt-3 max-w-[75ch]" data-user-content data-method>{h.method}</p>}
          {/* Where the alert line comes from, in view: a published storage limit, not a guess. */}
          {rule?.source && <p className="text-muted-foreground mt-2 max-w-[65ch] max-sm:hidden" data-user-content data-rule-source>Why {threshold}%: {rule.source.replace(/^\d+% is /, "")}</p>}
          {/* Why these hours and not the other humid ones: the words, folded under the table. */}
          <details className="text-muted-foreground mt-2" data-damp-why>
            <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">Why these hours</summary>
            <div className="grid max-w-[75ch] gap-2 pb-2" data-user-content>
              {rule && <p>{rule.text}</p>}
              {(h?.basis ?? board.data?.humidity?.basis) && <p data-basis>{h?.basis ?? board.data?.humidity?.basis}</p>}
              {(h?.measured ?? board.data?.humidity?.measured ?? []).map((m) => (
                <p key={m.key} data-measured>
                  Measured: {m.zoneName}, {span(m.start, hourAfter(m.end))}, up to {m.peak}%: an SCO issue raised by its KPI.
                </p>
              ))}
              {(h?.outdoor ?? board.data?.humidity?.outdoor) && <p>{(h?.outdoor ?? board.data?.humidity?.outdoor)?.text}</p>}
            </div>
          </details>
        </CardContent>
        {!offline && (
          <CardContent className="grid gap-3 border-t pt-6">
            <h3 className="flex items-center gap-2 font-semibold">
              <Warehouse className="size-5" aria-hidden /> <span>Zone sensors</span>
            </h3>
            {zones.error && <ErrorState error={zones.error} onRetry={zones.reload} title="Could not load the zone readings" />}
            {!zones.data && !zones.error && <TableSkeleton rows={4} what="the zone readings" />}
            {zones.data && zones.data.zones.length === 0 && <EmptyState icon={Warehouse} title="No sensors connected">Damp-air alerts use the weather forecast.</EmptyState>}
            {zones.data && zones.data.zones.length > 0 && (
              <Table aria-label="Humidity readings by zone" data-user-content>
                <TableHeader>
                  <TableRow>
                    <TableHead>Zone</TableHead>
                    <TableHead className="text-right">Last</TableHead>
                    <TableHead className="text-right">Damp hours</TableHead>
                    <TableHead>Damp spells</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {zones.data.zones.map((z) => (
                    <TableRow key={z.zoneId}>
                      <TableCell>
                        {z.name}
                        <span className="text-muted-foreground block text-sm">{z.stores}</span>
                      </TableCell>
                      <TableCell className="text-right">
                        {z.last.rh}%{z.last.tempC != null && <span className="text-muted-foreground block text-sm">{z.last.tempC} °C</span>}
                      </TableCell>
                      <TableCell className="text-right">{z.hoursDamp}</TableCell>
                      <TableCell className="whitespace-normal">
                        {z.spells.length === 0 ? (
                          <span className="text-muted-foreground">none</span>
                        ) : z.storage ? (
                          z.spells.map((s) => (
                            <span key={s.start} className="block">
                              <Badge variant={s.peak >= 80 ? "destructive" : "secondary"} data-status>
                                <Droplets aria-hidden /> {s.peak}%
                              </Badge>{" "}
                              {s.text}
                            </span>
                          ))
                        ) : (
                          `${count(z.spells.length, "spell")}, doors open for receiving. ${z.spells[z.spells.length - 1].text}`
                        )}
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            )}
            {zones.data && zones.data.zones.length > 0 && (
              <details className="text-muted-foreground" data-zone-why>
                <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">About these readings</summary>
                <p className="max-w-[75ch] pb-2" data-user-content>
                  {zones.data.from && zones.data.to ? `${span(zones.data.from, hourAfter(zones.data.to))}. ` : ""}
                  {zones.data.text}
                </p>
              </details>
            )}
          </CardContent>
        )}
      </Card>
      {h && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ThermometerSun className="size-5" aria-hidden /> Hourly forecast
            </CardTitle>
            <CardDescription>
              <span title={TERMS.dewPoint}>Area: inside, estimated<span className="max-sm:hidden"> at {h.rule?.insideC ?? 12} °C</span>. Dashed: outdoors.</span>
            </CardDescription>
          </CardHeader>
          {/* The chart's ticks and labels are the forecast's values: data. */}
          <CardContent data-user-content>
            {h.readings.length ? <ForecastChart h={h} /> : <EmptyState icon={CloudRain} title="No readings yet">Use "Check the forecast now".</EmptyState>}
          </CardContent>
        </Card>
      )}
      {(h || offline) && (
        <div className="grid grid-cols-[repeat(auto-fill,minmax(min(100%,15rem),1fr))] gap-4" data-user-content>
          <Card className="gap-2 py-4">
            <CardHeader className="px-4">
              <CardDescription>Now at the warehouse</CardDescription>
              <CardAction>
                <Gauge className="text-muted-foreground size-5" aria-hidden />
              </CardAction>
            </CardHeader>
            <CardContent className="px-4">
              <AlertStateBadge state={h?.state.state ?? board.data?.humidity?.state?.state} className="text-base" />
              {/* One "now": live or recorded, in one short line; the clock the times are in under Details. */}
              {h && (
                <>
                  <p className="text-muted-foreground mt-1" data-forecast-what>
                    {h.source === "mock"
                      ? `A real National Weather Service forecast, issued ${h.issuedAt ? day(h.issuedAt.slice(0, 10)) : "10 Dec"}, shown as this week.`
                      : "Live forecast."}{" "}
                    Now: {hour(h.now)}.
                  </p>
                  <details className="text-muted-foreground">
                    <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Details</summary>
                    <p data-forecast-line>
                      {h.source === "mock"
                        ? `Forecast: issued${h.issuedAt ? ` ${day(h.issuedAt.slice(0, 10))}` : ""} for the warehouse's grid point and shown as the contest's week; now is ${hour(h.now)}. Not live.`
                        : `Forecast: ${forecastFrom(h)}${h.fetchedAt ? `, fetched at ${clock(h.fetchedAt)}` : ""}; now is ${hour(h.now)}.`}{" "}
                      {h.source === "mock" ? "Live, in Settings, uses today's forecast. " : ""}Times are warehouse time ({WAREHOUSE_ZONE}). Stock and orders are the contest's Fri 11 Dec.
                    </p>
                  </details>
                </>
              )}
            </CardContent>
          </Card>
          <Card className="gap-2 py-4">
            <CardHeader className="px-4">
              <CardDescription>Damp spells ahead</CardDescription>
              <CardAction>
                <Droplets className="text-muted-foreground size-5" aria-hidden />
              </CardAction>
              <CardTitle className="text-2xl">{spells.length}</CardTitle>
            </CardHeader>
            <CardContent className="text-muted-foreground px-4">{spells[0] ? `next ${span(spells[0].start, hourAfter(spells[0].end))}` : "none in the forecast"}</CardContent>
          </Card>
          <Card className="gap-2 py-4">
            <CardHeader className="px-4">
              <CardDescription>Issues raised in SCO</CardDescription>
              <CardAction>
                <TriangleAlert className="text-muted-foreground size-5" aria-hidden />
              </CardAction>
              <CardTitle className="text-2xl">{offline ? "n/a" : issues.data ? openDamp.length : "…"}</CardTitle>
            </CardHeader>
            <CardContent className="text-muted-foreground px-4">{issues.data && !offline ? (sensedN ? `open: ${aheadN} for spells ahead, ${sensedN} measured by sensors` : "open, for spells ahead") : "open"}</CardContent>
          </Card>
          {!offline && (
            // Zone sensors: none until one sends readings; the forecast drives the alerts meanwhile.
            <Card className="gap-2 py-4" data-zone-feed={zones.data?.feed?.state ?? ""}>
              <CardHeader className="px-4">
                <CardDescription>Inside sensors</CardDescription>
                <CardAction>
                  <Cpu className="text-muted-foreground size-5" aria-hidden />
                </CardAction>
                <CardTitle className="text-2xl">{feedTitle(zones.data?.feed)}</CardTitle>
              </CardHeader>
              <CardContent className="text-muted-foreground px-4">{feedLine(zones.data?.feed)}</CardContent>
            </Card>
          )}
        </div>
      )}
      {!offline && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <TriangleAlert className="size-5" aria-hidden /> SCO issues
            </CardTitle>
            <CardDescription className="max-sm:hidden">
              One damp-air issue per spell; it moves with its spell.
            </CardDescription>
          </CardHeader>
          <CardContent>
            {issues.error && <ErrorState error={issues.error} onRetry={issues.reload} />}
            {!issues.data && !issues.error && <TableSkeleton rows={3} what="the issues" />}
            {issues.data && damp.length === 0 && <EmptyState icon={ShieldCheck} title="No damp-air issue raised" />}
            {damp.length > 0 && (
              <Table aria-label="Damp-air issues" data-user-content>
                <TableHeader>
                  <TableRow>
                    <TableHead>Severity</TableHead>
                    <TableHead>Status in SCO</TableHead>
                    <TableHead>Issue</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {[...openDamp, ...damp.filter((i) => i.status === "closed")].map((i) => (
                    <TableRow key={i.uid}>
                      <TableCell>
                        <SeverityBadge severity={i.severity} />
                      </TableCell>
                      <TableCell>
                        {i.status === "closed" ? (
                          <Badge variant="secondary" data-status>
                            <Check aria-hidden /> Closed
                          </Badge>
                        ) : (
                          <Badge variant="outline" data-status className="border-warning/40 bg-warning/15 text-warning">
                            <TriangleAlert aria-hidden /> Open
                          </Badge>
                        )}
                      </TableCell>
                      <TableCell className="whitespace-normal">
                        {i.description}
                        {i.status === "closed" && i.note && <span className="text-muted-foreground block text-sm">{i.note}</span>}
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            )}
          </CardContent>
        </Card>
      )}
      {!offline && (
        // Whether the hourly forecast check is working (the production's errors by kind): a
        // fold at the end, as Sam needs it only when an alert looks wrong.
        <details className="text-muted-foreground rounded-xl border px-4" data-hourly-checks open={checksOpen} onToggle={(e) => setChecksOpen((e.currentTarget as HTMLDetailsElement).open)}>
          <summary className="flex min-h-12 cursor-pointer items-center gap-2 font-medium">
            <Workflow className="size-5" aria-hidden /> Hourly check:
            <span className="font-normal" data-user-content>{errs.data ? `${count(errs.data.errors, "error")}, ${count(errs.data.days, "day")}` : errs.error ? "could not load" : "…"}</span>
          </summary>
          {/* Drawn only while open, as the other folds. */}
          {checksOpen && <div className="grid gap-2 pb-4">
            <p>If the hourly check cannot fetch the forecast, damp-air alerts keep using the last one. Errors here say so.</p>
            {errs.data && (
              <>
                <p data-user-content>{errs.data.text}</p>
                {errs.data.groups.length > 0 && (
                  <ul aria-label="Errors and warnings by kind" className="grid gap-2">
                    {errs.data.groups.slice(0, 4).map((g) => (
                      <li key={g.component + g.type + g.kind} className="break-words">
                        <Badge variant={g.type === "error" ? "destructive" : "secondary"} data-status>
                          {g.type === "error" ? <TriangleAlert aria-hidden /> : <Gauge aria-hidden />} {g.count}x {g.type}
                        </Badge>{" "}
                        <span className="text-foreground">{g.said}</span>
                        {/* Both weather modes run on the contest's calendar: the day only, as calls are shown. */}
                        <span className="block text-sm">last logged {logged(g.last)}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </>
            )}
          </div>}
        </details>
      )}
    </div>
  )
}

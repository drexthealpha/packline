import * as React from "react"
import { Check, CircleCheckBig, CloudDownload, Cpu, CloudRain, Droplets, Gauge, ShieldCheck, ThermometerSun, TriangleAlert, Warehouse } from "lucide-react"
import { Link } from "react-router"
import { Area, ComposedChart, CartesianGrid, Line, ReferenceArea, ReferenceLine, XAxis, YAxis } from "recharts"
import { toast } from "sonner"

import { AlertStateBadge, SeverityBadge } from "@/components/badges"
import { Fold } from "@/components/fold"
import { NextStep } from "@/components/next-step"
import { ReadingForm } from "@/components/reading-form"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading, TableSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { api, offline, refreshAll, saveSettings, useApi, useAsOf, useBoard, type Humidity, type Issue, type ProductionErrors, type Zones, type ZoneFeed } from "@/lib/api"
import { TERMS, count, day, hour, hourAfter, logged, span } from "@/lib/format"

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

/** The readings-inside tile: none yet, or how many hours came in, and how (meter or sensor). */
function feedTitle(f?: ZoneFeed): string {
  if (!f) return "…"
  return f.state === "none" ? "None yet" : count(f.rows, "hour")
}

function feedLine(f?: ZoneFeed): string {
  if (!f) return "loading"
  if (f.state === "none") return "Type one in below."
  const how = [f.meter ? `${f.meter} from your meter` : "", f.sensor ? `${f.sensor} from sensors` : ""].filter(Boolean).join(", ")
  return `${how || "Read inside"}.${f.last ? ` Last ${logged(f.last)}.` : ""}`
}

export default function WeatherPage() {
  const board = useBoard()
  const hum = useApi<Humidity>(offline ? null : "humidity")
  const issues = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const zones = useApi<Zones>(offline ? null : "zones")
  const errs = useApi<ProductionErrors>(offline ? null : "production/errors")
  const [checking, setChecking] = React.useState(false)
  const [readingOpen, setReadingOpen] = React.useState(false)
  const [switching, setSwitching] = React.useState(false)
  const wc = errs.data?.weatherCheck
  const preview = useAsOf()
  const h = hum.data
  const spells = h?.spells ?? board.data?.humidity?.spells ?? []
  // Real readings moved the estimate for some zone: the table shows that peak before the estimate.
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
        r.issuesUpdated ? `${count(r.issuesUpdated, "issue")} updated` : "",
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

  // One switch between the recorded 10 Dec forecast (the default: the walkthrough's figures
  // come from it) and today's live one; the same setting as in Settings.
  const live = h?.source === "nws"
  const switchForecast = async (to: "live" | "recorded") => {
    setSwitching(true)
    try {
      const out = await saveSettings({ forecast: to })
      if (out.weather?.error) toast.error("The forecast did not change", { description: out.weather.error })
      else toast.success(to === "live" ? "Now using today's live forecast" : "Back to the recorded forecast of 10 Dec", { description: "The pages and the SCO issues follow it." })
      refreshAll()
    } catch (e) {
      toast.error("The forecast did not change", { description: (e as Error).message })
    } finally {
      setSwitching(false)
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
          {/* A zone reading damp now: act now; the forecast's spell comes after (as the Plan card says).
              A reading under the damp line follows the spell, as on the Plan card (panel 57). */}
          {h?.actNow ? (
            <span className="block" data-user-content data-measured-first data-act-now>{h.actNow.text}</span>
          ) : !spells[0] && h?.fromReadings && <span className="block" data-user-content data-measured-first>{h.fromReadings.text}</span>}
          {spells[0]
            ? h?.actNow
              ? <>More damp air forecast <span data-user-content>{span(spells[0].start, hourAfter(spells[0].end))}</span>.</>
              : <>Damp air <span data-user-content>{span(spells[0].start, hourAfter(spells[0].end))}</span>. {h?.step ?? rule?.advice}
                  {/* The peak is an estimate: what it assumes and what replaces it (weather.estimate_line). */}
                  {h?.worstCase && <span className="text-muted-foreground block" data-user-content data-worst-case>{h.worstCase}</span>}
                  {h?.fromReadings && <span className="text-muted-foreground block" data-user-content data-measured>{h.fromReadings.text}</span>}</>
            : "No damp spell in the forecast."}
        </NextStep>
      )}
      {/* Is the damp-air warning current? The hourly check's failures (InterSystems Ideas
          DPI-I-772, errors counted by kind), said for Sam; the counts by kind are on For IT. */}
      {!offline && wc && (
        <p className={wc.state === "failing" ? "text-destructive flex items-start gap-2" : "text-muted-foreground flex items-start gap-2"} data-weather-check={wc.state} role={wc.state === "failing" ? "alert" : undefined}>
          {wc.state === "failing" ? <TriangleAlert className="mt-0.5 size-5 shrink-0" aria-hidden /> : <CircleCheckBig className="mt-0.5 size-5 shrink-0" aria-hidden />}
          <span>
            <span className="font-medium">Weather check: </span>
            {/* Working: a badge says it (earlier failures are counted on For IT); failing: the
                whole sentence, as Sam must act. */}
            {wc.state === "failing" ? (
              <span data-user-content>{wc.text}</span>
            ) : (
              <Badge variant="secondary" data-user-content title={wc.text}>
                Working
              </Badge>
            )}{" "}
            {wc.state === "failing" && (
              <Link to="/it" className="inline-flex min-h-12 items-center underline underline-offset-4">
                What IT sees
              </Link>
            )}
          </span>
        </p>
      )}
      {!offline && !preview && h && (
        <div className="flex flex-wrap items-center gap-x-4 gap-y-2" data-forecast-switch={live ? "live" : "recorded"}>
          {/* The header's badge says which forecast is shown ("Recorded weather"); here only the switch. */}
          {live && <p className="text-muted-foreground max-w-[75ch]" data-user-content>Today&apos;s live forecast.</p>}
          <Button variant="outline" className="min-h-12" onClick={() => void switchForecast(live ? "recorded" : "live")} disabled={switching}>
            {switching ? <Spinner /> : <CloudDownload aria-hidden />} {live ? "Use the recorded forecast" : "Use today's live forecast"}
          </Button>
        </div>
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
                  <TableHead className="text-right">Peak, worst case</TableHead>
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
          {/* How the estimate is worked out, where the 65% comes from and why only these hours:
              all one press away, so the table and what to do stay in view. */}
          {(h?.method || rule) && (
            <details className="text-muted-foreground mt-2" data-damp-why>
              <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">How it’s worked out</summary>
              <div className="grid max-w-[75ch] gap-2 pb-2" data-user-content>
                {h?.method && spells.length > 0 && <p data-method>{h.method}</p>}
                {rule?.source && <p data-rule-source>Why {threshold}%: {rule.source.replace(/^\d+% is /, "")}</p>}
                {rule && <p>{rule.text}</p>}
                {(h?.basis ?? board.data?.humidity?.basis) && <p data-basis>{h?.basis ?? board.data?.humidity?.basis}</p>}
                {(h?.measured ?? board.data?.humidity?.measured ?? []).map((m) => (
                  <p key={m.key} data-measured>
                    Measured: {m.zoneName}, {span(m.start, hourAfter(m.end))}, up to {m.peak}%: an SCO issue raised by its KPI.
                  </p>
                ))}
                {(h?.outdoor ?? board.data?.humidity?.outdoor) && <p>{(h?.outdoor ?? board.data?.humidity?.outdoor)?.text}</p>}
                {h && h.readings.length > 0 && (
                  <p data-pipeline>
                    Into SCO: the forecast&apos;s {h.readings.length} hours through the pipeline Weather; readings inside through Readings.
                  </p>
                )}
              </div>
            </details>
          )}
        </CardContent>
        {!offline && (
          <CardContent className="grid gap-3 border-t pt-6">
            <h3 className="flex items-center gap-2 font-semibold">
              <Warehouse className="size-5" aria-hidden /> <span>Readings inside</span>
            </h3>
            {zones.error && <ErrorState error={zones.error} onRetry={zones.reload} title="Could not load the zone readings" />}
            {!zones.data && !zones.error && <TableSkeleton rows={4} what="the zone readings" />}
            {/* No real reading: the sample readings below take the space (labelled as samples), else the empty state. */}
            {zones.data && zones.data.zones.length === 0 && !zones.data.sample && <EmptyState icon={Warehouse} title="No readings yet" />}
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
                        {/* Where the number comes from, in plain words: a reading, not the estimate. */}
                        <span className="text-muted-foreground block text-sm" data-reading-from>{hour(z.last.time)}, {z.last.from ?? "sensor"}</span>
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
            {/* The estimate side by side with the readings for the same hours, once there are any. */}
            {zones.data?.check && <p className="text-muted-foreground max-w-[75ch]" data-user-content data-estimate-check>{zones.data.check.text}</p>}
            {zones.data?.sample && (
              // Packline's own dataset: generated sample readings, shown apart and labelled; they raise nothing.
              <details className="text-muted-foreground" data-sample-readings>
                <summary className="inline-flex min-h-12 cursor-pointer items-center gap-1 font-medium underline underline-offset-4">
                  Sample readings <span data-user-content>({zones.data.sample.rows})</span>
                </summary>
                <div className="grid max-w-[75ch] gap-2 pb-2" data-user-content>
                  <p className="text-foreground font-medium" data-sample-label>{zones.data.sample.label}</p>
                  <Table aria-label="Generated sample readings by zone">
                    <TableHeader>
                      <TableRow>
                        <TableHead>Zone</TableHead>
                        <TableHead className="text-right">Kept at</TableHead>
                        <TableHead className="text-right">Low to high</TableHead>
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {zones.data.sample.zones.map((z) => (
                        <TableRow key={z.zoneId}>
                          <TableCell>{z.name}</TableCell>
                          <TableCell className="text-right">{z.tempC != null ? `${z.tempC} °C` : ""}</TableCell>
                          <TableCell className="text-right">{z.low}% to {z.high}%</TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                  {zones.data.sample.check && <p data-sample-check>{zones.data.sample.check.text}</p>}
                  <p>{span(zones.data.sample.from, hourAfter(zones.data.sample.to))}: made from the recorded forecast with the estimate's own settings.</p>
                </div>
              </details>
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
            {zones.data?.files?.folder && (
              // Readings from sensors come in as files: SCO's Data Integration pipeline Readings (file source).
              <details className="text-muted-foreground" data-readings-files>
                <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">Sensor files</summary>
                <div className="grid max-w-[75ch] gap-2 pb-2" data-user-content>
                  <p>
                    A sensor or logger saves a file of readings (columns zone, time, humidity) in the readings folder. SCO&apos;s Data Integration pipeline Readings loads it within seconds, and each reading counts for its hour instead of the estimate.
                  </p>
                  <p>Folder, for IT: {zones.data.files.folder} in the SCO container.</p>
                  {zones.data.files.last && (
                    <p data-readings-last className={zones.data.files.last.error ? "text-destructive" : undefined}>
                      Last file: {zones.data.files.last.file}, {zones.data.files.last.error ? `not loaded: ${zones.data.files.last.error}` : count(zones.data.files.last.saved, "reading")} ({zones.data.files.last.at.slice(11, 16)}).
                    </p>
                  )}
                </div>
              </details>
            )}
            {!preview && h && (
              // A handheld meter's reading, typed in: folded, as Sam opens it only with the meter in hand.
              <details className="group" data-reading-fold open={readingOpen} onToggle={(e) => setReadingOpen((e.currentTarget as HTMLDetailsElement).open)}>
                <summary className="inline-flex min-h-12 cursor-pointer items-center gap-2 font-medium underline underline-offset-4">
                  <Gauge className="size-5" aria-hidden /> Type in a meter reading
                </summary>
                {readingOpen && <ReadingForm
                now={h.now}
                threshold={threshold}
                onSaved={() => {
                  zones.reload()
                  hum.reload()
                  issues.reload()
                  board.reload()
                }}
              />}
              </details>
            )}
          </CardContent>
        )}
      </Card>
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
                        <SeverityBadge severity={i.severity} watch />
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
      {(h || offline) && (
        // The hour-by-hour chart and the forecast's summary: for a closer look, folded.
        <Card>
          <CardContent>
            <Fold heading="h2" icon={<ThermometerSun className="size-5 shrink-0" aria-hidden />} title="Hourly forecast">
              <div className="grid gap-4">
              {h && (
                <div className="grid gap-2">
                  <p className="text-muted-foreground">
                    <span title={TERMS.dewPoint}>Area: inside, estimated<span className="max-sm:hidden"> at {h.rule?.insideC ?? 12} °C</span>. Dashed: outdoors.</span>
                  </p>
                  {/* The chart's ticks and labels are the forecast's values: data. */}
                  <div data-user-content>
                    {h.readings.length ? <ForecastChart h={h} /> : <EmptyState icon={CloudRain} title="No readings yet">Use "Check the forecast now".</EmptyState>}
                  </div>
                </div>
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
                          {/* Which forecast, in plain words: the recorded one is moved onto the contest's
                              week, as the contest data ends Fri 11 Dec; the technical line is on For IT. */}
                          <p className="text-muted-foreground mt-1" data-forecast-what>
                            Now: {hour(h.now)}.
                          </p>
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
                        <CardDescription>Readings inside</CardDescription>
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
        
              </div>
            </Fold>
          </CardContent>
        </Card>
      )}
    </div>
  )
}

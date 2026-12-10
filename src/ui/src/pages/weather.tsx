import * as React from "react"
import { CloudDownload, CloudRain, Droplets, Gauge, ShieldCheck, ThermometerSun, TriangleAlert } from "lucide-react"
import { Area, AreaChart, CartesianGrid, ReferenceArea, ReferenceLine, XAxis, YAxis } from "recharts"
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
import { api, offline, useApi, useBoard, type Humidity, type Issue } from "@/lib/api"
import { count, day, hour, hourAfter, span } from "@/lib/format"

const config = { rh: { label: "Humidity %", color: "var(--chart-4)" } } satisfies ChartConfig

function ForecastChart({ h }: { h: Humidity }) {
  const data = h.readings.filter((r) => r.time >= h.now.slice(0, 11) + "00:00")
  // One tick per day, at midnight, named like the rest of the screens: "Fri 11 Dec".
  const ticks = data.map((r) => r.time).filter((t) => t.endsWith("T00:00"))
  return (
    <ChartContainer config={config} className="aspect-auto h-80 w-full">
      <AreaChart data={data} margin={{ left: 0, right: 16 }} accessibilityLayer title="Hourly outdoor humidity forecast, area chart">
        <defs>
          <linearGradient id="rhFill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="5%" stopColor="var(--color-rh)" stopOpacity={0.5} />
            <stop offset="95%" stopColor="var(--color-rh)" stopOpacity={0.05} />
          </linearGradient>
        </defs>
        <CartesianGrid vertical={false} />
        {h.spells.map((s) => (
          <ReferenceArea key={s.start} x1={s.start} x2={s.end} fill="var(--destructive)" fillOpacity={0.1} />
        ))}
        <XAxis dataKey="time" ticks={ticks} tickLine={false} axisLine={false} minTickGap={8} tickFormatter={(t: string) => day(t).replace(/ \w+$/, "")} />
        <YAxis domain={[0, 100]} ticks={[0, 50, 85, 100]} tickLine={false} axisLine={false} width={56} tickFormatter={(v) => `${v}%`} />
        <ChartTooltip content={<ChartTooltipContent labelFormatter={(_, p) => hour(String(p?.[0]?.payload?.time ?? ""))} />} />
        <ReferenceLine y={h.threshold} stroke="var(--destructive)" strokeDasharray="6 4" />
        <ReferenceLine x={h.now} stroke="var(--foreground)" strokeOpacity={0.5} />
        <Area dataKey="rh" type="monotone" stroke="var(--color-rh)" fill="url(#rhFill)" strokeWidth={2} connectNulls />
      </AreaChart>
    </ChartContainer>
  )
}

export default function WeatherPage() {
  const board = useBoard()
  const hum = useApi<Humidity>(offline ? null : "humidity")
  const issues = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const [checking, setChecking] = React.useState(false)
  const h = hum.data
  const spells = h?.spells ?? board.data?.humidity?.spells ?? []
  const threshold = h?.threshold ?? board.data?.humidity?.threshold ?? 85
  const damp = issues.data?.issues.filter((i) => i.kind === "damp") ?? []

  const check = async () => {
    setChecking(true)
    try {
      const r = await api<{ issuesRaised: number }>("humidity/check", { method: "POST" })
      toast.success(r.issuesRaised ? `${count(r.issuesRaised, "new damp-air issue")} raised in SCO` : "Forecast fetched: no new damp spell", {
        description: "Readings and issues are up to date.",
      })
      hum.reload()
      issues.reload()
      board.reload()
    } catch (e) {
      toast.error("Could not fetch the forecast", { description: (e as Error).message })
    } finally {
      setChecking(false)
    }
  }

  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={CloudRain} title="Weather" description={`Damp air: ${threshold}% humidity or more for 3 hours.`} />
      {!offline && (
        <NextStep
          icon={Droplets}
          action={
            <Button onClick={check} disabled={checking} data-primary className="max-sm:w-full">
              {checking ? <Spinner /> : <CloudDownload aria-hidden />} {checking ? "Fetching the forecast…" : "Check the forecast now"}
            </Button>
          }
        >
          {spells[0] ? `Next damp spell: ${span(spells[0].start, hourAfter(spells[0].end))}. Cover the soft goods before it.` : "No damp spell in the forecast."}
        </NextStep>
      )}
      {hum.error && <ErrorState error={hum.error} onRetry={hum.reload} title="Could not load the forecast" />}
      {!offline && !h && !hum.error && <Loading what="the forecast" tiles={3} cards={1} />}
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
              {h && <p className="text-muted-foreground mt-1">{hour(h.now)}</p>}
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
              <CardTitle className="text-2xl">{offline ? "n/a" : issues.data ? damp.length : "…"}</CardTitle>
            </CardHeader>
            <CardContent className="text-muted-foreground px-4">one per damp spell</CardContent>
          </Card>
        </div>
      )}
      {h && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ThermometerSun className="size-5" aria-hidden /> Hourly humidity forecast
            </CardTitle>
            <CardDescription>
              US weather service, {h.location}. Shaded: damp spells.
            </CardDescription>
          </CardHeader>
          <CardContent>
            {h.readings.length ? <ForecastChart h={h} /> : <EmptyState icon={CloudRain} title="No readings yet">Use "Check the forecast now".</EmptyState>}
          </CardContent>
        </Card>
      )}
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
              Nothing at or above {threshold}% for 3 hours.
            </EmptyState>
          ) : (
            <Table aria-label="Damp spells" data-user-content>
              <TableHeader>
                <TableRow>
                  <TableHead>From</TableHead>
                  <TableHead>Until</TableHead>
                  <TableHead className="text-right">Hours</TableHead>
                  <TableHead className="text-right">Peak</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {spells.map((s) => (
                  <TableRow key={s.start}>
                    <TableCell>{hour(s.start)}</TableCell>
                    <TableCell>{hour(hourAfter(s.end))}</TableCell>
                    <TableCell className="text-right">{s.hours}</TableCell>
                    <TableCell className="text-right">
                      {s.peak >= 95 ? (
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
        </CardContent>
      </Card>
      {!offline && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <TriangleAlert className="size-5" aria-hidden /> Damp-air issues in SCO
            </CardTitle>
            <CardDescription>One per spell, in SCO's issue list.</CardDescription>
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
                    <TableHead>Issue</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {damp.map((i) => (
                    <TableRow key={i.uid}>
                      <TableCell>
                        <SeverityBadge severity={i.severity} />
                      </TableCell>
                      <TableCell className="whitespace-normal">{i.description}</TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            )}
          </CardContent>
        </Card>
      )}
    </div>
  )
}

import * as React from "react"
import { CloudDownload, CloudRain, Droplets, Gauge, ShieldCheck, ThermometerSun, TriangleAlert } from "lucide-react"
import { Area, AreaChart, CartesianGrid, ReferenceArea, ReferenceLine, XAxis, YAxis } from "recharts"
import { toast } from "sonner"

import { AlertStateBadge, SeverityBadge } from "@/components/badges"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, PageSkeleton, TableSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { api, offline, useApi, useBoard, type Humidity, type Issue } from "@/lib/api"
import { day, hour } from "@/lib/format"

const config = { rh: { label: "Humidity %", color: "var(--chart-4)" } } satisfies ChartConfig

function ForecastChart({ h }: { h: Humidity }) {
  const data = h.readings.filter((r) => r.time >= h.now.slice(0, 11) + "00:00")
  return (
    <ChartContainer config={config} className="aspect-auto h-80 w-full">
      <AreaChart data={data} margin={{ left: 0, right: 8 }} accessibilityLayer>
        <defs>
          <linearGradient id="rhFill" x1="0" y1="0" x2="0" y2="1">
            <stop offset="5%" stopColor="var(--color-rh)" stopOpacity={0.5} />
            <stop offset="95%" stopColor="var(--color-rh)" stopOpacity={0.05} />
          </linearGradient>
        </defs>
        <CartesianGrid vertical={false} />
        {h.spells.map((s) => (
          <ReferenceArea key={s.start} x1={s.start} x2={s.end} fill="var(--destructive)" fillOpacity={0.08} />
        ))}
        <XAxis dataKey="time" tickLine={false} axisLine={false} minTickGap={40} tickFormatter={(t: string) => `${day(t).slice(0, 3)} ${t.slice(11, 16)}`} />
        <YAxis domain={[0, 100]} tickLine={false} axisLine={false} width={60} tickFormatter={(v) => `${v}%`} />
        <ChartTooltip content={<ChartTooltipContent labelFormatter={(_, p) => hour(String(p?.[0]?.payload?.time ?? ""))} />} />
        <ReferenceLine y={h.threshold} stroke="var(--destructive)" strokeDasharray="6 4" label={{ value: `${h.threshold}%`, position: "insideTopRight", fill: "var(--destructive)" }} />
        <ReferenceLine x={h.now} stroke="var(--foreground)" strokeOpacity={0.4} />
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
      toast.success(r.issuesRaised ? `${r.issuesRaised} new damp-air issue(s) raised in SCO` : "Forecast fetched: no new spell", {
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
      <PageHeader icon={CloudRain} title="Weather" description={`When damp air comes: outdoor humidity at or above ${threshold}% for 3 hours or more raises one SCO issue.`}>
        {!offline && (
          <Button onClick={check} disabled={checking}>
            {checking ? <Spinner /> : <CloudDownload />} Check the forecast now
          </Button>
        )}
      </PageHeader>
      {hum.error && <ErrorState error={hum.error} onRetry={hum.reload} title="Could not load the forecast" />}
      {!offline && !h && !hum.error && <PageSkeleton tiles={3} cards={1} />}
      {(h || offline) && (
        <div className="grid grid-cols-1 gap-4 min-[420px]:grid-cols-3">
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
            <CardContent className="text-muted-foreground px-4">{spells[0] ? `next ${hour(spells[0].start)}` : "none in the forecast"}</CardContent>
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
              US National Weather Service, for the warehouse at {h.location}. Dashed line: {h.threshold}%. Shaded: damp spells.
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
          <CardDescription>Cover the soft goods and check the draftier corners before each one.</CardDescription>
        </CardHeader>
        <CardContent>
          {board.loading && !board.data && !h ? (
            <TableSkeleton rows={4} />
          ) : spells.length === 0 ? (
            <EmptyState icon={ShieldCheck} title="No damp spell in the forecast">
              Nothing at or above {threshold}% for 3 hours.
            </EmptyState>
          ) : (
            <Table aria-label="Damp spells">
              <TableHeader>
                <TableRow>
                  <TableHead>From</TableHead>
                  <TableHead>To</TableHead>
                  <TableHead className="text-right">Hours</TableHead>
                  <TableHead className="text-right">Peak</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {spells.map((s) => (
                  <TableRow key={s.start}>
                    <TableCell>{hour(s.start)}</TableCell>
                    <TableCell>{hour(s.end)}</TableCell>
                    <TableCell className="text-right">{s.hours}</TableCell>
                    <TableCell className="text-right">
                      <Badge variant={s.peak >= 95 ? "destructive" : "secondary"}>{s.peak}%</Badge>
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
            <CardDescription>Raised by the hourly service, once per spell. Also in SCO's issue list.</CardDescription>
          </CardHeader>
          <CardContent>
            {issues.error && <ErrorState error={issues.error} onRetry={issues.reload} />}
            {!issues.data && !issues.error && <TableSkeleton rows={3} />}
            {issues.data && damp.length === 0 && <EmptyState icon={ShieldCheck} title="No damp-air issue raised" />}
            {damp.length > 0 && (
              <Table aria-label="Damp-air issues">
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

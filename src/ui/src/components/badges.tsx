import {
  BadgeCheck,
  CircleAlert,
  CircleCheck,
  CircleDashed,
  CircleOff,
  Clock,
  Droplets,
  Hourglass,
  OctagonX,
  ShieldAlert,
  CircleMinus,
  TriangleAlert,
} from "lucide-react"

import type * as React from "react"

import { Badge } from "@/components/ui/badge"
import type { AlertState, Lot, Standing } from "@/lib/api"
import { TERMS } from "@/lib/format"
import { cn } from "@/lib/utils"

const tone = {
  bad: "border-destructive/30 bg-destructive/10 text-destructive",
  warn: "border-warning/40 bg-warning/15 text-warning",
  ok: "border-success/30 bg-success/10 text-success",
  muted: "",
}

export function StandingBadge({ standing }: { standing: Standing | null }) {
  const map = {
    "Very poor": [OctagonX, tone.bad],
    Poor: [CircleMinus, tone.bad],
    Watch: [TriangleAlert, tone.warn],
    Reliable: [BadgeCheck, tone.ok],
  } as const
  if (!standing) return <Badge variant="outline">No deliveries</Badge>
  const [Icon, cls] = map[standing]
  return (
    <Badge variant="outline" data-status className={cls} title={TERMS.bands}>
      <Icon aria-hidden /> {standing}
    </Badge>
  )
}

export type Level = "bad" | "warn" | "ok"

/** The colour of a value against SCO's two KPI thresholds: at the warning threshold red, at
 * the watching threshold amber, else green. A KPI whose warning threshold is below its
 * watching one is "lower is worse" (on time: under 80% red, under 90% amber). A KPI with
 * both thresholds at 0 has none and gets no colour. */
export function thresholdLevel(v: number | null | undefined, watching: number | null | undefined, warning: number | null | undefined): Level | undefined {
  if (v == null || watching == null || warning == null || (watching === 0 && warning === 0)) return undefined
  if (warning >= watching) return v >= warning ? "bad" : v >= watching ? "warn" : "ok"
  return v < warning ? "bad" : v < watching ? "warn" : "ok"
}

export function onTimeLevel(p: number | null | undefined): Level | undefined {
  return p == null ? undefined : p < 80 ? "bad" : p < 90 ? "warn" : "ok"
}

const LEVEL = {
  bad: [OctagonX, "text-destructive", "bad"],
  warn: [TriangleAlert, "text-warning", "watch"],
  ok: [CircleCheck, "text-success", "good"],
} as const

/** A value whose colour means something: the colour always comes with an icon, and the
 * icon with a word for screen readers, so red is never the only sign (UX law U5 R14). */
export function Tone({ level, children, className }: { level?: Level; children: React.ReactNode; className?: string }) {
  if (!level) return <span className={className}>{children}</span>
  const [Icon, cls, word] = LEVEL[level]
  return (
    <span data-status={level} className={cn("inline-flex items-center gap-1.5", cls, className)}>
      <Icon className="size-[0.8em] shrink-0" aria-hidden />
      {children}
      <span className="sr-only"> ({word})</span>
    </span>
  )
}

export function LotStateBadge({ state, reason }: { state: Lot["state"]; reason?: string }) {
  const map = {
    good: [CircleCheck, tone.ok, "Can ship"],
    alert: [Hourglass, tone.warn, "Ship first: 30 days or less left"],
    remove: [ShieldAlert, tone.bad, "Cannot ship"],
    expired: [OctagonX, tone.bad, "Expired"],
    empty: [CircleOff, tone.muted, "No stock"],
  } as const
  const [Icon, cls, label] = map[state]
  return (
    <Badge variant="outline" data-status className={cls}>
      <Icon aria-hidden /> {reason ? reason[0].toUpperCase() + reason.slice(1) : label}
    </Badge>
  )
}

export function AlertStateBadge({ state, className }: { state: AlertState["state"] | undefined; className?: string }) {
  const map = {
    Alerting: [Droplets, tone.bad, "Alerting: damp air now"],
    Pending: [Clock, tone.warn, "Pending: damp hour"],
    Recovering: [CircleDashed, tone.warn, "Recovering"],
    Normal: [CircleCheck, tone.ok, "Normal"],
    NoData: [CircleAlert, tone.muted, "No data"],
  } as const
  const [Icon, cls, label] = map[state ?? "NoData"]
  return (
    <Badge variant="outline" data-status className={cn(cls, className)}>
      <Icon aria-hidden /> {label}
    </Badge>
  )
}

/** One word per level on every page: High, Watch (one level under High, as the Plan says), Low.
 * watch is kept for callers; severity 2 always reads "Watch". */
export function SeverityBadge({ severity }: { severity: number; watch?: boolean }) {
  const [Icon, cls, label] =
    severity <= 1 ? ([OctagonX, tone.bad, "High"] as const)
    : severity === 2 ? ([TriangleAlert, tone.warn, "Watch"] as const)
    : ([CircleAlert, tone.muted, "Low"] as const)
  return (
    <Badge variant="outline" data-status className={cls}>
      <Icon aria-hidden /> {label}
    </Badge>
  )
}

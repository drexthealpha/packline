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
  ThumbsDown,
  TriangleAlert,
} from "lucide-react"

import { Badge } from "@/components/ui/badge"
import type { AlertState, Lot, Standing } from "@/lib/api"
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
    Poor: [ThumbsDown, tone.bad],
    Average: [TriangleAlert, tone.warn],
    Excellent: [BadgeCheck, tone.ok],
  } as const
  if (!standing) return <Badge variant="outline">No deliveries</Badge>
  const [Icon, cls] = map[standing]
  return (
    <Badge variant="outline" className={cls}>
      <Icon aria-hidden /> {standing}
    </Badge>
  )
}

export function onTimeTone(p: number | null) {
  return p == null ? "" : p < 80 ? "text-destructive" : p < 90 ? "text-warning" : "text-success"
}

export function LotStateBadge({ state, reason }: { state: Lot["state"]; reason?: string }) {
  const map = {
    good: [CircleCheck, tone.ok, "Can ship"],
    alert: [Hourglass, tone.warn, "Pack first"],
    remove: [ShieldAlert, tone.bad, "Cannot ship"],
    expired: [OctagonX, tone.bad, "Expired"],
    empty: [CircleOff, tone.muted, "No stock"],
  } as const
  const [Icon, cls, label] = map[state]
  return (
    <Badge variant="outline" className={cls}>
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
    <Badge variant="outline" className={cn(cls, className)}>
      <Icon aria-hidden /> {label}
    </Badge>
  )
}

export function SeverityBadge({ severity }: { severity: number }) {
  const [Icon, cls, label] =
    severity <= 1 ? ([OctagonX, tone.bad, "High"] as const)
    : severity === 2 ? ([TriangleAlert, tone.warn, "Medium"] as const)
    : ([CircleAlert, tone.muted, "Low"] as const)
  return (
    <Badge variant="outline" className={cls}>
      <Icon aria-hidden /> {label}
    </Badge>
  )
}

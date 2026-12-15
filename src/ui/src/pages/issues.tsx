import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { BarChart3, CalendarCheck, Check, CloudFog, Droplets, Hourglass, Inbox, ListFilter, PhoneCall, ShieldCheck, TriangleAlert, Undo2 } from "lucide-react"
import { Link } from "react-router"
import { toast } from "sonner"

import { SeverityBadge } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Spinner } from "@/components/ui/spinner"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { closeIssue, offline, reopenIssue, useApi, useAsOf, useBoard, type Board, type Issue } from "@/lib/api"
import { TODAY, count, day, logged, money0, recordId, spellPlace } from "@/lib/format"

const KINDS: Record<Issue["kind"], { label: string; icon: typeof Droplets }> = {
  doFirst: { label: "Plan task", icon: CalendarCheck },
  damp: { label: "Damp air", icon: Droplets },
  outdoor: { label: "Outdoor humidity", icon: CloudFog },
  packFirst: { label: "Pack first", icon: Hourglass },
  call: { label: "Call", icon: PhoneCall },
  kpi: { label: "Too late for stores", icon: BarChart3 },
  upload: { label: "Weather upload", icon: TriangleAlert },
}

/** A row of the table: one issue, or the lot issues of one kind expiring in the same week. */
type Row = Issue & { lots?: Issue[]; units?: number; value?: number | null; week?: string }

const daysTo = (iso: string, asof: string) => Math.round((Date.parse(iso.slice(0, 10)) - Date.parse(asof)) / 86400000)

/** SCO's KPI raises one issue per lot that can no longer go to stores (and Packline one per
 * lot to pack first): dozens of rows. They are shown as one row per kind and expiry week,
 * with units, value at cost (units x the part's unit cost from the PO lines) and the lots in
 * the order to act on them: soonest expiry first, then the larger value. */
function groupLots(issues: Issue[], b: Board | undefined): Row[] {
  if (!b) return issues
  const cost = b.expiring.unitCosts ?? {}
  const names = Object.fromEntries(b.nextLots.map((p) => [p.productId, p.name]))
  const value = (i: Issue) => (i.productId && cost[i.productId] != null ? (i.quantity ?? 0) * cost[i.productId] : null)
  const out: Row[] = []
  const groups = new Map<string, Issue[]>()
  for (const i of issues) {
    if ((i.kind === "kpi" || i.kind === "packFirst") && i.expirationDate) {
      const n = Math.max(0, Math.floor((daysTo(i.expirationDate, TODAY) - 1) / 7))
      const key = `${i.kind}:${7 * n + 1}-${7 * n + 7}`
      if (!groups.has(key)) groups.set(key, [])
      groups.get(key)!.push(i)
    } else out.push(i)
  }
  // Soonest expiry first (1-7 days, then 8-14, ...): the table keeps this order within a severity.
  const start = (key: string) => Number(key.split(":")[1].split("-")[0])
  for (const [key, list] of [...groups].sort(([a], [c]) => start(a) - start(c))) {
    const [kind, week] = key.split(":") as [Issue["kind"], string]
    list.sort((a, c) => (a.expirationDate! < c.expirationDate! ? -1 : a.expirationDate! > c.expirationDate! ? 1 : (value(c) ?? 0) - (value(a) ?? 0)))
    const units = list.reduce((t, i) => t + (i.quantity ?? 0), 0)
    const total = list.every((i) => value(i) == null) ? null : list.reduce((t, i) => t + (value(i) ?? 0), 0)
    const open = list.filter((i) => i.status !== "closed")
    const what = kind === "kpi" ? "to mark down" : "to pack first"
    // The days its lots really have left (pack first stops at 30), not the whole 7-day bucket.
    const left = list.map((i) => daysTo(i.expirationDate!, TODAY))
    const [lo, hi] = [Math.max(Math.min(...left), Number(week.split("-")[0])), Math.min(Math.max(...left), Number(week.split("-")[1]))]
    const span = lo === hi ? `${lo}` : `${lo}-${hi}`
    out.push({
      ...list[0],
      uid: `group:${key}`,
      kind,
      severity: Math.min(...list.map((i) => i.severity)),
      status: open.length ? "open" : "closed",
      description: `${count(list.length, "lot")} ${what}, ${span} days left: ${units.toLocaleString("en-US")} units${total != null ? `, ${money0(total)} at cost` : ""}${kind === "kpi" ? "; they can't reach stores in time but can still sell" : ""}.`,
      objectType: "Week",
      objectId: `${span} days`,
      nextStep: kind === "kpi" ? "Mark them down in the order below; SCO closes each one by itself once its lot is gone or expired." : "Pick these lots first, in the order below.",
      note: "",
      // Each as the floor finds it: item, units, expiry (no lot numbers in the data; the SCO record is on Lots).
      lots: list.map((i) => ({ ...i, description: `${names[i.productId ?? ""] ?? i.productId}: ${(i.quantity ?? 0).toLocaleString("en-US")} units${value(i) != null ? `, ${money0(value(i)!)}` : ""}, expires ${day(i.expirationDate)}` })),
      units,
      value: total,
      week,
    })
  }
  return out
}

/** The labels a "Do first" issue's description starts with ("Late store orders: ..."). */
const LABELS = ["Short on the shelf", "Overdue shipments", "Supplier", "Pull expired stock", "Expiring soon", "Late store orders", "Weather"]

/** A row's short title: the description's first clause, without its label or a closing
 * figure in brackets ("Pull 5,091 expired units in 8 lots off the shelf"). The whole
 * description is under the row's Details. */
function issueTitle(desc: string): string {
  let t = desc
  for (const l of LABELS) if (t.startsWith(`${l}: `)) t = t.slice(l.length + 2)
  t = t.split(/: |; |\.\s+(?=[A-Z])/)[0].replace(/ \([^)]*\d[^)]*\)\.?$/, "").replace(/\.$/, "")
  // Still long: up to its last ", " or " with " within the first 12 words.
  const words = t.split(" ")
  if (words.length > 12) {
    const head = words.slice(0, 12).join(" ")
    const cut = Math.max(head.lastIndexOf(", "), head.lastIndexOf(" with "))
    if (cut > 0) t = head.slice(0, cut)
  }
  return t
}

/** A record id that may wrap only at its hyphens ("CANDY" / "-2026120910"), never inside a
 * part: a hyphen before a digit is no break point by itself, so each gets a <wbr>. */
function IdBreaks({ id }: { id: string }) {
  return (
    <>
      {id.split("-").map((p, i) => (
        <React.Fragment key={i}>
          {i > 0 && <wbr />}
          {i > 0 ? `-${p}` : p}
        </React.Fragment>
      ))}
    </>
  )
}

/** Close or open one issue in SCO, from this page. */
function IssueAction({ issue, onChange }: { issue: Row; onChange: () => void }) {
  const [busy, setBusy] = React.useState(false)
  const closed = issue.status === "closed"
  // Undo opens again, through SCO's API, exactly the issues this click closed.
  const undo = async (uids: string[]) => {
    try {
      for (const uid of uids) await reopenIssue(uid)
      toast.success(`Opened again in SCO: ${count(uids.length, "issue")}`)
    } catch (e) {
      toast.error("SCO did not take the change", { description: (e as Error).message })
    }
    onChange()
  }
  const go = async () => {
    setBusy(true)
    const done: string[] = []
    const undoAction = () => ({ label: "Undo", onClick: () => void undo([...done]) })
    try {
      // A grouped row changes every lot issue in it.
      const uids = issue.lots ? issue.lots.filter((i) => (i.status === "closed") === closed).map((i) => i.uid) : [issue.uid]
      for (const uid of uids) {
        await (closed ? reopenIssue(uid) : closeIssue(uid, "Closed on the Issues page."))
        done.push(uid)
      }
      if (closed) toast.success("Opened again in SCO")
      else toast.success(`Closed in SCO: ${count(done.length, "issue")}`, { action: undoAction(), duration: 10000 })
      onChange()
    } catch (e) {
      toast.error("SCO did not take the change", { description: (e as Error).message, ...(!closed && done.length ? { action: undoAction() } : {}) })
      if (done.length) onChange()
    } finally {
      setBusy(false)
    }
  }
  return (
    <Button size="sm" variant="outline" className="m-1" disabled={busy} onClick={(e) => (e.stopPropagation(), void go())} aria-label={`${closed ? "Open again" : "Close"}: ${issue.description}`}>
      {busy ? <Spinner /> : closed ? <Undo2 aria-hidden /> : <Check aria-hidden />} <span>{closed ? "Open again" : issue.lots ? `Close ${issue.lots.filter((i) => i.status !== "closed").length}` : "Close"}</span>
    </Button>
  )
}

function IssueTable({ issues, onChange, readOnly, kind, setKind }: { issues: Row[]; onChange: () => void; readOnly: boolean; kind: string; setKind: (k: string) => void }) {
  const columns = React.useMemo<ColumnDef<Row, unknown>[]>(
    () => [
      { accessorKey: "severity", meta: { label: "Severity" }, header: ({ column }) => <SortHeader column={column} title="Severity" />, cell: ({ getValue }) => <SeverityBadge severity={getValue() as number} /> },
      {
        accessorKey: "kind",
        meta: { label: "Kind" },
        header: "Kind",
        filterFn: "equalsString",
        cell: ({ getValue }) => {
          const k = KINDS[getValue() as Issue["kind"]] ?? KINDS.doFirst
          return (
            <Badge variant="outline" className="whitespace-normal">
              <k.icon aria-hidden /> {k.label}
            </Badge>
          )
        },
      },
      {
        accessorKey: "status",
        meta: { label: "Status in SCO" },
        header: "Status in SCO",
        filterFn: "equalsString",
        cell: ({ row }) =>
          row.original.status === "closed" ? (
            <Badge variant="secondary" data-status className="whitespace-normal">
              <Check aria-hidden /> Closed {logged(row.original.closed)}
            </Badge>
          ) : (
            <Badge variant="outline" data-status className="border-warning/40 bg-warning/15 text-warning whitespace-normal">
              <TriangleAlert aria-hidden /> {row.original.lots ? `${row.original.lots.filter((i) => i.status !== "closed").length} of ${count(row.original.lots.length, "lot")} open` : "Open"}
            </Badge>
          ),
      },
      {
        accessorKey: "description",
        meta: { label: "Issue", className: "whitespace-normal sm:min-w-64" },
        enableHiding: false,
        header: "Issue",
        cell: ({ row }) => (
          <div className="grid gap-2 pb-1">
            <span className="font-medium" data-issue-title>{issueTitle(row.original.description)}</span>
            {/* The whole description, who acts and SCO's note: one press away. */}
            <details className="group" data-issue-details>
              <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Details</summary>
              <div className="text-muted-foreground grid gap-1">
                <span>{row.original.description}</span>
                {row.original.owner && (
                  <span>
                    <span className="text-foreground font-medium">{row.original.owner}:</span> {row.original.nextStep}
                  </span>
                )}
                {row.original.note && <span>Note: {row.original.note}</span>}
              </div>
            </details>
            {row.original.workflow && row.original.workflow.options.length > 0 && (
              <details className="group" data-workflow={row.original.workflow.process}>
                <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">
                  {count(row.original.workflow.options.length, "way", "ways")} to respond
                </summary>
                <div className="text-muted-foreground grid gap-1">
                  {row.original.workflow.rootCause && <span>Why: {row.original.workflow.rootCause}</span>}
                  {row.original.workflow.impact && <span>Risk: {row.original.workflow.impact}</span>}
                  <ol className="grid list-decimal gap-1 pl-6">
                    {row.original.workflow.options.map((o) => (
                      <li key={o.n}>
                        <span className="text-foreground font-medium">{o.name}</span>
                        {o.recommended ? " (recommended)" : ""}: {o.description}
                      </li>
                    ))}
                  </ol>
                </div>
              </details>
            )}
            {row.original.lots && (
              <details className="group">
                <summary className="inline-flex min-h-12 cursor-pointer items-center font-medium underline underline-offset-4">
                  {row.original.kind === "kpi" ? "Mark down in this order" : "Pick in this order"}: {count(row.original.lots.length, "lot")}
                </summary>
                <ol className="grid list-decimal gap-1 pl-6">
                  {row.original.lots.map((i) => (
                    <li key={i.uid} className={i.status === "closed" ? "text-muted-foreground line-through" : undefined}>
                      {i.description}
                    </li>
                  ))}
                </ol>
              </details>
            )}
          </div>
        ),
      },
      {
        accessorKey: "objectId",
        meta: { label: "About", className: "whitespace-normal" },
        header: "About",
        cell: ({ row }) =>
          row.original.lots ? (
            <span>{row.original.objectId}</span>
          ) : row.original.kind === "packFirst" || row.original.kind === "kpi" ? (
            <details>
              <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Details</summary>
              <span className="font-mono">{recordId(row.original.objectId)}</span>
            </details>
          ) : row.original.objectType === "Supplier" ? (
            <Link to={`/suppliers/${row.original.objectId}`} className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ) : row.original.objectType === "Product" ? (
            <Link to={`/lots/${row.original.objectId}`} className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ) : spellPlace(row.original.objectId) ? (
            // A damp spell: its zone and start hour; SCO's record id under Details.
            <div className="grid justify-items-start gap-2">
              <Link to="/weather" className="inline-flex min-h-12 items-center underline underline-offset-4">
                {spellPlace(row.original.objectId)}
              </Link>
              <details>
                <summary className="inline-flex min-h-12 cursor-pointer items-center underline underline-offset-4">Details</summary>
                <span className="font-mono">
                  SCO record <IdBreaks id={row.original.objectId} />
                </span>
              </details>
            </div>
          ) : (
            <Link to={row.original.kind === "damp" || row.original.kind === "outdoor" || row.original.kind === "upload" ? "/weather" : "/"} className="inline-block min-h-12 py-3 [overflow-wrap:normal] underline underline-offset-4">
              {/* The warehouse by a word, not its SCO code (LOC-...): Sam knows one warehouse. */}
              {row.original.objectType === "Location" ? "The warehouse" : <IdBreaks id={row.original.objectId} />}
            </Link>
          ),
      },
      {
        id: "action",
        enableHiding: false,
        header: () => <span className="sr-only">Action</span>,
        cell: ({ row }) => (readOnly ? null : <IssueAction issue={row.original} onChange={onChange} />),
      },
    ],
    [onChange, readOnly],
  )
  const n = (k: string) => issues.filter((i) => i.kind === k).length
  return (
    <DataTable
      caption="Issues Packline raised"
      columns={columns}
      data={issues}
      searchColumns={["description", "objectId"]}
      searchPlaceholder="Find in the issues"
      primarySearch
      initialSorting={[{ id: "severity", desc: false }]}
      columnFilters={kind === "all" ? [] : kind === "open" ? [{ id: "status", value: "open" }] : [{ id: "kind", value: kind }]}
      pageSize={10}
      toolbar={
        <Select value={kind} onValueChange={setKind}>
          <SelectTrigger className="min-w-56" aria-label="Show issues of one kind">
            <ListFilter className="text-muted-foreground" aria-hidden />
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">All</SelectItem>
            <SelectItem value="open">Open ({issues.filter((i) => i.status !== "closed").length})</SelectItem>
            {(Object.keys(KINDS) as Issue["kind"][]).map((k) =>
              n(k) ? (
                <SelectItem key={k} value={k}>
                  {KINDS[k].label} ({n(k)})
                </SelectItem>
              ) : null,
            )}
          </SelectContent>
        </Select>
      }
    />
  )
}

export default function IssuesPage() {
  const res = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const board = useBoard()
  const preview = useAsOf()
  const all = React.useMemo(() => res.data?.issues ?? [], [res.data])
  const rows = React.useMemo(() => groupLots(all, board.data), [all, board.data])
  // For a Monday glance: this week's lots (1-7 days) and every other issue first; the later
  // expiry weeks are folded behind one button, so all of them stay one press away.
  const [later, setLater] = React.useState(false)
  // Opens on the open issues, most urgent first; every issue, closed ones too, is one press away.
  const [kind, setKind] = React.useState("open")
  const openN = all.filter((i) => i.status !== "closed").length
  const folded = rows.filter((r) => r.week && r.week !== "1-7")
  const shown = later ? rows : rows.filter((r) => !folded.includes(r))
  const foldedIssues = folded.reduce((t, r) => t + (r.lots?.length ?? 1), 0)
  const reload = res.reload
  const reloadBoard = board.reload
  const changed = React.useCallback(() => {
    reload()
    reloadBoard()
  }, [reload, reloadBoard])
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={TriangleAlert} title="Issues" description={`Today's SCO issues (${day(TODAY).slice(4)}), and who acts.`} />
      {offline && (
        <EmptyState icon={Inbox} title="Issues live in SCO">
          This offline file has no SCO behind it. Open Packline on the running stack to see them.
        </EmptyState>
      )}
      {res.error && <ErrorState error={res.error} onRetry={res.reload} title="Could not load the issues" />}
      {!offline && !res.data && !res.error && <Loading what="the issues" tiles={0} cards={1} />}
      {res.data && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ListFilter className="size-5" aria-hidden /> <span data-user-content>{openN}</span> open {openN === 1 ? "issue" : "issues"}, most urgent first
            </CardTitle>
            <CardDescription className="flex flex-wrap items-center gap-x-2">
              <span data-lot-why>
                SCO raises one per lot (<span data-user-content>{all.filter((i) => i.kind === "kpi" || i.kind === "packFirst").length}</span>)
                <span className="max-sm:hidden">, grouped here by expiry week</span>.
              </span>
              {kind === "open" ? (
                <Button variant="link" className="min-h-12 px-0" onClick={() => setKind("all")} data-show-all>
                  Show all {res.data.count}, closed too
                </Button>
              ) : (
                <Button variant="link" className="min-h-12 px-0" onClick={() => setKind("open")} data-show-open>
                  Show the open ones only
                </Button>
              )}
            </CardDescription>
          </CardHeader>
          <CardContent className="grid gap-3">
            {all.length === 0 ? <EmptyState icon={ShieldCheck} title="No issue raised yet" /> : <IssueTable issues={shown} onChange={changed} readOnly={offline || !!preview} kind={kind} setKind={setKind} />}
            {folded.length > 0 && (
              <div>
                <Button variant="outline" size="sm" onClick={() => setLater((v) => !v)} aria-expanded={later} data-later-weeks>
                  {later ? "Fold the later expiry weeks" : `Show the later expiry weeks: ${count(folded.length, "row")}, ${count(foldedIssues, "issue")}`}
                </Button>
              </div>
            )}
          </CardContent>
        </Card>
      )}
    </div>
  )
}

import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { BarChart3, CalendarCheck, Check, Droplets, Hourglass, Inbox, ListFilter, PhoneCall, ShieldCheck, TriangleAlert, Undo2 } from "lucide-react"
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
import { closeIssue, offline, reopenIssue, useApi, useBoard, type Issue } from "@/lib/api"
import { count, when } from "@/lib/format"

const KINDS: Record<Issue["kind"], { label: string; icon: typeof Droplets }> = {
  doFirst: { label: "Do first", icon: CalendarCheck },
  damp: { label: "Damp air", icon: Droplets },
  packFirst: { label: "Pack first", icon: Hourglass },
  call: { label: "Call", icon: PhoneCall },
  kpi: { label: "Raised by SCO's KPI", icon: BarChart3 },
}

/** Close or open one issue in SCO, from this page. */
function IssueAction({ issue, onChange }: { issue: Issue; onChange: () => void }) {
  const [busy, setBusy] = React.useState(false)
  const closed = issue.status === "closed"
  const go = async () => {
    setBusy(true)
    try {
      await (closed ? reopenIssue(issue.uid) : closeIssue(issue.uid, "Closed on the Issues page."))
      toast.success(closed ? "Opened again in SCO" : "Closed in SCO")
      onChange()
    } catch (e) {
      toast.error("SCO did not take the change", { description: (e as Error).message })
    } finally {
      setBusy(false)
    }
  }
  return (
    <Button size="sm" variant="outline" className="m-1" disabled={busy} onClick={(e) => (e.stopPropagation(), void go())} aria-label={`${closed ? "Open again" : "Close"}: ${issue.description}`}>
      {busy ? <Spinner /> : closed ? <Undo2 aria-hidden /> : <Check aria-hidden />} <span>{closed ? "Open again" : "Close"}</span>
    </Button>
  )
}

function IssueTable({ issues, onChange }: { issues: Issue[]; onChange: () => void }) {
  const [kind, setKind] = React.useState("all")
  const columns = React.useMemo<ColumnDef<Issue, unknown>[]>(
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
            <Badge variant="outline">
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
            <Badge variant="secondary" data-status>
              <Check aria-hidden /> Closed {when(row.original.closed)}
            </Badge>
          ) : (
            <Badge variant="outline" data-status className="border-warning/40 bg-warning/15 text-warning">
              <TriangleAlert aria-hidden /> Open
            </Badge>
          ),
      },
      {
        accessorKey: "description",
        meta: { label: "Issue", className: "whitespace-normal min-w-64" },
        enableHiding: false,
        header: "Issue",
        cell: ({ row }) => (
          <div className="grid gap-1">
            <span>{row.original.description}</span>
            {row.original.owner && (
              <span className="text-muted-foreground">
                <span className="text-foreground font-medium">{row.original.owner}:</span> {row.original.nextStep}
              </span>
            )}
            {row.original.note && <span className="text-muted-foreground">Note: {row.original.note}</span>}
          </div>
        ),
      },
      {
        accessorKey: "objectId",
        meta: { label: "About" },
        header: "About",
        cell: ({ row }) =>
          row.original.kind === "packFirst" || row.original.kind === "kpi" ? (
            <span className="font-mono">lot {row.original.objectId.slice(0, 8)}</span>
          ) : row.original.objectType === "Supplier" ? (
            <Link to={`/suppliers/${row.original.objectId}`} className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ) : row.original.objectType === "Product" ? (
            <Link to={`/lots/${row.original.objectId}`} className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ) : (
            <Link to={row.original.kind === "damp" ? "/weather" : "/"} className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ),
      },
      {
        id: "action",
        enableHiding: false,
        header: () => <span className="sr-only">Action</span>,
        cell: ({ row }) => (offline ? null : <IssueAction issue={row.original} onChange={onChange} />),
      },
    ],
    [onChange],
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
            <SelectItem value="all">All ({issues.length})</SelectItem>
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
  const all = res.data?.issues ?? []
  const reload = res.reload
  const reloadBoard = board.reload
  const changed = React.useCallback(() => {
    reload()
    reloadBoard()
  }, [reload, reloadBoard])
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={TriangleAlert} title="Issues" description="What Packline raised in SCO, and who acts." />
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
              <ListFilter className="size-5" aria-hidden /> {count(res.data.count, "issue")}
            </CardTitle>
            <CardDescription>
              {count(all.filter((i) => i.status !== "closed").length, "open issue")}. Close one here to close it in SCO. "Raised by SCO's KPI": SCO's own KPI engine raises one per lot that can no longer go to stores and closes it when the lot is gone.
            </CardDescription>
          </CardHeader>
          <CardContent>{all.length === 0 ? <EmptyState icon={ShieldCheck} title="No issue raised yet" /> : <IssueTable issues={all} onChange={changed} />}</CardContent>
        </Card>
      )}
    </div>
  )
}

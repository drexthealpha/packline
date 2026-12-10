import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { Droplets, Hourglass, Inbox, ListFilter, ShieldCheck, TriangleAlert } from "lucide-react"
import { Link } from "react-router"

import { SeverityBadge } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, Loading } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { offline, useApi, type Issue } from "@/lib/api"
import { count } from "@/lib/format"

function IssueTable({ issues }: { issues: Issue[] }) {
  const [kind, setKind] = React.useState("all")
  const columns = React.useMemo<ColumnDef<Issue, unknown>[]>(
    () => [
      { accessorKey: "severity", meta: { label: "Severity" }, header: ({ column }) => <SortHeader column={column} title="Severity" />, cell: ({ getValue }) => <SeverityBadge severity={getValue() as number} /> },
      {
        accessorKey: "kind",
        meta: { label: "Kind" },
        header: "Kind",
        filterFn: "equalsString",
        cell: ({ getValue }) =>
          getValue() === "damp" ? (
            <Badge variant="outline">
              <Droplets aria-hidden /> Damp air
            </Badge>
          ) : (
            <Badge variant="outline">
              <Hourglass aria-hidden /> Pack first
            </Badge>
          ),
      },
      { accessorKey: "description", meta: { label: "Issue", className: "whitespace-normal min-w-64" }, enableHiding: false, header: "Issue" },
      {
        accessorKey: "objectId",
        meta: { label: "About" },
        header: "About",
        cell: ({ row }) =>
          row.original.kind === "packFirst" ? (
            <span className="font-mono">lot {row.original.objectId.slice(0, 8)}</span>
          ) : (
            <Link to="/weather" className="inline-flex min-h-12 items-center underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ),
      },
    ],
    [],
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
      columnFilters={kind === "all" ? [] : [{ id: "kind", value: kind }]}
      pageSize={10}
      toolbar={
        <Select value={kind} onValueChange={setKind}>
          <SelectTrigger className="min-w-56" aria-label="Show issues of one kind">
            <ListFilter className="text-muted-foreground" aria-hidden />
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="all">All kinds ({issues.length})</SelectItem>
            <SelectItem value="damp">Damp air ({n("damp")})</SelectItem>
            <SelectItem value="packFirst">Pack first ({n("packFirst")})</SelectItem>
          </SelectContent>
        </Select>
      }
    />
  )
}

export default function IssuesPage() {
  const res = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const all = res.data?.issues ?? []
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={TriangleAlert} title="Issues" description="What Packline raised in SCO." />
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
            <CardDescription>One per damp spell, one per lot to pack first.</CardDescription>
          </CardHeader>
          <CardContent>{all.length === 0 ? <EmptyState icon={ShieldCheck} title="No issue raised yet" /> : <IssueTable issues={all} />}</CardContent>
        </Card>
      )}
    </div>
  )
}

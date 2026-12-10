import * as React from "react"
import type { ColumnDef } from "@tanstack/react-table"
import { Droplets, Hourglass, Inbox, ListFilter, ShieldCheck, TriangleAlert } from "lucide-react"
import { Link } from "react-router"

import { SeverityBadge } from "@/components/badges"
import { DataTable, SortHeader } from "@/components/data-table"
import { PageHeader } from "@/components/page-header"
import { EmptyState, ErrorState, PageSkeleton } from "@/components/states"
import { Badge } from "@/components/ui/badge"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { offline, useApi, type Issue } from "@/lib/api"

function IssueTable({ issues }: { issues: Issue[] }) {
  const columns = React.useMemo<ColumnDef<Issue, unknown>[]>(
    () => [
      { accessorKey: "severity", meta: { label: "Severity" }, header: ({ column }) => <SortHeader column={column} title="Severity" />, cell: ({ getValue }) => <SeverityBadge severity={getValue() as number} /> },
      {
        accessorKey: "kind",
        meta: { label: "Kind" },
        header: "Kind",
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
            <span className="font-mono">{row.original.objectId.slice(0, 8)}</span>
          ) : (
            <Link to="/weather" className="underline underline-offset-4">
              {row.original.objectId}
            </Link>
          ),
      },
    ],
    [],
  )
  if (issues.length === 0) return <EmptyState icon={ShieldCheck} title="No issue of this kind" />
  return (
    <DataTable
      caption="Issues Packline raised"
      columns={columns}
      data={issues}
      searchColumns={["description", "objectId"]}
      searchPlaceholder="Find in the issues"
      initialSorting={[{ id: "severity", desc: false }]}
      pageSize={10}
    />
  )
}

export default function IssuesPage() {
  const res = useApi<{ count: number; issues: Issue[] }>(offline ? null : "issues")
  const all = res.data?.issues ?? []
  const damp = all.filter((i) => i.kind === "damp")
  const pack = all.filter((i) => i.kind === "packFirst")
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={TriangleAlert} title="Issues" description="What Packline raised in SCO's issue list: one per damp spell, one per lot that reached its pack-first date." />
      {offline && (
        <EmptyState icon={Inbox} title="Issues live in SCO">
          This offline file has no SCO behind it. Open Packline on the running stack to see them.
        </EmptyState>
      )}
      {res.error && <ErrorState error={res.error} onRetry={res.reload} title="Could not load the issues" />}
      {!offline && !res.data && !res.error && <PageSkeleton tiles={0} cards={1} />}
      {res.data && (
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ListFilter className="size-5" aria-hidden /> {res.data.count} issue(s)
            </CardTitle>
            <CardDescription>Each is raised once; running the check again does not repeat it.</CardDescription>
          </CardHeader>
          <CardContent>
            <Tabs defaultValue="all" className="gap-4">
              <TabsList className="max-w-full">
                <TabsTrigger value="all">
                  <Inbox aria-hidden /> All <Badge variant="secondary">{all.length}</Badge>
                </TabsTrigger>
                <TabsTrigger value="damp">
                  <Droplets aria-hidden /> <span className="max-sm:sr-only">Damp air</span> <Badge variant="secondary">{damp.length}</Badge>
                </TabsTrigger>
                <TabsTrigger value="pack">
                  <Hourglass aria-hidden /> <span className="max-sm:sr-only">Pack first</span> <Badge variant="secondary">{pack.length}</Badge>
                </TabsTrigger>
              </TabsList>
              <TabsContent value="all">
                <IssueTable issues={all} />
              </TabsContent>
              <TabsContent value="damp">
                <IssueTable issues={damp} />
              </TabsContent>
              <TabsContent value="pack">
                <IssueTable issues={pack} />
              </TabsContent>
            </Tabs>
          </CardContent>
        </Card>
      )}
    </div>
  )
}

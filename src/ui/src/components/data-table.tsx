import * as React from "react"
import {
  flexRender,
  getCoreRowModel,
  getFilteredRowModel,
  getPaginationRowModel,
  getSortedRowModel,
  useReactTable,
  type Column,
  type ColumnDef,
  type ColumnFiltersState,
  type SortingState,
  type VisibilityState,
} from "@tanstack/react-table"
import { ArrowDown, ArrowUp, ArrowUpDown, ChevronLeft, ChevronRight, Columns3, Search, SearchX } from "lucide-react"

import { Button } from "@/components/ui/button"
import {
  DropdownMenu,
  DropdownMenuCheckboxItem,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu"
import { Input } from "@/components/ui/input"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { cn } from "@/lib/utils"

/** Column header that sorts on click and says which way. */
export function SortHeader<T>({ column, title, align }: { column: Column<T, unknown>; title: string; align?: "right" }) {
  const dir = column.getIsSorted()
  const Icon = dir === "asc" ? ArrowUp : dir === "desc" ? ArrowDown : ArrowUpDown
  return (
    <Button
      variant="ghost"
      size="sm"
      className={cn("-mx-2 px-2", align === "right" && "ml-auto flex")}
      onClick={() => column.toggleSorting(dir === "asc")}
      aria-label={`Sort by ${title}`}
    >
      {title}
      <Icon className={cn(!dir && "text-muted-foreground/60")} aria-hidden />
    </Button>
  )
}

const NO_FILTERS: ColumnFiltersState = []

type Props<T> = {
  columns: ColumnDef<T, unknown>[]
  data: T[]
  /** Free-text search over these column ids. */
  searchColumns?: string[]
  searchPlaceholder?: string
  initialSorting?: SortingState
  /** Columns hidden until chosen in the Columns menu (they stay in the details elsewhere). */
  initialHidden?: string[]
  pageSize?: number
  toolbar?: React.ReactNode
  columnFilters?: ColumnFiltersState
  onRowClick?: (row: T) => void
  rowLabel?: (row: T) => string
  emptyText?: string
  caption: string
  /** The search box is the screen's main action (UX law U5 R9). */
  primarySearch?: boolean
  /** A heading row above each run of rows in one group (the order says why), while no column
   * header sorts the table another way. */
  groupOf?: (row: T) => string | undefined
  /** Rows become cards whenever the table's box is narrower than the table needs, not only on
   * a phone (index.css, table[data-stack="box"]). */
  stackInBox?: boolean
}

export function DataTable<T>({
  columns,
  data,
  searchColumns,
  searchPlaceholder = "Search",
  initialSorting = [],
  initialHidden,
  pageSize = 0,
  toolbar,
  columnFilters = NO_FILTERS,
  onRowClick,
  rowLabel,
  emptyText = "Nothing matches.",
  caption,
  primarySearch,
  groupOf,
  stackInBox,
}: Props<T>) {
  // Callers pass filters as a new array on every render. Held by value here: a new
  // identity each render made the table reset its page on every render, and pressing Back
  // between two items hung the tab in that loop.
  const filterKey = JSON.stringify(columnFilters)
  const filters = React.useMemo<ColumnFiltersState>(() => JSON.parse(filterKey), [filterKey])
  const [sorting, setSorting] = React.useState<SortingState>(initialSorting)
  const [globalFilter, setGlobalFilter] = React.useState("")
  const [visibility, setVisibility] = React.useState<VisibilityState>(() => Object.fromEntries((initialHidden ?? []).map((c) => [c, false])))
  const table = useReactTable({
    data,
    columns,
    state: { sorting, globalFilter, columnVisibility: visibility, columnFilters: filters },
    onSortingChange: setSorting,
    onGlobalFilterChange: setGlobalFilter,
    onColumnVisibilityChange: setVisibility,
    globalFilterFn: (row, _id, value: string) => {
      const q = value.toLowerCase()
      return (searchColumns ?? []).some((c) => String(row.getValue(c) ?? "").toLowerCase().includes(q))
    },
    getCoreRowModel: getCoreRowModel(),
    getSortedRowModel: getSortedRowModel(),
    getFilteredRowModel: getFilteredRowModel(),
    ...(pageSize ? { getPaginationRowModel: getPaginationRowModel(), initialState: { pagination: { pageSize } } } : {}),
  })
  const rows = table.getRowModel().rows
  const total = table.getFilteredRowModel().rows.length

  return (
    <div className="grid min-w-0 gap-3">
      <div className="flex flex-wrap items-center gap-2">
        {searchColumns && (
          <div className="relative min-w-0 flex-1 basis-48">
            <Search className="text-muted-foreground pointer-events-none absolute top-1/2 left-3 size-5 -translate-y-1/2" aria-hidden />
            <Input
              value={globalFilter}
              onChange={(e) => setGlobalFilter(e.target.value)}
              placeholder={searchPlaceholder}
              aria-label={searchPlaceholder}
              data-primary={primarySearch || undefined}
              className="pl-10"
            />
          </div>
        )}
        {toolbar}
        <DropdownMenu>
          <DropdownMenuTrigger asChild>
            {/* A phone shows each row's fields stacked: the chooser is for wide screens. */}
            <Button variant="outline" aria-label="Choose columns" className="max-sm:hidden">
              <Columns3 aria-hidden /> Columns
            </Button>
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end">
            <DropdownMenuLabel>Show columns</DropdownMenuLabel>
            <DropdownMenuSeparator />
            {table
              .getAllLeafColumns()
              .filter((c) => c.getCanHide())
              .map((c) => (
                <DropdownMenuCheckboxItem
                  key={c.id}
                  checked={c.getIsVisible()}
                  onCheckedChange={(v) => c.toggleVisibility(!!v)}
                  onSelect={(e) => e.preventDefault()}
                >
                  {(c.columnDef.meta as { label?: string } | undefined)?.label ?? c.id}
                </DropdownMenuCheckboxItem>
              ))}
          </DropdownMenuContent>
        </DropdownMenu>
      </div>
      <div className="min-w-0 overflow-x-auto rounded-md border max-sm:px-2" data-user-content>
        <Table aria-label={caption} {...(stackInBox ? { "data-stack": "box" } : {})}>
          <TableHeader>
            {table.getHeaderGroups().map((hg) => (
              <TableRow key={hg.id}>
                {hg.headers.map((h) => (
                  <TableHead key={h.id} className={(h.column.columnDef.meta as { className?: string } | undefined)?.className}>
                    {h.isPlaceholder ? null : flexRender(h.column.columnDef.header, h.getContext())}
                  </TableHead>
                ))}
              </TableRow>
            ))}
          </TableHeader>
          <TableBody>
            {rows.length ? (
              rows.map((row, i) => (
                <React.Fragment key={row.id}>
                {groupOf && !sorting.length && groupOf(row.original) && groupOf(row.original) !== (i ? groupOf(rows[i - 1].original) : undefined) && (
                  <TableRow data-group-row className="bg-muted/50 hover:bg-muted/50">
                    <TableCell colSpan={table.getVisibleLeafColumns().length} data-label="" className="font-medium whitespace-normal">
                      {groupOf(row.original)}
                    </TableCell>
                  </TableRow>
                )}
                <TableRow
                  className={cn(onRowClick && "cursor-pointer")}
                  onClick={onRowClick ? () => onRowClick(row.original) : undefined}
                  onKeyDown={
                    onRowClick
                      ? (e) => {
                          if (e.key === "Enter" && e.target === e.currentTarget) onRowClick(row.original)
                        }
                      : undefined
                  }
                  tabIndex={onRowClick ? 0 : undefined}
                  aria-label={rowLabel?.(row.original)}
                >
                  {row.getVisibleCells().map((cell) => (
                    <TableCell key={cell.id} className={(cell.column.columnDef.meta as { className?: string } | undefined)?.className}>
                      {flexRender(cell.column.columnDef.cell, cell.getContext())}
                    </TableCell>
                  ))}
                </TableRow>
                </React.Fragment>
              ))
            ) : (
              <TableRow>
                <TableCell colSpan={table.getVisibleLeafColumns().length} className="h-24" data-label="">
                  <span className="text-muted-foreground flex items-center justify-center gap-2">
                    <SearchX className="size-5" aria-hidden /> {emptyText}
                  </span>
                </TableCell>
              </TableRow>
            )}
          </TableBody>
        </Table>
      </div>
      {pageSize > 0 && total > pageSize && (
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="text-muted-foreground">
            {/* The row numbers are data. */}
            <span data-user-content>{table.getState().pagination.pageIndex * pageSize + 1}</span> to{" "}
            <span data-user-content>{Math.min(total, (table.getState().pagination.pageIndex + 1) * pageSize)}</span> of <span data-user-content>{total}</span>
          </span>
          <div className="flex flex-wrap gap-2">
            <Button variant="outline" size="sm" onClick={() => table.previousPage()} disabled={!table.getCanPreviousPage()}>
              <ChevronLeft aria-hidden /> Previous
            </Button>
            <Button variant="outline" size="sm" onClick={() => table.nextPage()} disabled={!table.getCanNextPage()}>
              Next <ChevronRight aria-hidden />
            </Button>
          </div>
        </div>
      )}
    </div>
  )
}

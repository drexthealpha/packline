import { RefreshCw, Search } from "lucide-react"
import { Link, useLocation } from "react-router"
import { toast } from "sonner"

import { ThemeToggle } from "@/components/theme-toggle"
import {
  Breadcrumb,
  BreadcrumbItem,
  BreadcrumbLink,
  BreadcrumbList,
  BreadcrumbPage,
  BreadcrumbSeparator,
} from "@/components/ui/breadcrumb"
import { Button } from "@/components/ui/button"
import { Kbd, KbdGroup } from "@/components/ui/kbd"
import { Separator } from "@/components/ui/separator"
import { SidebarTrigger } from "@/components/ui/sidebar"
import { Spinner } from "@/components/ui/spinner"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { offline, useBoard } from "@/lib/api"
import { pageFor } from "@/lib/nav"

export function SiteHeader({ onSearch }: { onSearch: () => void }) {
  const { pathname } = useLocation()
  const page = pageFor(pathname)
  const leaf = decodeURIComponent(pathname.slice(page.path.length + 1))
  const { loading, reload } = useBoard()
  const mac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform)
  return (
    <header className="bg-background/90 sticky top-0 z-20 flex h-14 shrink-0 items-center gap-2 border-b px-4 backdrop-blur">
      <Tooltip>
        <TooltipTrigger asChild>
          <SidebarTrigger className="-ml-1" aria-label="Show or hide the menu" />
        </TooltipTrigger>
        <TooltipContent>Menu</TooltipContent>
      </Tooltip>
      <Separator orientation="vertical" className="mr-1 data-[orientation=vertical]:h-5" />
      <Breadcrumb className="min-w-0 flex-1">
        <BreadcrumbList className="flex-nowrap">
          <BreadcrumbItem className="max-sm:hidden">
            <BreadcrumbLink asChild>
              <Link to="/">Packline</Link>
            </BreadcrumbLink>
          </BreadcrumbItem>
          <BreadcrumbSeparator className="max-sm:hidden" />
          {leaf ? (
            <>
              <BreadcrumbItem>
                <BreadcrumbLink asChild>
                  <Link to={page.path}>{page.title}</Link>
                </BreadcrumbLink>
              </BreadcrumbItem>
              <BreadcrumbSeparator />
              <BreadcrumbItem className="min-w-0">
                <BreadcrumbPage className="truncate">{leaf}</BreadcrumbPage>
              </BreadcrumbItem>
            </>
          ) : (
            <BreadcrumbItem>
              <BreadcrumbPage>{page.title}</BreadcrumbPage>
            </BreadcrumbItem>
          )}
        </BreadcrumbList>
      </Breadcrumb>
      <Button variant="outline" className="text-muted-foreground gap-2 max-sm:size-9 max-sm:p-0" onClick={onSearch} aria-label="Go to a page, supplier or item">
        <Search />
        <span className="max-sm:hidden">Go to...</span>
        <KbdGroup className="max-sm:hidden">
          <Kbd>{mac ? "⌘" : "Ctrl"}</Kbd>
          <Kbd>K</Kbd>
        </KbdGroup>
      </Button>
      {!offline && (
        <Tooltip>
          <TooltipTrigger asChild>
            <Button
              variant="ghost"
              size="icon"
              aria-label="Reload the data"
              disabled={loading}
              onClick={() => {
                reload()
                toast.info("Reloading the board from SCO")
              }}
            >
              {loading ? <Spinner /> : <RefreshCw />}
            </Button>
          </TooltipTrigger>
          <TooltipContent>Reload the data</TooltipContent>
        </Tooltip>
      )}
      <ThemeToggle />
    </header>
  )
}

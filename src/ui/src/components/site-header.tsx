import { Menu, RefreshCw, Search } from "lucide-react"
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
import { useSidebar } from "@/components/ui/sidebar"
import { Spinner } from "@/components/ui/spinner"
import { offline, useBoard } from "@/lib/api"
import { pageFor } from "@/lib/nav"

/** Every header control carries its word as well as its icon (UX law U7 R30). On a phone the
 * word sits under the icon, so four controls fit in 320 px at 48 px or more each. */
const stack = "max-sm:h-14 max-sm:min-w-14 max-sm:flex-col max-sm:gap-0 max-sm:px-1.5 max-sm:text-base max-sm:leading-tight"

export function SiteHeader({ onSearch }: { onSearch: () => void }) {
  const { pathname } = useLocation()
  const page = pageFor(pathname)
  // Monday is "/": any other path under it is not a Monday leaf (the no-such-page screen).
  const leaf = page.path === "/" ? "" : decodeURIComponent(pathname.slice(page.path.length + 1))
  const { loading, reload } = useBoard()
  const { toggleSidebar } = useSidebar()
  const mac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform)
  return (
    <header className="bg-background/95 sticky top-0 z-20 flex min-h-16 shrink-0 flex-wrap items-center gap-2 border-b px-2 backdrop-blur sm:px-4">
      <Button variant="ghost" className={stack} onClick={toggleSidebar} title="Show or hide the pages">
        <Menu aria-hidden />
        <span>Menu</span>
      </Button>
      <Separator orientation="vertical" className="data-[orientation=vertical]:h-6 max-sm:hidden" />
      <Breadcrumb className="min-w-0 flex-1 max-sm:hidden">
        <BreadcrumbList className="flex-nowrap gap-1">
          <BreadcrumbItem>
            <BreadcrumbLink asChild>
              <Link to="/">Packline</Link>
            </BreadcrumbLink>
          </BreadcrumbItem>
          <BreadcrumbSeparator />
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
      <div className="flex-1 sm:hidden" />
      <Button variant="outline" className={`gap-2 ${stack} max-sm:border-transparent max-sm:shadow-none`} onClick={onSearch} title="Go to a page, supplier or item">
        <Search aria-hidden />
        <span className="sm:hidden">Find</span>
        <span className="max-sm:hidden">Go to...</span>
        <KbdGroup className="max-sm:hidden" aria-hidden>
          <Kbd>{mac ? "⌘" : "Ctrl"}</Kbd>
          <Kbd>K</Kbd>
        </KbdGroup>
      </Button>
      {!offline && (
        <Button
          variant="ghost"
          className={stack}
          aria-label="Reload the data from SCO"
          disabled={loading}
          onClick={() => {
            reload()
            toast.info("Reloading the board from SCO")
          }}
        >
          {loading ? <Spinner /> : <RefreshCw aria-hidden />}
          <span>Reload</span>
        </Button>
      )}
      <ThemeToggle className={stack} />
    </header>
  )
}

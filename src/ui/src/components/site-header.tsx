import { CloudOff, Menu, Radio, RefreshCw, Search } from "lucide-react"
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
import { Badge } from "@/components/ui/badge"
import { offline, useAsOf, useBoard, type Board } from "@/lib/api"
import { day, hour, when } from "@/lib/format"
import { knownPath, pageFor, titleFor } from "@/lib/nav"
import { cn } from "@/lib/utils"

/** Every header control carries its word as well as its icon (UX law U7 R30). Under 1024 px
 * (a phone, a tablet, text at 200%) the word sits under the icon, so the controls fit on one
 * line at 48 px or more each, 320 px wide included. */
const stack = "max-lg:h-14 max-lg:min-w-14 max-lg:flex-col max-lg:gap-0 max-lg:px-1.5 max-lg:has-[>svg]:px-1.5 max-lg:text-base max-lg:leading-tight"

/** Plainly, on every page: is the weather forecast behind the damp-air alerts live or a
 * recording, and from when. Live: api.weather.gov, with the time Packline fetched it.
 * Recorded: the offline mock replays a recorded forecast from the current hour, the same
 * "replayed from" hour the Monday page shows. It never names the stock data's date. */
/** "08:00" when fetched today on this computer, else "Sat 12 Dec, 08:00". */
function fetched(iso: string) {
  const d = new Date(iso)
  const t = when(iso)
  return !Number.isNaN(d.getTime()) && d.toDateString() === new Date().toDateString() ? `today ${t.slice(-5)}` : t
}

export function ForecastBadge({ humidity, className }: { humidity: Board["humidity"] | undefined; className?: string }) {
  if (!humidity || humidity.error || !humidity.source) return null
  const live = humidity.source !== "mock"
  const text = live
    ? `Weather: live forecast${humidity.fetchedAt ? `, fetched ${fetched(humidity.fetchedAt)}` : ""}`
    : `Weather: recorded forecast${humidity.now ? `, replayed from ${hour(humidity.now)}` : ""}`
  // 1024 to 1535 px, beside the sidebar, the crumbs need the room: the same line, shorter.
  const mid = live
    ? `Weather: live${humidity.fetchedAt ? `, ${fetched(humidity.fetchedAt)}` : ""}`
    : `Weather: recorded${humidity.now ? `, from ${day(humidity.now.slice(0, 10))}` : ""}`
  // Under 1024 px one word fits in the header row ("Live" or "Recorded"), the full line is the
  // tooltip, and the Weather page says it in full; under 360 px, and on the Weather page itself, only that page does.
  return (
    <Badge
      variant="outline"
      data-forecast={live ? "live" : "recorded"}
      className={cn(live ? "border-success/30 bg-success/10 text-success" : "border-warning/40 bg-warning/15 text-warning", "max-sm:px-1.5 max-[359px]:hidden", className)}
      title={live ? "Weather forecast from api.weather.gov, refreshed hourly" : "Weather: api.weather.gov was not reachable, so a recorded National Weather Service forecast is replayed from the current hour. Stock and orders are the contest data."}
    >
      {live ? <Radio aria-hidden className="max-sm:hidden" /> : <CloudOff aria-hidden className="max-sm:hidden" />}
      <span className="lg:hidden">{live ? "Live" : "Recorded"}</span>
      <span className="max-lg:hidden 2xl:hidden">{mid}</span>
      <span className="max-2xl:hidden">{text}</span>
    </Badge>
  )
}

export function SiteHeader({ onSearch }: { onSearch: () => void }) {
  const { pathname } = useLocation()
  const page = pageFor(pathname)
  // Monday is "/": any other path under it is not a Monday leaf (the no-such-page screen).
  const leaf = page.path === "/" || !knownPath(pathname) ? "" : decodeURIComponent(pathname.slice(page.path.length + 1))
  const { loading, reload, data } = useBoard()
  const inView = useAsOf() ?? data?.asof
  const { toggleSidebar } = useSidebar()
  const mac = typeof navigator !== "undefined" && /Mac|iPhone|iPad/.test(navigator.platform)
  return (
    // One line at the test widths (check S1 in ux/laws.mjs): the crumbs give way first (the
    // "Packline" crumb goes under 1536 px, and the crumbs wrap inside their own space; flex-1
    // has no width of its own, so they never push a control down), and under 1024 px the
    // forecast badge says one word. Only at odd sizes, such as text at 200%, a row wraps.
    <header data-site-header className="bg-background/95 sticky top-0 z-20 flex min-h-16 shrink-0 flex-wrap items-center gap-2 border-b px-1 backdrop-blur sm:px-4">
      {/* On a phone the menu (which holds the date control) is closed, so its button says the
          date in view instead of "Menu". */}
      <Button variant="ghost" className={`${stack} max-sm:mr-auto`} onClick={toggleSidebar} title="Show or hide the pages" aria-label={inView ? `Menu, data as of ${day(inView)}` : undefined}>
        <Menu aria-hidden />
        <span className={inView ? "max-sm:hidden" : undefined}>Menu</span>
        {inView && (
          // "14 Dec": the day is data (it changes with the date control); the month stays a label.
          <span className="sm:hidden" data-asof-in-view={inView}>
            <span data-user-content>{day(inView).split(" ")[1]}</span> {day(inView).split(" ")[2]}
          </span>
        )}
      </Button>
      <Separator orientation="vertical" className="data-[orientation=vertical]:h-6 max-sm:hidden" />
      <Breadcrumb className="min-w-0 flex-1 max-sm:hidden">
        <BreadcrumbList className="gap-1">
          <BreadcrumbItem className="max-2xl:hidden">
            <BreadcrumbLink asChild>
              <Link to="/">Packline</Link>
            </BreadcrumbLink>
          </BreadcrumbItem>
          <BreadcrumbSeparator className="max-2xl:hidden" />
          {leaf ? (
            <>
              {/* Under 1024 px the leaf alone: the page heading below names the page. */}
              <BreadcrumbItem className="shrink-0 max-lg:hidden">
                <BreadcrumbLink asChild>
                  <Link to={page.path}>{page.title}</Link>
                </BreadcrumbLink>
              </BreadcrumbItem>
              <BreadcrumbSeparator className="max-lg:hidden" />
              <BreadcrumbItem className="min-w-0">
                <BreadcrumbPage className="break-all">{leaf}</BreadcrumbPage>
              </BreadcrumbItem>
            </>
          ) : (
            <BreadcrumbItem>
              <BreadcrumbPage>{titleFor(pathname)}</BreadcrumbPage>
            </BreadcrumbItem>
          )}
        </BreadcrumbList>
      </Breadcrumb>
      {/* The Weather page's own header says it in full: on a phone, once is enough there. */}
      <ForecastBadge humidity={data?.humidity} className={page.path === "/weather" ? "max-sm:hidden" : undefined} />
      <Button variant="outline" className={`gap-2 ${stack} max-lg:border-transparent max-lg:shadow-none`} onClick={onSearch} title="Go to a page, supplier or item">
        <Search aria-hidden />
        <span className="lg:hidden">Find</span>
        <span className="max-lg:hidden">Go to...</span>
        <KbdGroup className="hidden 2xl:inline-flex" aria-hidden>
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
      {/* Under 390 px the row has no room for it: the theme switch is in Find (Go to menu). */}
      <ThemeToggle className={`${stack} max-[389px]:hidden`} />
    </header>
  )
}

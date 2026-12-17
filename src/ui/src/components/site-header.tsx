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
import { TODAY, clock, day, forecastFrom } from "@/lib/format"
import { knownPath, pageFor, titleFor } from "@/lib/nav"
import { cn } from "@/lib/utils"

/** Every header control carries its word as well as its icon (UX law U7 R30). Under 1024 px
 * (a phone, a tablet, text at 200%) the word sits under the icon, so the controls fit on one
 * line at 48 px or more each, 320 px wide included. */
const stack = "max-lg:h-14 max-lg:min-w-14 max-lg:flex-col max-lg:gap-0 max-lg:px-1.5 max-lg:has-[>svg]:px-1.5 max-lg:text-base max-lg:leading-tight"

/** Plainly, on every page, Weather included: is the weather forecast
 * behind the damp-air alerts live or a recording. Live: api.weather.gov, with the time
 * Packline fetched it. Recorded: the offline mock replays a recorded forecast for the
 * coming hours, named with the day it was recorded. */
/** "08:00 today": the time only, as the pages' today is the contest's Fri 11 Dec. */
function fetched(iso: string) {
  return `${clock(iso)} today`
}

export function ForecastBadge({ humidity, className }: { humidity: Board["humidity"] | undefined; className?: string }) {
  if (!humidity || humidity.error || !humidity.source) return null
  const live = humidity.source !== "mock"
  const text = live
    ? `Weather: live forecast${humidity.fetchedAt ? `, fetched ${fetched(humidity.fetchedAt)}` : ""}`
    : `Weather: ${forecastFrom(humidity)}`
  // 1024 to 1535 px, beside the sidebar, the crumbs need the room: the same line, shorter.
  const mid = live
    ? `Weather: live${humidity.fetchedAt ? `, ${fetched(humidity.fetchedAt)}` : ""}`
    : "Recorded weather"
  // Under 1024 px one word fits in the header row ("Live" or "Recorded": never a date, which read
  // as a second "today" beside the page's date, panel 58), the full line is the
  // tooltip, and the Weather page says it in full too; under 390 px (one header row) only the Weather page does.
  return (
    <Badge
      variant="outline"
      data-forecast={live ? "live" : "recorded"}
      className={cn(live ? "border-success/30 bg-success/10 text-success" : "border-warning/40 bg-warning/15 text-warning", "max-sm:px-1.5 max-[389px]:hidden", className)}
      title={live ? `Live forecast from api.weather.gov, refreshed hourly: ${forecastFrom(humidity)}, so every page has one today, as for the stock and orders.` : `Not live: a real National Weather Service forecast for the warehouse, issued${humidity.issuedAt ? ` ${day(humidity.issuedAt.slice(0, 10))}` : ""}, shown as this week from ${day(TODAY)}. The Weather page switches to today's live forecast. Stock and orders are the contest data.`}
    >
      {live ? <Radio aria-hidden className="max-sm:hidden" /> : <CloudOff aria-hidden className="max-sm:hidden" />}
      {/* The one word is the forecast's state, a value that changes with the data. */}
      <span className="lg:hidden" data-user-content>{live ? "Live" : "Recorded"}</span>
      <span className="max-lg:hidden 2xl:hidden">{mid}</span>
      <span className="max-2xl:hidden">{text}</span>
    </Badge>
  )
}

export function SiteHeader({ onSearch }: { onSearch: () => void }) {
  const { pathname } = useLocation()
  const page = pageFor(pathname)
  // Monday is "/": any other path under it is not a Monday leaf (the no-such-page screen).
  const raw = page.path === "/" || !knownPath(pathname) ? "" : decodeURIComponent(pathname.slice(page.path.length + 1))
  const { loading, reload, data } = useBoard()
  // A supplier or item by its name, not its id.
  const [id] = raw.split("/")
  const named = page.path === "/suppliers" ? data?.suppliers.find((s) => s.supplierId === id)?.name : page.path === "/lots" ? data?.nextLots?.find((r) => r.productId === id)?.name : undefined
  const leaf = raw ? (named ?? id) : ""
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
      <Button variant="ghost" className={`${stack} max-sm:mr-auto`} onClick={toggleSidebar} title="Show or hide the pages" aria-label={inView ? `Menu, showing ${day(inView)}` : undefined}>
        <Menu aria-hidden />
        <span className={inView ? "max-sm:hidden" : undefined}>Menu</span>
        {inView && (
          // "14 Dec": the date in view is data (it changes with the date control).
          <span className="sm:hidden" data-asof-in-view={inView} data-user-content>
            {day(inView).split(" ").slice(1, 3).join(" ")}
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
                <BreadcrumbPage className="break-words">{leaf}</BreadcrumbPage>
              </BreadcrumbItem>
            </>
          ) : (
            <BreadcrumbItem>
              <BreadcrumbPage>{titleFor(pathname)}</BreadcrumbPage>
            </BreadcrumbItem>
          )}
        </BreadcrumbList>
      </Breadcrumb>
      {/* The Weather page says it in full: once is enough there. */}
      <ForecastBadge humidity={data?.humidity} />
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
        // On a phone Reload is in the menu: the first screen keeps its few words for the page.
        <Button
          variant="ghost"
          className={`${stack} max-sm:hidden`}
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

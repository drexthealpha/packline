import * as React from "react"
import { CalendarDays, ChevronDown, ChevronUp, LogOut, Monitor, RefreshCw, Settings, Warehouse } from "lucide-react"
import { toast } from "sonner"
import { NavLink, useLocation, useNavigate } from "react-router"

import {
  Sidebar,
  SidebarContent,
  SidebarFooter,
  SidebarGroup,
  SidebarGroupContent,
  SidebarGroupLabel,
  SidebarHeader,
  SidebarMenu,
  SidebarMenuBadge,
  SidebarMenuButton,
  SidebarMenuItem,
  SidebarMenuSkeleton,
  useSidebar,
} from "@/components/ui/sidebar"
import { SettingsSheet } from "@/components/settings-sheet"
import { Button } from "@/components/ui/button"
import { BI_DASHBOARD, callsLeft, lineDone, offline, setAsOf, signOut, useAsOf, useBoard, useTicks } from "@/lib/api"
import { IT_PAGE, MAIN_PAGES, MORE_PAGES, knownPath, pageFor } from "@/lib/nav"
import { TODAY, day } from "@/lib/format"

/** A count beside a page name when that page has something waiting. */
function useCounts(): Record<string, number | undefined> {
  const { data: b } = useBoard()
  const ticks = useTicks()
  if (!b) return {}
  return {
    // Plan cards still open: drops as Sam ticks them off.
    "/": b.cards.filter((c) => !c.members.every((i) => b.actionItems[i] && lineDone(b.actionItems[i], ticks))).length,
    // The server's count of calls still open (GET /board, the supplier card's callsLeft):
    // the plan's card and this badge read one number, and both drop when a call is logged.
    "/suppliers": callsLeft(b),
    // The pull list waits until Monday's Pull line is ticked done.
    "/lots": b.actionItems.some((a) => a.kind === "pull" && lineDone(a, ticks)) ? undefined : b.writeOff.length,
    "/weather": b.humidity?.spells?.length,
    "/orders": b.lateSalesOrders.count,
  }
}

/** Today, as a plain line: not a control, so a stray tap cannot move it. While another day is
 * previewed (chosen in Settings), it says so, with the way back to today. */
function AsOfLine() {
  const chosen = useAsOf()
  if (!chosen)
    return (
      <SidebarMenuButton className="cursor-default hover:bg-transparent" asChild>
        <div role="note" data-today>
          <CalendarDays aria-hidden />
          <span>Today: {day(TODAY)}</span>
        </div>
      </SidebarMenuButton>
    )
  return (
    <div className="grid gap-1 px-2 py-1" data-preview>
      <p className="flex items-center gap-2 text-sm">
        <CalendarDays className="size-4" aria-hidden /> Looking at {day(chosen)}: numbers only
      </p>
      <Button variant="outline" className="min-h-12 w-full" onClick={() => setAsOf(null)}>
        Back to today, {day(TODAY)}
      </Button>
    </div>
  )
}

export function AppSidebar() {
  const { pathname } = useLocation()
  const current = pageFor(pathname)
  const { loading, data, reload } = useBoard()
  const counts = useCounts()
  const { setOpenMobile, isMobile: mobile } = useSidebar()
  const [settings, setSettings] = React.useState(false)
  const preview = useAsOf()
  // "More": Issues, Settings and For IT, folded at the foot of the menu; open on those pages.
  const onMore = pathname === IT_PAGE.path || MORE_PAGES.some((p) => pathname.startsWith(p.path))
  const [more, setMore] = React.useState(onMore)
  React.useEffect(() => { if (onMore) setMore(true) }, [onMore])
  // #/settings typed or bookmarked: the plan, with the Settings panel open over it.
  const navigate = useNavigate()
  const opened = React.useRef(false)
  React.useEffect(() => {
    if (pathname !== "/settings") return
    if (!offline) setSettings(true)
    opened.current = true
    navigate("/", { replace: true })
  }, [pathname, navigate])
  // Any other move (a link, the browser's Back) closes the panel: it never covers the next page.
  React.useEffect(() => {
    if (pathname === "/settings") return
    if (opened.current) { opened.current = false; return }
    setSettings(false)
  }, [pathname])
  // The settings sheet sits outside the menu: on a phone the menu closes (and unmounts) when
  // Settings is pressed.
  return (
    <>
    <Sidebar collapsible="offcanvas">
      <SidebarHeader>
        <SidebarMenu>
          <SidebarMenuItem>
            {/* The warehouse's full name, on its own lines: never cut off (UX law U7 R5). */}
            <SidebarMenuButton size="lg" asChild className="h-auto items-start py-2">
              <NavLink to="/" onClick={() => setOpenMobile(false)}>
                <div className="bg-sidebar-primary text-sidebar-primary-foreground mt-0.5 flex aspect-square size-9 items-center justify-center rounded-lg">
                  <Warehouse className="size-5" aria-hidden />
                </div>
                <div className="grid min-w-0 flex-1 text-left leading-snug">
                  <span className="font-semibold">Packline</span>
                  <span className="text-muted-foreground">CrunchCo Distribution Center</span>
                </div>
              </NavLink>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupLabel>Pages</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {MAIN_PAGES.map((p) => (
                <SidebarMenuItem key={p.path}>
                  <SidebarMenuButton asChild isActive={knownPath(pathname) && current.path === p.path} tooltip={`${p.title}: ${p.question}`}>
                    <NavLink to={p.path} onClick={() => setOpenMobile(false)} aria-label={counts[p.path] ? `${p.title}, ${counts[p.path]} waiting` : p.title}>
                      <p.icon aria-hidden />
                      <span>{p.title}</span>
                    </NavLink>
                  </SidebarMenuButton>
                  {counts[p.path] ? <SidebarMenuBadge aria-hidden>{counts[p.path]}</SidebarMenuBadge> : null}
                </SidebarMenuItem>
              ))}
            </SidebarMenu>
          </SidebarGroupContent>
        </SidebarGroup>
      </SidebarContent>
      <SidebarFooter>
        <SidebarMenu>
          <SidebarMenuItem>
            {loading && !data ? (
              <SidebarMenuSkeleton showIcon />
            ) : !offline ? (
              <AsOfLine />
            ) : (
              <SidebarMenuButton className="cursor-default hover:bg-transparent" asChild>
                <div role="note" data-today>
                  <CalendarDays aria-hidden />
                  <span>Today: {day(data?.asof)}</span>
                </div>
              </SidebarMenuButton>
            )}
          </SidebarMenuItem>
          {!offline && (
            // On a phone the header leaves Reload out (its first screen holds few words).
            <SidebarMenuItem className="sm:hidden">
              <SidebarMenuButton onClick={() => (setOpenMobile(false), reload(), toast.info("Reloading the board from SCO"))}>
                <RefreshCw aria-hidden />
                <span>Reload the data from SCO</span>
              </SidebarMenuButton>
            </SidebarMenuItem>
          )}
          {!offline && (
            <SidebarMenuItem>
              <SidebarMenuButton asChild>
                {/* On a phone the IRIS BI dashboard (laid out for a laptop) is replaced by its
                    phone page, with a link back to it. */}
                <a href={mobile ? "#/warehouse" : BI_DASHBOARD} onClick={() => setOpenMobile(false)}>
                  <Monitor aria-hidden />
                  <span>Warehouse dashboard</span>
                </a>
              </SidebarMenuButton>
            </SidebarMenuItem>
          )}
          {!offline && (
            // Issues, Settings and What IT needs when the weather check fails: folded under one
            // quiet "More", off Sam's pages.
            <SidebarMenuItem>
              <SidebarMenuButton onClick={() => setMore((m) => !m)} aria-expanded={more} className="text-muted-foreground">
                {more ? <ChevronUp aria-hidden /> : <ChevronDown aria-hidden />}
                <span>More</span>
              </SidebarMenuButton>
            </SidebarMenuItem>
          )}
          {!offline && more && (
            <>
              {MORE_PAGES.map((p) => (
                <SidebarMenuItem key={p.path}>
                  <SidebarMenuButton asChild isActive={pathname.startsWith(p.path)}>
                    <NavLink to={p.path} onClick={() => setOpenMobile(false)}>
                      <p.icon aria-hidden />
                      <span>{p.title}</span>
                    </NavLink>
                  </SidebarMenuButton>
                </SidebarMenuItem>
              ))}
              {!preview && (
                <SidebarMenuItem>
                  <SidebarMenuButton onClick={() => (setOpenMobile(false), setSettings(true))}>
                    <Settings aria-hidden />
                    <span>Settings</span>
                  </SidebarMenuButton>
                </SidebarMenuItem>
              )}
              <SidebarMenuItem>
                <SidebarMenuButton asChild isActive={pathname === IT_PAGE.path}>
                  <NavLink to={IT_PAGE.path} onClick={() => setOpenMobile(false)}>
                    <IT_PAGE.icon aria-hidden />
                    <span>{IT_PAGE.title}</span>
                  </NavLink>
                </SidebarMenuButton>
              </SidebarMenuItem>
            </>
          )}
          {!offline && (
            <SidebarMenuItem>
              <SidebarMenuButton onClick={() => (setOpenMobile(false), void signOut())}>
                <LogOut aria-hidden />
                <span>Sign out</span>
              </SidebarMenuButton>
            </SidebarMenuItem>
          )}
        </SidebarMenu>
      </SidebarFooter>
    </Sidebar>
    {!offline && <SettingsSheet open={settings} onOpenChange={setSettings} />}
    </>
  )
}

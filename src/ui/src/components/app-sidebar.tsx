import * as React from "react"
import { CalendarDays, Monitor, Settings, Warehouse } from "lucide-react"
import { NavLink, useLocation } from "react-router"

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
import { Input } from "@/components/ui/input"
import { BI_DASHBOARD, lineDone, offline, setAsOf, useAsOf, useBoard, useTicks } from "@/lib/api"
import { PAGES, knownPath, pageFor } from "@/lib/nav"
import { day } from "@/lib/format"

/** A count beside a page name when that page has something waiting. */
function useCounts(): Record<string, number | undefined> {
  const { data: b } = useBoard()
  const ticks = useTicks()
  if (!b) return {}
  return {
    // Lines still open: drops as Sam ticks them off.
    "/": b.actionItems.filter((a) => !lineDone(a, ticks)).length,
    "/suppliers": b.actionItems.filter((a) => a.kind === "call" && !lineDone(a, ticks)).length,
    "/lots": b.writeOff.length,
    "/weather": b.humidity?.spells?.length,
    "/orders": b.lateSalesOrders.count,
  }
}

/** The date the numbers are worked out for (?asof=), the data date until Sam picks another. */
function AsOfControl({ asof }: { asof: string | undefined }) {
  const chosen = useAsOf()
  const dataDate = React.useRef<string | undefined>(undefined)
  if (!chosen && asof) dataDate.current = asof
  const value = chosen ?? dataDate.current ?? ""
  return (
    <div className="grid gap-1 px-2 py-1">
      <label htmlFor="asof" className="flex items-center gap-2 text-sm">
        <CalendarDays className="size-4" aria-hidden /> {chosen ? `Showing ${day(asof)}` : `Today: ${day(asof)}`}
      </label>
      <div className="flex gap-1">
        <Input
          id="asof"
          type="date"
          value={value}
          onChange={(e) => {
            const d = e.target.value
            setAsOf(!d || d === dataDate.current ? null : d)
          }}
          className="h-12 min-w-0 flex-1"
        />
        {chosen && (
          <Button variant="ghost" className="h-12" onClick={() => setAsOf(null)}>
            Data date
          </Button>
        )}
      </div>
    </div>
  )
}

export function AppSidebar() {
  const { pathname } = useLocation()
  const current = pageFor(pathname)
  const { loading, data } = useBoard()
  const counts = useCounts()
  const { setOpenMobile } = useSidebar()
  const [settings, setSettings] = React.useState(false)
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
                  <span className="text-muted-foreground">LOC-WARE-001</span>
                </div>
              </NavLink>
            </SidebarMenuButton>
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarHeader>
      <SidebarContent>
        <SidebarGroup>
          <SidebarGroupLabel>Monday morning</SidebarGroupLabel>
          <SidebarGroupContent>
            <SidebarMenu>
              {PAGES.map((p) => (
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
              <AsOfControl asof={data?.asof} />
            ) : (
              <SidebarMenuButton className="cursor-default hover:bg-transparent" asChild>
                <div role="note">
                  <CalendarDays aria-hidden />
                  <span>Today: {day(data?.asof)}</span>
                </div>
              </SidebarMenuButton>
            )}
          </SidebarMenuItem>
          {!offline && (
            <SidebarMenuItem>
              <SidebarMenuButton onClick={() => (setOpenMobile(false), setSettings(true))}>
                <Settings aria-hidden />
                <span>Settings</span>
              </SidebarMenuButton>
            </SidebarMenuItem>
          )}
          {!offline && (
            <SidebarMenuItem>
              <SidebarMenuButton asChild>
                <a href={BI_DASHBOARD} target="_blank" rel="noopener">
                  <Monitor aria-hidden />
                  <span>
                    IRIS BI dashboard<span className="md:hidden"> (desktop view)</span>
                  </span>
                </a>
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

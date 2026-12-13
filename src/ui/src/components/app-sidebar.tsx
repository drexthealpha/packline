import { CalendarDays, Monitor, Warehouse } from "lucide-react"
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
import { BI_DASHBOARD, lineDone, offline, useBoard, useTicks } from "@/lib/api"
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

export function AppSidebar() {
  const { pathname } = useLocation()
  const current = pageFor(pathname)
  const { loading, data } = useBoard()
  const counts = useCounts()
  const { setOpenMobile } = useSidebar()
  return (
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
            ) : (
              <SidebarMenuButton className="cursor-default hover:bg-transparent" asChild>
                <div role="note">
                  <CalendarDays aria-hidden />
                  <span>Data as of {day(data?.asof)}</span>
                </div>
              </SidebarMenuButton>
            )}
          </SidebarMenuItem>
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
  )
}

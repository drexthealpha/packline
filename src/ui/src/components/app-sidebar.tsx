import { CalendarDays, Warehouse } from "lucide-react"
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
  SidebarRail,
  useSidebar,
} from "@/components/ui/sidebar"
import { useBoard } from "@/lib/api"
import { PAGES, pageFor } from "@/lib/nav"
import { day } from "@/lib/format"

/** A count beside a page name when that page has something waiting. */
function useCounts(): Record<string, number | undefined> {
  const { data: b } = useBoard()
  if (!b) return {}
  return {
    "/": b.actionItems.length,
    "/suppliers": b.actionItems.filter((a) => a.kind === "call").length,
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
    <Sidebar collapsible="icon">
      <SidebarHeader>
        <SidebarMenu>
          <SidebarMenuItem>
            <SidebarMenuButton size="lg" asChild tooltip="Packline">
              <NavLink to="/" onClick={() => setOpenMobile(false)}>
                <div className="bg-sidebar-primary text-sidebar-primary-foreground flex aspect-square size-8 items-center justify-center rounded-lg">
                  <Warehouse className="size-5" aria-hidden />
                </div>
                <div className="grid flex-1 text-left leading-tight">
                  <span className="truncate font-semibold">Packline</span>
                  <span className="text-muted-foreground truncate">CrunchCo, LOC-WARE-001</span>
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
                  <SidebarMenuButton asChild isActive={current.path === p.path} tooltip={`${p.title}: ${p.question}`}>
                    <NavLink to={p.path} onClick={() => setOpenMobile(false)}>
                      <p.icon aria-hidden />
                      <span>{p.title}</span>
                    </NavLink>
                  </SidebarMenuButton>
                  {counts[p.path] ? <SidebarMenuBadge aria-label={`${counts[p.path]} waiting`}>{counts[p.path]}</SidebarMenuBadge> : null}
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
              <SidebarMenuButton tooltip="Data as of" className="cursor-default hover:bg-transparent" asChild>
                <div>
                  <CalendarDays aria-hidden />
                  <span>Data as of {day(data?.asof)}</span>
                </div>
              </SidebarMenuButton>
            )}
          </SidebarMenuItem>
        </SidebarMenu>
      </SidebarFooter>
      <SidebarRail />
    </Sidebar>
  )
}

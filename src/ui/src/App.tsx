import * as React from "react"
import { Compass } from "lucide-react"
import { HashRouter, Link, Route, Routes, useLocation, useNavigate } from "react-router"

import { AppSidebar } from "@/components/app-sidebar"
import { CommandMenu } from "@/components/command-menu"
import { SiteHeader } from "@/components/site-header"
import { EmptyState } from "@/components/states"
import { Button } from "@/components/ui/button"
import { SidebarInset, SidebarProvider } from "@/components/ui/sidebar"
import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { BoardProvider } from "@/lib/api"
import { PAGES, pageFor } from "@/lib/nav"
import IssuesPage from "@/pages/issues"
import LotsPage from "@/pages/lots"
import MondayPage from "@/pages/monday"
import OrdersPage from "@/pages/orders"
import SuppliersPage from "@/pages/suppliers"
import WeatherPage from "@/pages/weather"

function NotFound() {
  return (
    <EmptyState icon={Compass} title="No such page">
      <Button asChild variant="outline" className="mt-2">
        <Link to="/">Back to Monday</Link>
      </Button>
    </EmptyState>
  )
}

/** Keys 1-6 open the pages in order, unless Sam is typing in a field. */
function usePageKeys() {
  const navigate = useNavigate()
  React.useEffect(() => {
    const down = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement
      if (e.metaKey || e.ctrlKey || e.altKey || t.closest("input, textarea, [contenteditable], [role=dialog]")) return
      const n = Number(e.key)
      if (n >= 1 && n <= PAGES.length) navigate(PAGES[n - 1].path)
    }
    document.addEventListener("keydown", down)
    return () => document.removeEventListener("keydown", down)
  }, [navigate])
}

function Shell() {
  const [search, setSearch] = React.useState(false)
  const { pathname } = useLocation()
  usePageKeys()
  React.useEffect(() => {
    document.title = `${pageFor(pathname).title} · Packline`
  }, [pathname])
  return (
    <SidebarProvider>
      <AppSidebar />
      <SidebarInset className="min-w-0">
        <SiteHeader onSearch={() => setSearch(true)} />
        <main id="main" className="mx-auto w-full max-w-7xl min-w-0 p-4 md:p-6">
          <Routes>
            <Route path="/" element={<MondayPage />} />
            <Route path="/suppliers" element={<SuppliersPage />} />
            <Route path="/suppliers/:id" element={<SuppliersPage />} />
            <Route path="/lots" element={<LotsPage />} />
            <Route path="/lots/:item" element={<LotsPage />} />
            <Route path="/weather" element={<WeatherPage />} />
            <Route path="/orders" element={<OrdersPage />} />
            <Route path="/issues" element={<IssuesPage />} />
            <Route path="*" element={<NotFound />} />
          </Routes>
        </main>
      </SidebarInset>
      <CommandMenu open={search} setOpen={setSearch} />
    </SidebarProvider>
  )
}

export default function App() {
  return (
    <HashRouter>
      <BoardProvider>
        <TooltipProvider delayDuration={300}>
          <Shell />
          <Toaster richColors closeButton position="bottom-right" />
        </TooltipProvider>
      </BoardProvider>
    </HashRouter>
  )
}

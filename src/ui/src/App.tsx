import * as React from "react"
import { CalendarCheck, CalendarDays, Compass } from "lucide-react"
import { HashRouter, Link, Route, Routes, useLocation, useNavigate } from "react-router"
import { toast } from "sonner"

import { AppSidebar } from "@/components/app-sidebar"
import { CommandMenu } from "@/components/command-menu"
import { SiteHeader } from "@/components/site-header"
import { PageHeader } from "@/components/page-header"
import { EmptyState, Loading } from "@/components/states"
import { Button } from "@/components/ui/button"
import { Spinner } from "@/components/ui/spinner"
import { SidebarInset, SidebarProvider } from "@/components/ui/sidebar"
import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { SignIn } from "@/components/sign-in"
import { BoardProvider, setAsOf, useAsOf, useSignedOut } from "@/lib/api"
import { TODAY, day } from "@/lib/format"
import { PAGES, pageFor, titleFor } from "@/lib/nav"
import MondayPage from "@/pages/monday"

// Monday comes with the first load; the other screens (and the chart and form code only
// they use) load when first opened, so the first screen sends less script (UX law U1 R21).
const SuppliersPage = React.lazy(() => import("@/pages/suppliers"))
const LotsPage = React.lazy(() => import("@/pages/lots"))
const WeatherPage = React.lazy(() => import("@/pages/weather"))
const OrdersPage = React.lazy(() => import("@/pages/orders"))
const IssuesPage = React.lazy(() => import("@/pages/issues"))
const ItPage = React.lazy(() => import("@/pages/it"))
const WarehousePage = React.lazy(() => import("@/pages/warehouse"))

function NotFound() {
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Compass} title="No such page" description="This address does not match any Packline screen." />
      <EmptyState icon={Compass} title="Use the menu">
        <Button asChild variant="outline" className="mt-2" data-primary>
          <Link to="/">
            <CalendarCheck aria-hidden /> Back to the plan
          </Link>
        </Button>
      </EmptyState>
    </div>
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

/** A press on a link shows "Opening Lots…" at once, before the next screen has loaded
 * (UX law U1 R1: a visible change within 64 to 200 ms of every press). */
function NavProgress() {
  const { pathname } = useLocation()
  const [to, setTo] = React.useState<string | null>(null)
  React.useEffect(() => setTo(null), [pathname])
  React.useEffect(() => {
    const click = (e: MouseEvent) => {
      const a = (e.target as HTMLElement | null)?.closest?.("a[href^='#/']")
      const path = a?.getAttribute("href")?.slice(1)
      if (!path || path === window.location.hash.slice(1) || e.metaKey || e.ctrlKey) return
      setTo(pageFor(path).title)
    }
    document.addEventListener("click", click, true)
    return () => document.removeEventListener("click", click, true)
  }, [])
  // Every press marks its control at once (index.css [data-pressed]), before any slow render.
  React.useEffect(() => {
    let last: Element | null = null
    const down = (e: PointerEvent) => {
      last = (e.target as HTMLElement | null)?.closest?.("button, a, [role=button], [role=tab], [role=option], [role=menuitem]") ?? null
      last?.setAttribute("data-pressed", "")
    }
    const up = () => {
      const el = last
      setTimeout(() => el?.removeAttribute("data-pressed"), 150)
    }
    document.addEventListener("pointerdown", down, true)
    document.addEventListener("pointerup", up, true)
    document.addEventListener("pointercancel", up, true)
    return () => {
      document.removeEventListener("pointerdown", down, true)
      document.removeEventListener("pointerup", up, true)
      document.removeEventListener("pointercancel", up, true)
    }
  }, [])
  React.useEffect(() => {
    if (!to) return
    const t = setTimeout(() => setTo(null), 8000)
    return () => clearTimeout(t)
  }, [to])
  return (
    <div role="status" className="pointer-events-none fixed inset-x-0 bottom-4 z-50 flex justify-center">
      {to && (
        <span className="bg-popover text-popover-foreground flex items-center gap-2 rounded-full border px-4 py-2 shadow-md">
          <Spinner /> Opening {to}…
        </span>
      )}
    </div>
  )
}

/** Another day (the Plan's Monday button): a read-only view of today's data on that day, said first on every page. */
function PreviewBanner() {
  const d = useAsOf()
  if (!d) return null
  return (
    <div role="status" data-preview={d} className="border-warning/40 bg-warning/15 mb-4 flex flex-wrap items-center gap-x-3 gap-y-1 rounded-lg border px-4 py-2">
      <CalendarDays className="size-5 shrink-0" aria-hidden />
      <span className="min-w-0 flex-1 basis-64">
        <span className="font-medium">{day(d)}, on {day(TODAY)}&apos;s data.</span> Nothing after {day(TODAY)} is known. Read only: Done and calls stay with today.
      </span>
      <Button variant="outline" onClick={() => setAsOf(null)}>
        Back to today
      </Button>
    </div>
  )
}

function Shell() {
  const [search, setSearch] = React.useState(false)
  const { pathname } = useLocation()
  usePageKeys()
  const page = titleFor(pathname)
  React.useEffect(() => {
    document.title = `${page} · Packline`
    // A message belongs to the page it came from: it goes when Sam moves to another page, not
    // when a sheet on the same page opens or closes (a logged call closes its sheet).
    toast.dismiss()
  }, [page])
  return (
    <SidebarProvider>
      <AppSidebar />
      <SidebarInset className="min-w-0">
        <SiteHeader onSearch={() => setSearch(true)} />
        <div id="main" className="mx-auto w-full max-w-7xl min-w-0 p-4 md:p-6">
          <PreviewBanner />
          <React.Suspense fallback={<Loading text="Opening the screen…" tiles={0} cards={2} />}>
          <Routes>
            <Route path="/" element={<MondayPage />} />
            <Route path="/suppliers" element={<SuppliersPage />} />
            <Route path="/suppliers/:id" element={<SuppliersPage />} />
            <Route path="/suppliers/:id/call" element={<SuppliersPage />} />
            <Route path="/lots" element={<LotsPage />} />
            <Route path="/lots/:item" element={<LotsPage />} />
            <Route path="/weather" element={<WeatherPage />} />
            <Route path="/orders" element={<OrdersPage />} />
            <Route path="/issues" element={<IssuesPage />} />
            <Route path="/it" element={<ItPage />} />
            <Route path="/warehouse" element={<WarehousePage />} />
            {/* The Settings panel by address: the plan, with the panel open (AppSidebar). */}
            <Route path="/settings" element={<MondayPage />} />
            <Route path="*" element={<NotFound />} />
          </Routes>
          </React.Suspense>
        </div>
      </SidebarInset>
      <CommandMenu open={search} setOpen={setSearch} />
      <NavProgress />
    </SidebarProvider>
  )
}

export default function App() {
  // Not signed in (any answer 401): Packline's own sign-in page, not the browser's login box.
  const signedOut = useSignedOut()
  return (
    <HashRouter>
      <BoardProvider>
        <TooltipProvider delayDuration={300}>
          {signedOut ? <SignIn /> : <Shell />}
          {/* Left of the screen means right of the sidebar (16rem wide on a desktop): a message
              never covers the menu's foot (Warehouse dashboard, More, Sign out). */}
          <Toaster position="bottom-right" offset={{ left: "17rem", right: "1rem", bottom: "1rem" }} />
        </TooltipProvider>
      </BoardProvider>
    </HashRouter>
  )
}

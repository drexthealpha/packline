import * as React from "react"
import { Monitor, Moon, Package, RefreshCw, Sun, Truck } from "lucide-react"
import { useTheme } from "next-themes"
import { useNavigate } from "react-router"
import { toast } from "sonner"

import {
  CommandDialog,
  CommandEmpty,
  CommandGroup,
  CommandInput,
  CommandItem,
  CommandList,
  CommandSeparator,
  CommandShortcut,
} from "@/components/ui/command"
import { useBoard } from "@/lib/api"
import { PAGES } from "@/lib/nav"

/** Ctrl+K / Cmd+K: jump to any page, supplier or item. */
export function CommandMenu({ open, setOpen }: { open: boolean; setOpen: (v: boolean) => void }) {
  const navigate = useNavigate()
  const { data: board, reload } = useBoard()
  const { resolvedTheme, setTheme } = useTheme()

  React.useEffect(() => {
    const down = (e: KeyboardEvent) => {
      if (e.key.toLowerCase() === "k" && (e.metaKey || e.ctrlKey)) {
        e.preventDefault()
        setOpen(!open)
      }
    }
    document.addEventListener("keydown", down)
    return () => document.removeEventListener("keydown", down)
  }, [open, setOpen])

  const go = (to: string) => {
    setOpen(false)
    navigate(to)
  }

  return (
    <CommandDialog open={open} onOpenChange={setOpen} title="Go to" description="Jump to a page, a supplier or an item">
      <CommandInput placeholder="Page, supplier or item..." />
      <CommandList>
        <CommandEmpty>Nothing by that name.</CommandEmpty>
        <CommandGroup heading="Pages">
          {PAGES.map((p, i) => (
            <CommandItem key={p.path} value={`${p.title} ${p.question}`} onSelect={() => go(p.path)}>
              <p.icon /> {p.title}
              <span className="text-muted-foreground truncate max-sm:hidden">{p.question}</span>
              <CommandShortcut>{i + 1}</CommandShortcut>
            </CommandItem>
          ))}
        </CommandGroup>
        <CommandSeparator />
        <CommandGroup heading="Suppliers">
          {board?.suppliers.map((s) => (
            <CommandItem key={s.supplierId} value={`${s.name} ${s.supplierId}`} onSelect={() => go(`/suppliers/${s.supplierId}`)}>
              <Truck /> {s.name}
              <CommandShortcut>{s.otifPct}% on time in full</CommandShortcut>
            </CommandItem>
          ))}
        </CommandGroup>
        <CommandSeparator />
        <CommandGroup heading="Items">
          {board?.nextLots.map((p) => (
            <CommandItem key={p.productId} value={`${p.name} ${p.productId}`} onSelect={() => go(`/lots/${p.productId}`)}>
              <Package /> {p.name}
              <CommandShortcut>{p.productId}</CommandShortcut>
            </CommandItem>
          ))}
        </CommandGroup>
        <CommandSeparator />
        <CommandGroup heading="Actions">
          <CommandItem
            onSelect={() => {
              setOpen(false)
              reload()
              toast.info("Reloading the board")
            }}
          >
            <RefreshCw /> Reload the data
          </CommandItem>
          <CommandItem
            onSelect={() => {
              setOpen(false)
              setTheme(resolvedTheme === "dark" ? "light" : "dark")
            }}
          >
            {resolvedTheme === "dark" ? <Sun /> : <Moon />} Switch to the {resolvedTheme === "dark" ? "light" : "dark"} theme
          </CommandItem>
          <CommandItem
            onSelect={() => {
              setOpen(false)
              setTheme("system")
            }}
          >
            <Monitor /> Follow this computer's light or dark setting
          </CommandItem>
        </CommandGroup>
      </CommandList>
    </CommandDialog>
  )
}

import * as React from "react"
import { Check, ChevronsUpDown, Package } from "lucide-react"

import { Button } from "@/components/ui/button"
import { Command, CommandEmpty, CommandGroup, CommandInput, CommandItem, CommandList } from "@/components/ui/command"
import { Popover, PopoverContent, PopoverTrigger } from "@/components/ui/popover"
import { cn } from "@/lib/utils"

export type PickerItem = { productId: string; name: string; hint?: string }

/** Pick an item by name or id: a searchable list in a popover. */
export function ItemPicker({ id, items, value, onChange, primary }: { id?: string; items: PickerItem[]; value: string | undefined; onChange: (id: string) => void; primary?: boolean }) {
  const [open, setOpen] = React.useState(false)
  const current = items.find((i) => i.productId === value)
  return (
    <Popover open={open} onOpenChange={setOpen}>
      <PopoverTrigger asChild>
        <Button id={id} variant="outline" role="combobox" aria-expanded={open} data-primary={primary || undefined} className="w-full justify-between sm:w-96">
          <span className="flex min-w-0 items-center gap-2">
            <Package className="text-muted-foreground shrink-0" aria-hidden />
            <span className="whitespace-normal text-left" data-user-content>{current ? `${current.name}` : "Choose an item"}</span>
          </span>
          <ChevronsUpDown className="text-muted-foreground shrink-0" aria-hidden />
        </Button>
      </PopoverTrigger>
      <PopoverContent className="w-(--radix-popover-trigger-width) p-0" align="start">
        <Command>
          <CommandInput placeholder="Item name or id" />
          <CommandList>
            <CommandEmpty>No item by that name.</CommandEmpty>
            <CommandGroup>
              {items.map((i) => (
                <CommandItem
                  key={i.productId}
                  value={`${i.name} ${i.productId}`}
                  onSelect={() => {
                    onChange(i.productId)
                    setOpen(false)
                  }}
                >
                  <Check className={cn(value === i.productId ? "opacity-100" : "opacity-0")} aria-hidden />
                  <span className="min-w-0 flex-1">{i.name}</span>
                  <span className="text-muted-foreground">{i.hint ?? i.productId}</span>
                </CommandItem>
              ))}
            </CommandGroup>
          </CommandList>
        </Command>
      </PopoverContent>
    </Popover>
  )
}

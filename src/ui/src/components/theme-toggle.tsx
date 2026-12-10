import { Moon, Sun } from "lucide-react"
import { useTheme } from "next-themes"

import { Button } from "@/components/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { cn } from "@/lib/utils"

/** One press switches light and dark (UX law U5 R11). The first visit follows the computer;
 * "Follow this computer" is in the Go to menu (Ctrl+K). */
export function ThemeToggle({ className }: { className?: string }) {
  const { resolvedTheme, setTheme } = useTheme()
  const dark = resolvedTheme === "dark"
  const next = dark ? "Light" : "Dark"
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <Button variant="ghost" data-theme-toggle className={cn(className)} onClick={() => setTheme(dark ? "light" : "dark")} aria-label={`Switch to the ${next.toLowerCase()} theme`}>
          {dark ? <Sun aria-hidden /> : <Moon aria-hidden />}
          <span>{next}</span>
        </Button>
      </TooltipTrigger>
      <TooltipContent>Switch to the {next.toLowerCase()} theme</TooltipContent>
    </Tooltip>
  )
}

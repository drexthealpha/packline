import * as React from "react"
import { Save, Settings as SettingsIcon, TriangleAlert } from "lucide-react"
import { toast } from "sonner"

import { ErrorState, TableSkeleton } from "@/components/states"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Sheet, SheetContent, SheetDescription, SheetFooter, SheetHeader, SheetTitle } from "@/components/ui/sheet"
import { Spinner } from "@/components/ui/spinner"
import { refreshAll, saveSettings, useApi, type Settings } from "@/lib/api"

/** The damp-air settings, stored in IRIS (^Packline): the warehouse's air temperature, the
 * humidity inside that counts as damp, and whether outdoor 85%+ spells raise a watch issue.
 * The API checks each value (400 on a bad one, and then nothing is changed). */
/** The API names its fields; Sam reads the labels on this sheet. */
const LABELS: Record<string, string> = { warehouseTempC: "Warehouse air temperature", humidityThreshold: "Damp from", outdoorIssue: "Watch issue for outdoor humidity" }
const inLabels = (msg: string) => msg.replace(/\b(warehouseTempC|humidityThreshold|outdoorIssue)\b/g, (k) => LABELS[k])

export function SettingsSheet({ open, onOpenChange }: { open: boolean; onOpenChange: (o: boolean) => void }) {
  const res = useApi<Settings>(open ? "settings" : null)
  const [temp, setTemp] = React.useState("")
  const [threshold, setThreshold] = React.useState("")
  const [outdoor, setOutdoor] = React.useState("yes")
  const [busy, setBusy] = React.useState(false)
  const [failed, setFailed] = React.useState<string | null>(null)
  React.useEffect(() => {
    if (!res.data) return
    setTemp(String(res.data.warehouseTempC))
    setThreshold(String(res.data.humidityThreshold))
    setOutdoor(res.data.outdoorIssue ? "yes" : "no")
    setFailed(null)
  }, [res.data])

  const save = async (e: React.FormEvent) => {
    e.preventDefault()
    setBusy(true)
    setFailed(null)
    try {
      // Sent as typed, a decimal comma read as a point ("15,5" is 15.5): the API says which value is wrong.
      const num = (v: string) => Number(v.trim().replace(",", ".") || NaN)
      const out = await saveSettings({ warehouseTempC: num(temp), humidityThreshold: num(threshold), outdoorIssue: outdoor === "yes" })
      // Saving re-runs the damp-air check on the stored forecast, so the SCO issues change too.
      toast.success("Settings saved in IRIS", {
        description: out.issues?.error
          ? "The pages use them now; the SCO issues follow at the next forecast check."
          : "The pages and the SCO damp-air issues use them now.",
      })
      onOpenChange(false)
      refreshAll() // the open page (the damp card, the Weather page, Issues) shows the new settings at once
    } catch (err) {
      setFailed(inLabels((err as Error).message))
    } finally {
      setBusy(false)
    }
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className="w-full gap-0 sm:max-w-md">
        <SheetHeader className="border-b">
          <SheetTitle className="flex items-center gap-2 text-xl">
            <SettingsIcon className="size-5" aria-hidden /> Settings
          </SheetTitle>
          <SheetDescription>When the air in the warehouse counts as damp.</SheetDescription>
        </SheetHeader>
        {res.error && <ErrorState error={res.error} onRetry={res.reload} title="Could not load the settings" />}
        {/* Opened again, the form waits for the stored values: the last answer may be old, and
            a value typed before the fresh one arrived would be overwritten by it. */}
        {(res.loading || !res.data) && !res.error && <TableSkeleton rows={3} what="the settings" />}
        {res.data && !res.loading && (
          <form onSubmit={(e) => void save(e)} className="grid gap-5 overflow-y-auto p-4" noValidate data-settings>
            <div className="grid gap-2">
              <Label htmlFor="set-temp">Warehouse air temperature (°C)</Label>
              <Input id="set-temp" inputMode="decimal" autoComplete="off" value={temp} onChange={(e) => setTemp(e.target.value)} aria-describedby="set-temp-help" />
              <p id="set-temp-help" className="text-muted-foreground text-sm">
                0 to 30. Outdoor air is judged as it would be at this temperature.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-threshold">Damp from (% humidity inside)</Label>
              <Input id="set-threshold" inputMode="numeric" autoComplete="off" value={threshold} onChange={(e) => setThreshold(e.target.value)} aria-describedby="set-threshold-help" />
              <p id="set-threshold-help" className="text-muted-foreground text-sm">
                40 to 95, whole numbers. 3 hours at or above it raise a damp-air issue.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-outdoor">Watch issue for outdoor humidity of 85% or more</Label>
              <Select value={outdoor} onValueChange={setOutdoor}>
                <SelectTrigger id="set-outdoor" className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="yes">Yes, raise a low-severity issue</SelectItem>
                  <SelectItem value="no">No</SelectItem>
                </SelectContent>
              </Select>
            </div>
            {failed && (
              <Alert variant="destructive" role="alert">
                <TriangleAlert />
                <AlertTitle>Not saved</AlertTitle>
                <AlertDescription>{failed}</AlertDescription>
              </Alert>
            )}
            <SheetFooter className="p-0">
              <Button type="submit" disabled={busy}>
                {busy ? <Spinner /> : <Save aria-hidden />} {busy ? "Saving…" : "Save"}
              </Button>
            </SheetFooter>
          </form>
        )}
      </SheetContent>
    </Sheet>
  )
}

import * as React from "react"
import { CalendarDays, Save, Settings as SettingsIcon, TriangleAlert } from "lucide-react"
import { toast } from "sonner"

import { ErrorState, TableSkeleton } from "@/components/states"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Sheet, SheetContent, SheetDescription, SheetFooter, SheetHeader, SheetTitle } from "@/components/ui/sheet"
import { Spinner } from "@/components/ui/spinner"
import { refreshAll, saveSettings, setAsOf, useApi, type Settings } from "@/lib/api"
import { TODAY, day } from "@/lib/format"

/** The settings, stored in IRIS (^Packline): which forecast is used (live or the recorded
 * one), the chocolate room temperature, the humidity inside that counts as damp, whether
 * outdoor 85%+ spells raise a watch issue, and the ship rule (task 2's 21-day boundary,
 * which the organisers have not settled).
 * The API checks each value (400 on a bad one, and then nothing is changed). */
/** The API names its fields; Sam reads the labels on this sheet. */
const LABELS: Record<string, string> = { setPointC: "Chocolate room temperature", humidityThreshold: "Air counts as damp from", dehumidifier: "Dehumidifier or air conditioning", outdoorIssue: "Very humid air outdoors", day21Ships: "A lot with exactly 21 days left", basketNearDated: "Lots for gift baskets", forecast: "Weather forecast" }
// An error names the setting as the sheet does, and drops the example the API adds for developers.
const inLabels = (msg: string) => msg.replace(/; send JSON like .*$/, "").replace(/\b(setPointC|humidityThreshold|dehumidifier|outdoorIssue|day21Ships|basketNearDated|forecast)\b/g, (k) => LABELS[k])

export function SettingsSheet({ open, onOpenChange }: { open: boolean; onOpenChange: (o: boolean) => void }) {
  const res = useApi<Settings>(open ? "settings" : null)
  const [temp, setTemp] = React.useState("")
  const [forecast, setForecast] = React.useState("recorded")
  const [threshold, setThreshold] = React.useState("")
  const [outdoor, setOutdoor] = React.useState("no")
  const [dehum, setDehum] = React.useState("no")
  const [day21, setDay21] = React.useState("skip")
  const [basket, setBasket] = React.useState("stores")
  const [busy, setBusy] = React.useState(false)
  const [failed, setFailed] = React.useState<string | null>(null)
  React.useEffect(() => {
    if (!res.data) return
    setTemp(String(res.data.setPointC))
    setForecast(res.data.forecast === "live" ? "live" : "recorded")
    setThreshold(String(res.data.humidityThreshold))
    setOutdoor(res.data.outdoorIssue ? "yes" : "no")
    setDehum(res.data.dehumidifier ? "yes" : "no")
    setDay21(res.data.day21Ships ? "ships" : "skip")
    setBasket(res.data.basketNearDated ? "near" : "stores")
    setFailed(null)
  }, [res.data])

  const save = async (e: React.FormEvent) => {
    e.preventDefault()
    setBusy(true)
    setFailed(null)
    try {
      // Sent as typed, a decimal comma read as a point ("15,5" is 15.5): the API says which value is wrong.
      const num = (v: string) => Number(v.trim().replace(",", ".") || NaN)
      const switching = forecast !== res.data?.forecast
      const out = await saveSettings({ setPointC: num(temp), humidityThreshold: num(threshold), dehumidifier: dehum === "yes", outdoorIssue: outdoor === "yes", day21Ships: day21 === "ships", basketNearDated: basket === "near", forecast: forecast as Settings["forecast"] })
      // Saving re-runs the damp-air check (on the other forecast, fetched now, when that changed),
      // and a new ship rule rebuilds the stock numbers, so the SCO issues change too.
      if (out.weather?.error) {
        toast.error("The other settings are saved; the forecast did not change", { description: out.weather.error })
      } else {
        toast.success("Settings saved", {
          description: out.issues?.error || out.lots?.error
            ? "The pages use them now; the SCO issues follow at the next hourly check."
            : switching
              ? `Now using the ${out.forecast === "live" ? "live forecast" : "recorded 10 Dec forecast"}. The pages and the SCO issues follow it.`
              : "The pages and the SCO issues use them now.",
        })
      }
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
          <SheetDescription>Which forecast to use, when the air counts as damp, and which lots can still go to stores.</SheetDescription>
        </SheetHeader>
        {/* One scrolling column: the settings, then another day's numbers. */}
        <div className="min-h-0 flex-1 overflow-y-auto">
        {res.error && <ErrorState error={res.error} onRetry={res.reload} title="Could not load the settings" />}
        {/* Opened again, the form waits for the stored values: the last answer may be old, and
            a value typed before the fresh one arrived would be overwritten by it. */}
        {(res.loading || !res.data) && !res.error && <TableSkeleton rows={3} what="the settings" />}
        {res.data && !res.loading && (
          <form onSubmit={(e) => void save(e)} className="grid gap-5 p-4" noValidate data-settings>
            <div className="grid gap-2">
              <Label htmlFor="set-forecast">Weather forecast</Label>
              <Select value={forecast} onValueChange={setForecast}>
                <SelectTrigger id="set-forecast" className="w-full" aria-describedby="set-forecast-help">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="live">Live (updated every hour)</SelectItem>
                  <SelectItem value="recorded">Recorded 10 Dec forecast (for the demo)</SelectItem>
                </SelectContent>
              </Select>
              <p id="set-forecast-help" className="text-muted-foreground text-sm">
                Saving fetches it and checks for damp air again. The badge at the top says which one is in use.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-temp">Chocolate room temperature (°C)</Label>
              <Input id="set-temp" inputMode="decimal" autoComplete="off" value={temp} onChange={(e) => setTemp(e.target.value)} aria-describedby="set-temp-help" />
              <p id="set-temp-help" className="text-muted-foreground text-sm">
                0 to 30. 12 °C is the cool end of the 12 to 18 °C Callebaut gives for storing chocolate. The estimate and the sample readings use this temperature.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-threshold">Air counts as damp from (% humidity inside)</Label>
              <Input id="set-threshold" inputMode="numeric" autoComplete="off" value={threshold} onChange={(e) => setThreshold(e.target.value)} aria-describedby="set-threshold-help" />
              <p id="set-threshold-help" className="text-muted-foreground text-sm">
                40 to 95. Usually 65, the storage limit for candy. 3 hours in a row at or above it raise a damp-air issue.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-dehum">The chocolate room has a dehumidifier or air conditioning</Label>
              <Select value={dehum} onValueChange={setDehum}>
                <SelectTrigger id="set-dehum" className="w-full" aria-describedby="set-dehum-help">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="no">No (default)</SelectItem>
                  <SelectItem value="yes">Yes</SelectItem>
                </SelectContent>
              </Select>
              <p id="set-dehum-help" className="text-muted-foreground text-sm">
                Yes: a damp spell that only the forecast shows is less urgent. The plan asks you to check with your meter first. A meter reading always counts over the forecast.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-outdoor">Warn about very humid air outdoors (85% or more)</Label>
              <Select value={outdoor} onValueChange={setOutdoor}>
                <SelectTrigger id="set-outdoor" className="w-full" aria-describedby="set-outdoor-help">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="yes">Yes, as a low-priority issue</SelectItem>
                  <SelectItem value="no">No (default)</SelectItem>
                </SelectContent>
              </Select>
              <p id="set-outdoor-help" className="text-muted-foreground text-sm">
                In winter that air dries out once it is inside, so there is usually nothing to do.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-day21">Can a lot with exactly 21 days left still go to stores?</Label>
              <Select value={day21} onValueChange={setDay21}>
                <SelectTrigger id="set-day21" className="w-full" aria-describedby="set-day21-help">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="skip">No, it is too late for stores (default)</SelectItem>
                  <SelectItem value="ships">Yes, it can still go</SelectItem>
                </SelectContent>
              </Select>
              <p id="set-day21-help" className="text-muted-foreground text-sm">
                Stores want more than 21 days left on a lot. The rule does not say which way the 21st day goes.
              </p>
            </div>
            <div className="grid gap-2">
              <Label htmlFor="set-basket">Which lots can go into gift baskets?</Label>
              <Select value={basket} onValueChange={setBasket}>
                <SelectTrigger id="set-basket" className="w-full" aria-describedby="set-basket-help">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="stores">Only lots stores would take (default)</SelectItem>
                  <SelectItem value="near">Also lots with more than 14 days left</SelectItem>
                </SelectContent>
              </Select>
              <p id="set-basket-help" className="text-muted-foreground text-sm">
                Baskets go to stores too, so by default they follow the same rule.
              </p>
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
        <AnotherDay onDone={() => onOpenChange(false)} />
        </div>
      </SheetContent>
    </Sheet>
  )
}

/** Another day's numbers, to look ahead or back: kept here, off Sam's daily path, and only
 * applied with its own button, so a stray tap on a date cannot move "today". Nothing is
 * saved or changed in SCO while another day is shown; the menu has the way back to today. */
function AnotherDay({ onDone }: { onDone: () => void }) {
  const [d, setD] = React.useState(TODAY)
  return (
    <form
      className="grid gap-2 border-t p-4"
      data-another-day
      onSubmit={(e) => {
        e.preventDefault()
        if (!/^\d{4}-\d{2}-\d{2}$/.test(d)) return
        setAsOf(d)
        onDone()
      }}
    >
      <Label htmlFor="another-day">Look at another day's numbers</Label>
      <div className="grid grid-cols-[1fr_auto] gap-2">
        <Input id="another-day" type="date" value={d} onChange={(e) => setD(e.target.value)} className="min-h-12" aria-describedby="another-day-help" />
        <Button type="submit" variant="outline" className="min-h-12" disabled={d === TODAY || !d}>
          <CalendarDays aria-hidden /> Show that day
        </Button>
      </div>
      <p id="another-day-help" className="text-muted-foreground text-sm">
        Today is {day(TODAY)}. Another day shows its numbers only; calls and ticks stay with today.
      </p>
    </form>
  )
}

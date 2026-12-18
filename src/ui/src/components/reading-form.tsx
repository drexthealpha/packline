import * as React from "react"
import { zodResolver } from "@hookform/resolvers/zod"
import { CircleCheck, Droplets, Save, TriangleAlert } from "lucide-react"
import { useForm } from "react-hook-form"
import { z } from "zod"

import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Form, FormControl, FormField, FormItem, FormLabel, FormMessage } from "@/components/ui/form"
import { Input } from "@/components/ui/input"
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { api } from "@/lib/api"
import { count, hour } from "@/lib/format"

/** The warehouse's zones, as packline.zones.ZONES names them (tests/test_zones.py checks the two
 * lists agree): the storage zones first, then the dock, which holds no stock. */
export const ZONE_CHOICES = [
  { id: "CANDY", name: "Candy aisle" },
  { id: "COOKIE", name: "Cookie aisle" },
  { id: "CHOC", name: "Chocolate room" },
  { id: "DOCK", name: "Receiving dock" },
] as const

const number = (min: number, max: number, what: string) =>
  z
    .string()
    .trim()
    .refine((v) => v !== "" && /^-?\d+([.,]\d+)?$/.test(v), `${what}: a number, like ${Math.round((min + max) / 2)}.`)
    .refine((v) => Number(v.replace(",", ".")) >= min && Number(v.replace(",", ".")) <= max, `${what}: from ${min} to ${max}.`)

function schema(now: string) {
  return z.object({
    zone: z.string().min(1, "Pick the zone you measured."),
    humidity: number(0, 100, "Humidity"),
    temperature: z.union([z.literal(""), number(-40, 60, "Temperature")]),
    // The hour of the reading, warehouse time: not later than now on the pages' calendar.
    time: z
      .string()
      .regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/, "Pick the day and hour of the reading.")
      .refine((v) => v.slice(0, 13) <= now.slice(0, 13), `Not later than now, ${hour(now)}.`),
  })
}
type ReadingValues = z.infer<ReturnType<typeof schema>>

/** Sam types in a reading from a handheld humidity meter: zone, % humidity, the hour (and the
 * temperature if the meter shows it). It goes the way a sensor's reading goes (POST
 * zones/readings, marked "meter"): it counts for that zone and hour instead of the estimate,
 * and three damp hours in a row raise the zone's own SCO issue once the check has run. */
export function ReadingForm({ now, threshold, onSaved }: { now: string; threshold: number; onSaved: () => void }) {
  const form = useForm<ReadingValues>({
    resolver: zodResolver(schema(now)),
    defaultValues: { zone: "", humidity: "", temperature: "", time: now.slice(0, 16) },
  })
  const [busy, setBusy] = React.useState(false)
  const [failed, setFailed] = React.useState<string | null>(null)
  // What was saved, said under the form in the page's own flow: a message that floats over
  // the page would cover the form's fields and its button.
  const [saved, setSaved] = React.useState<{ title: string; text: string } | null>(null)
  const rh = Number(form.watch("humidity").replace(",", "."))

  const onSubmit = async (v: ReadingValues) => {
    setBusy(true)
    setFailed(null)
    setSaved(null)
    const zone = ZONE_CHOICES.find((z) => z.id === v.zone)?.name ?? v.zone
    const body = {
      zone: v.zone,
      time: v.time,
      humidity: Number(v.humidity.replace(",", ".")),
      source: "meter",
      ...(v.temperature !== "" ? { temperatureC: Number(v.temperature.replace(",", ".")) } : {}),
    }
    try {
      await api("zones/readings", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) })
    } catch (e) {
      setFailed((e as Error).message)
      setBusy(false)
      return
    }
    // The damp-air check reads it at once (SCO's KPI raises an issue for three damp hours).
    let raised = 0
    let checked = true
    try {
      raised = (await api<{ issuesRaised: number }>("humidity/check?forecast=keep", { method: "POST" })).issuesRaised ?? 0
    } catch {
      checked = false
    }
    setSaved({
      title: `Saved: ${zone}, ${Math.round(body.humidity)}% at ${hour(v.time)}.`,
      text: !checked
        ? "It counts instead of the estimate for that hour. The damp-air check could not run now; it runs every hour."
        : raised
          ? `It counts instead of the estimate for that hour. ${count(raised, "damp-air issue")} raised in SCO.`
          : "It counts instead of the estimate for that hour.",
    })
    form.reset({ zone: v.zone, humidity: "", temperature: "", time: v.time })
    setBusy(false)
    onSaved()
  }

  return (
    <div className="grid gap-3" data-reading-form>
      <Form {...form}>
        <form onSubmit={form.handleSubmit(onSubmit, () => setFailed(null))} className="grid grid-cols-[repeat(auto-fit,minmax(min(100%,12rem),1fr))] items-start gap-4" noValidate>
          <FormField
            control={form.control}
            name="zone"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Zone</FormLabel>
                <Select value={field.value} onValueChange={field.onChange}>
                  <FormControl>
                    <SelectTrigger className="w-full">
                      <SelectValue placeholder="Pick a zone" />
                    </SelectTrigger>
                  </FormControl>
                  <SelectContent>
                    {ZONE_CHOICES.map((z) => (
                      <SelectItem key={z.id} value={z.id}>
                        {z.name}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
                <FormMessage />
              </FormItem>
            )}
          />
          <FormField
            control={form.control}
            name="humidity"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Humidity, %</FormLabel>
                <FormControl>
                  <Input inputMode="decimal" placeholder="58" autoComplete="off" {...field} />
                </FormControl>
                <FormMessage />
              </FormItem>
            )}
          />
          <FormField
            control={form.control}
            name="time"
            render={({ field }) => (
              <FormItem>
                <FormLabel>Day and hour</FormLabel>
                <FormControl>
                  <Input type="datetime-local" step={3600} max={now.slice(0, 16)} {...field} />
                </FormControl>
                <FormMessage />
              </FormItem>
            )}
          />
          <FormField
            control={form.control}
            name="temperature"
            render={({ field }) => (
              <FormItem>
                <FormLabel>°C, if shown</FormLabel>
                <FormControl>
                  <Input inputMode="decimal" placeholder="12" autoComplete="off" {...field} />
                </FormControl>
                <FormMessage />
              </FormItem>
            )}
          />
          <Button type="submit" variant="outline" disabled={busy} className="sm:mt-9">
            {busy ? <Spinner /> : <Save aria-hidden />} {busy ? "Saving…" : "Save the reading"}
          </Button>
        </form>
      </Form>
      {rh >= threshold && rh <= 100 && (
        <p className="text-warning flex items-start gap-2" role="status" data-reading-damp>
          <Droplets className="mt-0.5 size-5 shrink-0" aria-hidden /> Damp: three such hours in a row raise an SCO issue for the zone.
        </p>
      )}
      <div role="status" aria-live="polite">
        {saved && (
          <p className="text-success flex items-start gap-2" data-reading-saved>
            <CircleCheck className="mt-0.5 size-5 shrink-0" aria-hidden />
            <span>
              <span className="font-medium">{saved.title}</span> <span className="text-foreground">{saved.text}</span>
            </span>
          </p>
        )}
      </div>
      {failed && (
        <Alert variant="destructive" role="alert">
          <TriangleAlert />
          <AlertTitle>The reading was not saved</AlertTitle>
          <AlertDescription>{failed} Your numbers are kept: press Save the reading to try again.</AlertDescription>
        </Alert>
      )}
    </div>
  )
}

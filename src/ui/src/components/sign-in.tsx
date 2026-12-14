import * as React from "react"
import { LogIn, Warehouse } from "lucide-react"

import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Input } from "@/components/ui/input"
import { Label } from "@/components/ui/label"
import { Spinner } from "@/components/ui/spinner"
import { signIn } from "@/lib/api"

/** Packline's own sign-in page: the IRIS user and password, checked by IRIS, which then
 * keeps the browser's session signed in. No browser login box, and no password kept here. */
export function SignIn() {
  const [user, setUser] = React.useState("")
  const [password, setPassword] = React.useState("")
  const [error, setError] = React.useState("")
  const [busy, setBusy] = React.useState(false)
  React.useEffect(() => {
    document.title = "Sign in · Packline"
  }, [])
  const submit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (busy) return
    setBusy(true)
    setError("")
    try {
      await signIn(user.trim(), password)
    } catch (err) {
      setError((err as Error).message)
      setPassword("")
    } finally {
      setBusy(false)
    }
  }
  return (
    <main id="main" className="bg-muted/40 flex min-h-dvh items-center justify-center p-4">
      <Card className="w-full max-w-sm">
        <CardHeader>
          <CardTitle className="flex items-center gap-2 text-xl">
            <Warehouse className="size-6" aria-hidden /> Packline
          </CardTitle>
          <CardDescription>Sign in with your Packline user to see today's plan.</CardDescription>
        </CardHeader>
        <CardContent>
          <form className="grid gap-4" onSubmit={(e) => void submit(e)} data-sign-in>
            <div className="grid gap-2">
              <Label htmlFor="sign-in-user">User name</Label>
              <Input id="sign-in-user" className="min-h-12" autoComplete="username" autoFocus required value={user} onChange={(e) => setUser(e.target.value)} />
            </div>
            <div className="grid gap-2">
              <Label htmlFor="sign-in-password">Password</Label>
              <Input id="sign-in-password" className="min-h-12" type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
            </div>
            {error && (
              <p role="alert" className="text-destructive">
                {error}
              </p>
            )}
            <Button type="submit" className="min-h-12" disabled={busy} data-primary>
              {busy ? <Spinner /> : <LogIn aria-hidden />} Sign in
            </Button>
          </form>
        </CardContent>
      </Card>
    </main>
  )
}

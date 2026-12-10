import * as React from "react"

/** Supplier calls Sam logged, kept in this browser (a note to self, not SCO data). */
const KEY = "packline.calls"

function read(): Record<string, string> {
  try {
    return JSON.parse(localStorage.getItem(KEY) ?? "{}")
  } catch {
    return {}
  }
}

const listeners = new Set<() => void>()

export function logCall(supplierId: string, when = new Date().toISOString()) {
  const all = read()
  all[supplierId] = when
  try {
    localStorage.setItem(KEY, JSON.stringify(all))
  } catch {
    /* storage blocked: the toast still confirms it */
  }
  listeners.forEach((l) => l())
}

export function unlogCall(supplierId: string) {
  const all = read()
  delete all[supplierId]
  try {
    localStorage.setItem(KEY, JSON.stringify(all))
  } catch {
    /* ignore */
  }
  listeners.forEach((l) => l())
}

export function useCalls(): Record<string, string> {
  const [calls, setCalls] = React.useState(read)
  React.useEffect(() => {
    const l = () => setCalls(read())
    listeners.add(l)
    return () => {
      listeners.delete(l)
    }
  }, [])
  return calls
}

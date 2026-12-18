import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { ThemeProvider } from "next-themes"

import App from "./App"
import "./index.css"

// "Back to Packline" on the IRIS BI dashboard adds the viewer's own settings to the address
// (NOBORDER, NOMODIFY, NOTITLE, WORKLISTS): they mean nothing here, so the address drops them.
{
  const q = new URLSearchParams(window.location.search)
  const zen = ["NOBORDER", "NOMODIFY", "NOTITLE", "WORKLISTS"].filter((k) => q.has(k))
  if (zen.length) {
    zen.forEach((k) => q.delete(k))
    const rest = q.toString()
    window.history.replaceState(null, "", window.location.pathname + (rest ? `?${rest}` : "") + window.location.hash)
  }
}

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <ThemeProvider attribute="class" defaultTheme="system" enableSystem storageKey="packline.theme" disableTransitionOnChange>
      <App />
    </ThemeProvider>
  </StrictMode>,
)

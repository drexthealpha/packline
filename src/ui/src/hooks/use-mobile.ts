import * as React from "react"

/** Below 48rem of the page's own text size the sidebar folds into the menu and tables become
 * cards. In rem, not px: with 200% text a 768 px window is 24rem wide, so it reflows as a phone
 * does instead of scrolling sideways (WCAG 1.4.4 and 1.4.10; screen check U5 R13 at 768 px). */
const MOBILE_REM = 48

function narrow() {
  const rem = parseFloat(getComputedStyle(document.documentElement).fontSize) || 16
  return window.innerWidth < MOBILE_REM * rem
}

export function useIsMobile() {
  const [isMobile, setIsMobile] = React.useState<boolean | undefined>(undefined)

  React.useEffect(() => {
    const onChange = () => setIsMobile(narrow())
    const mql = window.matchMedia(`(max-width: ${MOBILE_REM * 16 - 1}px)`)
    mql.addEventListener("change", onChange)
    window.addEventListener("resize", onChange)
    // A change of text size changes the page's height, not the window: watched here.
    const ro = new ResizeObserver(onChange)
    ro.observe(document.documentElement)
    onChange()
    return () => {
      mql.removeEventListener("change", onChange)
      window.removeEventListener("resize", onChange)
      ro.disconnect()
    }
  }, [])

  return !!isMobile
}

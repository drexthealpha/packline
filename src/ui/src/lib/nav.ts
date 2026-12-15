import type { LucideIcon } from "lucide-react"
import { CalendarCheck, CloudRain, Package, ShoppingCart, TriangleAlert, Truck, Wrench } from "lucide-react"

/** Every page, in the order Sam works through them on Monday. */
export const PAGES: { path: string; title: string; icon: LucideIcon; question: string }[] = [
  { path: "/", title: "Plan", icon: CalendarCheck, question: "What do I do first?" },
  { path: "/suppliers", title: "Suppliers", icon: Truck, question: "Whom do I call?" },
  { path: "/lots", title: "Lots", icon: Package, question: "Which lot do I pack, what do I pull?" },
  { path: "/weather", title: "Weather", icon: CloudRain, question: "When does damp air come?" },
  { path: "/orders", title: "Orders", icon: ShoppingCart, question: "Which store orders are late?" },
  { path: "/issues", title: "Issues", icon: TriangleAlert, question: "What did Packline raise in SCO?" },
]

/** The page for IT, kept off Sam's pages: what the hourly weather check logged, by kind, and
 * the forecast feed's technical details. Linked at the foot of the menu, with no number key. */
export const IT_PAGE = { path: "/it", title: "For IT", icon: Wrench, question: "Why did the weather check fail?" }

export function pageFor(pathname: string) {
  if (pathname === IT_PAGE.path) return IT_PAGE
  return PAGES.find((p) => p.path !== "/" && pathname.startsWith(p.path)) ?? PAGES[0]
}

/** A path one of the routes in App.tsx answers; anything else is the no-such-page screen. */
export function knownPath(pathname: string) {
  return /^\/(?:suppliers(?:\/[^/]+(?:\/call)?)?|lots(?:\/[^/]+)?|weather|orders|issues|settings|it)?$/.test(pathname)
}

/** The tab title and the last crumb: the page's title, or "No such page". */
export function titleFor(pathname: string) {
  return knownPath(pathname) ? pageFor(pathname).title : "No such page"
}

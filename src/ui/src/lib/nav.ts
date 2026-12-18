import type { LucideIcon } from "lucide-react"
import { CalendarCheck, CloudRain, Monitor, Package, ShoppingCart, TriangleAlert, Truck, Wrench } from "lucide-react"

/** Every page, in the order Sam works through them on Monday. The menu shows the first five;
 * Issues (what Packline raised in SCO) sits under the menu's quieter "More", with Settings and
 * For IT, so Sam's menu holds only the pages he works from. */
export const PAGES: { path: string; title: string; icon: LucideIcon; question: string; more?: true }[] = [
  { path: "/", title: "Plan", icon: CalendarCheck, question: "What do I do first?" },
  { path: "/suppliers", title: "Suppliers", icon: Truck, question: "Whom do I call?" },
  { path: "/lots", title: "Lots", icon: Package, question: "Which lot do I pack, what do I pull?" },
  { path: "/weather", title: "Weather", icon: CloudRain, question: "When does damp air come?" },
  { path: "/orders", title: "Orders", icon: ShoppingCart, question: "Which store orders are late?" },
  { path: "/issues", title: "Issues", icon: TriangleAlert, question: "What did Packline raise in SCO?", more: true },
]

/** The pages in the menu itself, and those under its "More". */
export const MAIN_PAGES = PAGES.filter((p) => !p.more)
export const MORE_PAGES = PAGES.filter((p) => p.more)

/** The page for IT, kept off Sam's pages: what the hourly weather check logged, by kind, and
 * the forecast feed's technical details. Linked at the foot of the menu, with no number key. */
export const IT_PAGE = { path: "/it", title: "For IT", icon: Wrench, question: "Why did the weather check fail?" }

/** The warehouse dashboard's phone page: the IRIS BI dashboard opens it on a phone. */
export const WAREHOUSE_PAGE = { path: "/warehouse", title: "Warehouse dashboard", icon: Monitor, question: "How does the warehouse stand today?" }

export function pageFor(pathname: string) {
  if (pathname === IT_PAGE.path) return IT_PAGE
  if (pathname === WAREHOUSE_PAGE.path) return WAREHOUSE_PAGE
  return PAGES.find((p) => p.path !== "/" && pathname.startsWith(p.path)) ?? PAGES[0]
}

/** A path one of the routes in App.tsx answers; anything else is the no-such-page screen. */
export function knownPath(pathname: string) {
  return /^\/(?:suppliers(?:\/[^/]+(?:\/call)?)?|lots(?:\/[^/]+)?|weather|orders|issues|settings|it|warehouse)?$/.test(pathname)
}

/** The tab title and the last crumb: the page's title, or "No such page". */
export function titleFor(pathname: string) {
  return knownPath(pathname) ? pageFor(pathname).title : "No such page"
}

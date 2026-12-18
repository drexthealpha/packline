import { Monitor, Warehouse } from "lucide-react"

import { PageHeader } from "@/components/page-header"
import { ErrorState, Loading } from "@/components/states"
import { BI_DASHBOARD, useBoard } from "@/lib/api"
import { BandsChart } from "@/pages/lots"
import { BiTiles } from "@/pages/monday"
import { OtifChart } from "@/pages/suppliers"

/** The warehouse dashboard (Task 4) on a phone: the IRIS BI dashboard is laid out for a laptop,
 * so on a small screen its link opens this page, with the same figures read from the same KPI
 * (GET /bi) and the two breakdowns Sam acts on. The IRIS BI dashboard stays one tap away. */
export default function WarehousePage() {
  const { data: b, error, loading, reload } = useBoard()
  return (
    <div className="grid grid-cols-1 gap-6">
      <PageHeader icon={Warehouse} title="Warehouse dashboard" description="The dashboard's figures, laid out for a phone." />
      <a href={`${BI_DASHBOARD}&FULL=1`} className="inline-flex min-h-12 items-center gap-1.5 underline underline-offset-4" data-bi-full>
        <Monitor className="size-5" aria-hidden /> The IRIS BI dashboard (laid out for a laptop)
      </a>
      <BiTiles always />
      {error && <ErrorState error={error} onRetry={reload} />}
      {loading && !b && <Loading what="the board" tiles={0} cards={2} />}
      {b && <OtifChart suppliers={b.suppliers} brief />}
      {b && <BandsChart b={b} />}
    </div>
  )
}

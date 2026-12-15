/// Packline's today, one place for every page, KPI, cube and issue. By default the contest's
/// snapshot, Fri 11 Dec 2026 (the data's last day). The setting ^Packline("AsOf") holds either
/// a date like 2026-12-11 or "clock": the server's own date, so Packline runs on a real
/// calendar (./setup.sh --today sets it).
Class Packline.Today
{

Parameter SNAPSHOT = "2026-12-11";

/// Today as YYYY-MM-DD.
ClassMethod Date() As %String
{
    set v = $get(^Packline("AsOf"), ..#SNAPSHOT)
    quit:v="clock" $zdate(+$horolog, 3)
    quit $select(v = "": ..#SNAPSHOT, 1: v)
}

/// 1 when today follows the server's clock (^Packline("AsOf") = "clock").
ClassMethod Clock() As %Boolean
{
    quit $get(^Packline("AsOf")) = "clock"
}

}

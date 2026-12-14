"""Dates, times, numbers and counts the way a person reads them on the board.

The board's sentences are read by people, so no ISO dates, no "PO(s)", no ">=":
  day("2026-12-15")                               -> "Tue 15 Dec"     (the data's year)
  day("2028-01-14")                               -> "Fri 14 Jan 2028" (any other year)
  span("2026-12-10T07:00", "2026-12-10T09:00")    -> "Thu 10 Dec, 07:00-09:00"
  span("2026-12-10T21:00", "2026-12-11T10:00")    -> "Thu 10 Dec 21:00 to Fri 11 Dec 10:00"
  num(5091.0)                                     -> "5,091"
  count(3, "open PO")                             -> "3 open POs"
"""
from datetime import timedelta

from .dates import to_date, to_datetime


# The year dates are read in: the data's year (the snapshot of Fri 11 Dec 2026), not the
# clock's, so a reviewer in January still reads "Tue 15 Dec" for this week's POs.
THIS_YEAR = 2026


def day(value, this_year=None):
    """The year is left out only for dates in the data's year."""
    d = to_date(value)
    if not d:
        return "no date"
    year = "" if d.year == (this_year or THIS_YEAR) else f" {d.year}"
    return f"{d:%a} {d.day} {d:%b}{year}"


def at(value):
    """'2026-12-10T07:00' -> 'Thu 10 Dec, 07:00'."""
    t = to_datetime(value)
    return f"{day(t)}, {t:%H:%M}"


def hour_after(value):
    """A spell's "end" is the start of its last damp hour; it lasts until one hour later."""
    return (to_datetime(value) + timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M")


def span(start, end):
    a, b = to_datetime(start), to_datetime(end)
    if a.date() == b.date():
        return f"{day(a)}, {a:%H:%M}-{b:%H:%M}"
    return f"{day(a)} {a:%H:%M} to {day(b)} {b:%H:%M}"


def num(value, places=0):
    """Thousands separators; whole numbers lose their '.0'."""
    v = float(value)
    if places == 0 or v == int(v):
        return f"{round(v):,}"
    return f"{v:,.{places}f}".rstrip("0").rstrip(".")


def pct(value):
    """A share of a count, the one way every page and the BI dashboard show it: one decimal
    (1,989 of 2,455 PO lines: "81.0%"). Odds and humidity readings stay whole percents."""
    return f"{float(value):,.1f}%"


def count(n, noun, plural=None):
    """count(1, "lot") -> "1 lot"; count(8, "lot") -> "8 lots"; count(2, "delivery") -> "2 deliveries"."""
    n = round(float(n))
    if n == 1:
        return f"1 {noun}"
    if plural is None:
        plural = noun[:-1] + "ies" if noun.endswith("y") and noun[-2:-1] not in "aeiou" else noun + "s"
    return f"{n:,} {plural}"


def money(value):
    return f"${float(value):,.2f}"


def money0(value):
    """Whole dollars: money0(344561.0) -> "$344,561"."""
    return f"${round(float(value)):,}"

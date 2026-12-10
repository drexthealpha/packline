"""Date parsing that accepts what both the CSV files and IRIS SQL hand back."""
from datetime import date, datetime, timedelta

# $HOROLOG day 0 is 31 Dec 1840.
_H_EPOCH = date(1840, 12, 31)


def to_date(value):
    """'2026-12-11', '2026-12-11 09:00:00', '2026-12-11T09:00', a $H day number,
    a date or a datetime -> date. Empty -> None."""
    if value is None:
        return None
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    if isinstance(value, (int, float)):
        return _H_EPOCH + timedelta(days=int(value))
    text = str(value).strip()
    if not text:
        return None
    if text.isdigit():
        return _H_EPOCH + timedelta(days=int(text))
    return date.fromisoformat(text[:10])


def to_datetime(value):
    if value is None:
        return None
    if isinstance(value, datetime):
        return value
    text = str(value).strip()
    if not text:
        return None
    if len(text) == 10 or text.isdigit():
        d = to_date(text)
        return datetime(d.year, d.month, d.day)
    return datetime.fromisoformat(text.replace(" ", "T")[:19])


def to_number(value):
    if value is None or str(value).strip() == "":
        return 0.0
    return float(value)

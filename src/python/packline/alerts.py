"""Damp-air alert state for one location at one hour.

Each row's level is its inside humidity, inRH (see weather.py: outdoor air at the
warehouse's own temperature).

States:
  NoData      no reading for the current hour (a missing value never raises an alert)
  Normal      below the threshold
  Pending     at or above the threshold, but for fewer than `for_hours` hours so far
  Alerting    at or above the threshold for `for_hours` hours or more
  Recovering  back below the threshold, less than `keep_hours` after an alert ended
Forecast hours are judged the same way, so the board can say "Alerting from 02:00".
"""
FOR_HOURS = 3
KEEP_HOURS = 2


KEY = "inRH"


def state_at(rows, now, threshold, for_hours=FOR_HOURS, keep_hours=KEEP_HOURS):
    """rows: [{"time": "YYYY-MM-DDTHH:MM", "inRH": int|None}] sorted by time. now: same format."""
    upto = [r for r in rows if r["time"] <= now]
    if not upto or upto[-1]["time"] != now or upto[-1].get(KEY) is None:
        return {"state": "NoData", "since": None}
    run = 0
    for r in reversed(upto):
        if r.get(KEY) is not None and r[KEY] >= threshold:
            run += 1
        else:
            break
    if run >= for_hours:
        return {"state": "Alerting", "since": upto[-run]["time"], "hours": run}
    if run > 0:
        return {"state": "Pending", "since": upto[-run]["time"], "hours": run}
    # Below now: did an alert end in the last keep_hours hours?
    high = lambda r: r.get(KEY) is not None and r[KEY] >= threshold
    i, below = len(upto) - 1, 0
    while i >= 0 and not high(upto[i]):
        below, i = below + 1, i - 1
    run_before = 0
    while i >= 0 and high(upto[i]):
        run_before, i = run_before + 1, i - 1
    if run_before >= for_hours and below <= keep_hours:
        return {"state": "Recovering", "since": upto[len(upto) - below]["time"]}
    return {"state": "Normal", "since": None}


def timeline(rows, threshold, for_hours=FOR_HOURS, keep_hours=KEEP_HOURS):
    """The state at every hour, collapsed into runs: [{"state", "from", "to"}]."""
    out = []
    for r in rows:
        s = state_at(rows, r["time"], threshold, for_hours, keep_hours)["state"]
        if out and out[-1]["state"] == s:
            out[-1]["to"] = r["time"]
        else:
            out.append({"state": s, "from": r["time"], "to": r["time"]})
    return out

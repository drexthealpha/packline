"""Offline stand-in for the two NWS calls Packline makes, for runs without internet.

Serves the recorded responses in tests/fixtures/ on the same paths:
  /points/{lat},{lon}                       -> the recorded point, forecastHourly pointing back here
  /gridpoints/{office}/{x},{y}/forecast/hourly -> the recorded hourly forecast
The forecast, recorded on Thu 10 Dec from 06:00, is replayed against the contest's week:
moved by whole days so that it starts on Fri 11 Dec, the contest's today (same hours of the
day, so the night-time damp stays at night), whatever the computer's clock says. Packline's
recorded-weather "now" is Fri 11 Dec, 07:00 (packline.weather.CONTEST_NOW).
A path that starts with /later/{n} answers with the forecast moved n hours more, to try an
hour change (the forecast moves by an hour):
  RecordedURL = http://weather-mock:8080/later/1  (the setting of the production's
  Packline.Integration.BO.WeatherOperation)
Standard library only:  python3 mock/weather_mock.py [--port 8080] [--no-shift]
"""
import argparse
import json
import os
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "..", "tests", "fixtures")
POINTS = "nws-points-2026-12-10.json"
HOURLY = "nws-hourly-ctp-109-38-2026-12-10.json"


def load(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return json.load(f)


CONTEST_DAY = date(2026, 12, 11)   # the contest's today, as the organiser allows


def shifted(payload, later=0, day=CONTEST_DAY):
    """Move every period by whole days so that the first one falls on `day` (same hour of the
    day, same UTC offset), then by `later` hours."""
    periods = payload["properties"]["periods"]
    first = datetime.fromisoformat(periods[0]["startTime"])
    delta = timedelta(days=(day - first.date()).days, hours=later)
    out = json.loads(json.dumps(payload))
    for p in out["properties"]["periods"]:
        for key in ("startTime", "endTime"):
            p[key] = (datetime.fromisoformat(p[key]) + delta).isoformat()
    return out


def make_handler(shift):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.split("?")[0]
            host = self.headers.get("Host", "localhost")
            later, parts = 0, path.split("/")
            if len(parts) > 3 and parts[1] == "later" and parts[2].lstrip("-").isdigit():
                later, path = int(parts[2]), "/" + "/".join(parts[3:])
            if path.startswith("/points/"):
                body = load(POINTS)
                body["properties"]["forecastHourly"] = f"http://{host}/gridpoints/CTP/109,38/forecast/hourly"
            elif path.startswith("/gridpoints/") and path.endswith("/forecast/hourly"):
                body = load(HOURLY)
                if shift:
                    body = shifted(body, later=later)
            else:
                self.send_error(404)
                return
            data = json.dumps(body).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/geo+json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, fmt, *args):
            pass
    return Handler


def serve(port=8080, shift=True):
    return ThreadingHTTPServer(("0.0.0.0", port), make_handler(shift))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--no-shift", action="store_true")
    a = ap.parse_args()
    print(f"weather mock on :{a.port}", flush=True)
    serve(a.port, not a.no_shift).serve_forever()

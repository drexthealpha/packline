"""Offline stand-in for the two NWS calls Packline makes, for runs without internet.

Serves the recorded responses in tests/fixtures/ on the same paths:
  /points/{lat},{lon}                       -> the recorded point, forecastHourly pointing back here
  /gridpoints/{office}/{x},{y}/forecast/hourly -> the recorded hourly forecast
The forecast is moved in time so that its first hour is the current hour, which keeps
the recorded damp spells in the future, where the humidity check looks for them.
A path that starts with /later/{n} answers as the mock will n hours from now, to try an
hour change (the forecast moves by an hour) without waiting:
  ^Packline("WeatherBase") = "http://weather-mock:8080/later/1"
Standard library only:  python3 mock/weather_mock.py [--port 8080] [--no-shift]
"""
import argparse
import json
import os
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "..", "tests", "fixtures")
POINTS = "nws-points-2026-12-10.json"
HOURLY = "nws-hourly-ctp-109-38-2026-12-10.json"


def load(name):
    with open(os.path.join(FIXTURES, name), encoding="utf-8") as f:
        return json.load(f)


def shifted(payload, now=None, later=0):
    """Move every period so the first one starts at the current hour (same UTC offset)."""
    periods = payload["properties"]["periods"]
    first = datetime.fromisoformat(periods[0]["startTime"])
    now = ((now or datetime.now(timezone.utc)) + timedelta(hours=later)).astimezone(first.tzinfo)
    delta = now.replace(minute=0, second=0, microsecond=0) - first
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

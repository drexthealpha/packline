"""Error stats for the production (InterSystems Ideas DPI-I-772): errors counted by kind."""
from packline import errstats

FETCH = ("ERROR #5002: ObjectScript error: <PYTHON EXCEPTION> *<class 'urllib.error.URLError'>: "
         "<urlopen error [Errno -2] Name or service not known>")


def test_texts_that_differ_only_in_numbers_ids_and_addresses_are_one_kind():
    a = errstats.kind("fetch http://weather-mock:8080/x timed out after 20 s, upload 9f8e7d6c-12ab")
    b = errstats.kind("fetch https://api.weather.gov/y timed out after 15 s, upload 0a1b2c3d-99ff")
    assert a == b == "fetch <url> timed out after # s, upload <id>"
    # Error codes are kept: another code is another kind.
    assert errstats.kind("ERROR #5001: x") != errstats.kind("ERROR #5002: x")
    assert errstats.kind("[Errno -2] y") != errstats.kind("[Errno 111] y")


def test_label_drops_the_iris_wrapping():
    assert errstats.label(FETCH) == ("URLError: <urlopen error [Errno -2] Name or service not known>", "5002")
    assert errstats.label("plain text") == ("plain text", None)


def test_stats_group_by_component_and_kind_errors_first():
    s = errstats.stats([
        {"component": "Packline.HumidityService", "type": "error", "text": FETCH, "time": "2026-12-10 12:00:12"},
        {"component": "Packline.HumidityService", "type": "error", "text": FETCH, "time": "2026-12-10 11:00:12"},
        {"component": "Ens.ScheduleService", "type": "warning", "text": "1 open user transaction found", "time": "2026-12-09 13:41:51"},
        {"component": "Bulk Upload Process Job", "type": "error", "text": "file 7 refused", "time": "2026-12-11 08:00:00"},
    ], messages=120, errored=1)
    assert [(g["component"], g["count"]) for g in s["groups"]] == [
        ("Packline.HumidityService", 2), ("Bulk Upload Process Job", 1), ("Ens.ScheduleService", 1)]
    g = s["groups"][0]
    assert (g["first"], g["last"], g["code"]) == ("2026-12-10 11:00:12", "2026-12-10 12:00:12", "5002")
    assert (s["errors"], s["warnings"], s["errorKinds"]) == (3, 1, 2)
    assert s["text"] == ("3 errors logged in 7 days (2 kinds), 1 warning."
                         " Separately, 1 of 120 messages inside SCO's production failed.")
    assert errstats.stats([], 9)["text"] == ("No errors logged in 7 days, 0 warnings."
                                             " Separately, all 9 messages inside SCO's production went through.")
    assert "0 of" not in errstats.stats([{"component": "x", "type": "error", "text": FETCH}], 15)["text"]


def test_said_is_a_plain_sentence_without_the_raw_text():
    assert errstats.said(FETCH) == "Weather site did not answer, so the last forecast was kept."
    assert errstats.said("<urlopen error [Errno 111] Connection refused>").startswith("Weather site did not answer")
    # The pipeline's HTTP operation (EnsLib.HTTP.OutboundAdapter) words a failed fetch its own way.
    assert errstats.said("ERROR #6059: Unable to open TCP/IP socket to server 127.0.0.1:1").startswith("Weather site did not answer")
    assert errstats.said("ERROR #6085: Unable to write to socket with SSL/TLS configuration 'Packline'").startswith("Weather site")
    assert errstats.said("ERROR #5001: HTTP 503 from api.weather.gov/points/40.1,-77.2").startswith("Weather site")
    assert errstats.said("1 open user transaction found; committing before EnQueue(3)").startswith("SCO's scheduler")
    other = errstats.said("ERROR #5001: <UNDEFINED>x+3^y", "Bulk Upload Process Job")
    assert other == "Bulk Upload Process Job logged a problem. Details are in the API."
    s = errstats.stats([{"component": "Packline.HumidityService", "type": "error", "text": FETCH}])
    assert s["groups"][0]["said"].startswith("Weather site") and "URLError" in s["groups"][0]["label"]


def test_weather_check_says_in_sams_words_whether_the_damp_air_warning_is_current():
    """The error counts, read for Sam's decision: no failed fetch, failures since the last
    forecast came in (the warning rests on an older forecast: press the button, then tell IT),
    or failures the latest fetch has put right. Only the hourly weather service counts."""
    fail = lambda t: {"component": errstats.WEATHER_SERVICE, "type": "error", "text": FETCH, "time": t}
    other = {"component": "Bulk Upload Process Job", "type": "error", "text": "x", "time": "2026-12-10 13:00:00"}
    ok = errstats.weather_check([other], "2026-12-10T12:00:00Z")
    assert ok["state"] == "working" and ok["text"] == (
        "Working: every weather check in the last 7 days got the forecast, so the damp-air warning is current.")
    now = errstats.weather_check([fail("2026-12-10 11:00:12"), fail("2026-12-10 12:00:12"), fail("2026-12-10 13:00:12")],
                                 "2026-12-10T11:30:00Z")
    assert (now["state"], now["inRow"], now["failed"]) == ("failing", 2, 3)
    assert now["text"] == ("Not working: the last 2 weather checks could not get the forecast, so the damp-air warning "
                           "uses an older forecast. Press Check the forecast now; if it fails again, tell IT.")
    back = errstats.weather_check([fail("2026-12-10 11:00:12"), fail("2026-12-10 12:00:12")], "2026-12-10T13:00:05Z")
    assert back["state"] == "recovered" and back["text"].startswith("Working: 2 weather checks failed in the last 7 days, but the latest")
    # No forecast fetched yet and a failure: failing, never "current".
    assert errstats.weather_check([fail("2026-12-10 11:00:12")], None)["state"] == "failing"
    assert errstats.stats([fail("2026-12-10 11:00:12")], fetched="2026-12-10T12:00:00Z")["weatherCheck"]["state"] == "recovered"

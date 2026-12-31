#!/usr/bin/env python3
"""tools/weather/weather_warnings.py on answers cut from real ones (fixtures/weather_warnings, 25 December 2026). Asks nobody.

    python3 -B tools/dev/weather_warnings_cases.py        last line: WEATHER_WARNINGS RESULT PASS|FAIL
    ARM=all ...                                           each fault below must fail its own case
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "..", "weather", "weather_warnings.py")
FIX = os.path.join(HERE, "fixtures", "weather_warnings")
spec = importlib.util.spec_from_file_location("weather_warnings", TOOL)
W = importlib.util.module_from_spec(spec)
spec.loader.exec_module(W)
NOW = W.ms("2026-12-25T08:30:00+00:00")
asked, fails = [], []


def read(name):
    with open(os.path.join(FIX, name), "rb") as f:
        return f.read()


def fetch(url, seconds=20):
    asked.append(url)
    if "atom-" in url:
        return read(url.rsplit("atom-", 1)[1] + ".atom")
    if "weather.gov" in url:
        return read("nws.json")
    if "/f/wfs" in url:
        return read("wmo.json")
    if url.endswith("02-3988e2c1beb9b7871fe1f9bcf9a1c48.xml"):
        return read("alert.xml")
    raise OSError("curl exit 22: 404")


W.fetch = fetch


def check(name, got, want):
    if got != want:
        fails.append(name)
    print("  %s %s%s" % ("ok  " if got == want else "FAIL", name, "" if got == want else ": %r, wanted %r" % (got, want)))


def said(zone, lat, lon, known=None):
    answer, alerts = W.ask(zone, lat, lon, known or {}, NOW)
    return [(w["level"], w["type"], w["title"], w["toMs"]) for w in answer["warnings"]], alerts


def cases():
    fog = [(2, "fog", "Fog warning", W.ms("2026-12-26T06:00:00+00:00"))]
    check("code: two pieces are one, the worse level; over, cancelled and next door are left out", said("Europe/Berlin", 53.95, 12.35)[0], fog)
    check("code: a place in no region of the feed", said("Europe/Berlin", 48.14, 11.58)[0], [])
    check("alias: a NUTS code finds its region", [w[1] for w in said("Europe/Sofia", 41.58, 24.7)[0]], ["rain"])
    check("alias: and only that one", said("Europe/Sofia", 42.7, 23.32)[0], [])
    check("shape: inside", [w[1] for w in said("Europe/Oslo", 63.9, 9.3)[0]], ["wind"])
    check("shape: outside", said("Europe/Oslo", 59.91, 10.75)[0], [])
    check("us: the weather's end, not the message's; a cancelled one and one of another kind are left out",
          said("America/Los_Angeles", 41.7558, -124.2026)[0], [(1, "wind", "Wind Advisory", W.ms("2026-12-26T04:00:00-08:00"))])
    del asked[:]
    got, alerts = said("America/Bogota", 4.71, -74.07)
    check("wmo: the alert's own time and English; one whose file is gone keeps the map's words", got,
          [(3, "fire", "Fire danger warning", W.ms("2026-12-25T11:00:00-05:00")), (2, "wind", "Wind warning", None), (1, "other", "X", None)])
    check("wmo: latitude first", "POINT%284.71%20-74.07%29" in asked[0], True)
    check("wmo: a path that leaves the folder is not asked", [u for u in asked if "passwd" in u], [])
    del asked[:]
    said("America/Bogota", 4.71, -74.07, alerts)
    check("wmo: an alert is read once", [u for u in asked if "3988e2c1" in u], [])
    for name, kind in {"Coastal Flood Warning": "flood", "Coastalevent": "coastal", "cold wave": "cold", "VENT DE SABLE": "dust", "HeavySnow Advisory": "ice_or_snow",
                       "Snow-ice": "ice_or_snow", "Hujan Lebat dan Petir": "thunder", "Tropical Cyclone": "cyclone", "Winter Storm Watch": "ice_or_snow",
                       "Other dangers": "other", "High-temperature": "heat", "Low-temperature": "cold", "Forest-fire": "fire", "Severe weather": "other",
                       "Wind and waves warning": "wind", "Rainwarning": "rain"}.items():
        check("name: " + name, W.typed(name)[0], kind)
    # The program itself: a curl that fails, on a cache that holds something.
    with tempfile.TemporaryDirectory() as d:
        with open(d + "/curl", "w") as f:
            f.write("#!/bin/sh\necho 'curl: (6) no such host' >&2\nexit 6\n")
        os.chmod(d + "/curl", 0o755)
        with open(d + "/cache.json", "w") as f:
            f.write("{}")
        p = subprocess.run([sys.executable, "-I", TOOL, "Europe/Berlin", "53.95", "12.35", d + "/cache.json"], capture_output=True, text=True,
                           env=dict(os.environ, PATH=d + ":" + os.environ["PATH"]))
        with open(d + "/cache.json") as f:
            check("offline: it says why and leaves the cache", (p.returncode, "no such host" in p.stderr, f.read()), (1, True, "{}"))


ARMS = {
    "coarse": ("a region is its first ring's box", "code: a place in no", lambda: setattr(W, "codes_at", lambda *a: {"DE027", "DE313"})),
    "nopieces": ("pieces stay pieces", "code: two pieces", lambda: setattr(W, "merged", lambda ws, now: [w for w in ws if (w["toMs"] or now + 1) > now])),
    "lonfirst": ("a shape is read longitude first", "shape: inside", lambda: setattr(W, "crosses", lambda r, x, y, c=W.crosses: c(r, y, x))),
    "noalias": ("other names are unknown", "alias: a NUTS", lambda: setattr(W, "codes_at", lambda a, o, b, c=W.codes_at: c(a, o, dict(b, aliases={})))),
    "maptime": ("the alert is never read", "wmo: the alert's own", lambda: setattr(W, "alert", lambda p: (_ for _ in ()).throw(OSError("x")))),
}
arm = os.environ.get("ARM", "")
if arm == "all":
    bad = 0
    for a in ARMS:
        out = subprocess.run([sys.executable, "-B", __file__], env=dict(os.environ, ARM=a), capture_output=True, text=True).stdout.strip().split("\n")[-1]
        print(out)
        bad += "as it must" not in out
    print("WEATHER_WARNINGS ARMS RESULT " + ("FAIL" if bad else "PASS"))
    sys.exit(bool(bad))
if arm:
    ARMS[arm][2]()
cases()
if arm:
    hit = any(f.startswith(ARMS[arm][1]) for f in fails)
    print("ARM %s: %s" % (arm, "failed as it must" if hit else "did NOT fail on '%s'" % ARMS[arm][1]))
    sys.exit(not hit)
print("WEATHER_WARNINGS RESULT " + ("FAIL" if fails else "PASS"))
sys.exit(bool(fails))

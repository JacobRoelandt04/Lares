#!/usr/bin/env python3
"""The official weather warnings that hold at one place, from whoever answers for it, without a key.

    weather_warnings.py <time zone> <lat> <lon> <cache file>

The zone is the place's own, as Open-Meteo names it: it says the country, and the country says whom to ask.

    MeteoAlarm    the countries of FEEDS. One feed per country, so only the country is told. A warning says where it holds with a shape or with
                  a region's code; the codes' shapes are meteoalarm_regions.json (tools/dev/weather_regions.py bakes it).
    the NWS       the zones of the United States. It answers for a point.
    the WMO       everywhere else: the map behind severeweather.wmo.int answers for a point with the alerts that cover it. Only WHICH alerts:
                  its times are eight hours off (its server's own zone) and its names are in the sender's language. What an alert says comes
                  from the alert itself, a file that never changes, so it is read once and kept in the cache file.

Prints { "source", "warnings": [ { level 1..3, type, title, text, fromMs, toMs } ] }, the worst first, in the shape of WeatherModel's
`warnings`, and writes the same with `savedAtMs` to the cache file. When a service does not answer it says why on stderr, ends with 1 and leaves the
cache alone. Everything goes through `curl`, so a probe's stand-in on PATH holds.
"""
import datetime
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import xml.etree.ElementTree as ET

AGENT = "lares-weather/0.1"
REGIONS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "meteoalarm_regions.json")
NEAR = 6                # thousandths of a degree: how far beside a simplified border a place may fall
MOST_ALERTS = 8         # of the WMO's, the worst first

FEEDS = {
    "Africa/Ceuta": "spain", "Arctic/Longyearbyen": "norway", "Asia/Famagusta": "cyprus", "Asia/Jerusalem": "israel", "Asia/Nicosia": "cyprus",
    "Atlantic/Azores": "portugal", "Atlantic/Canary": "spain", "Atlantic/Madeira": "portugal", "Atlantic/Reykjavik": "iceland",
    "Europe/Amsterdam": "netherlands", "Europe/Andorra": "andorra", "Europe/Athens": "greece", "Europe/Belgrade": "serbia",
    "Europe/Berlin": "germany", "Europe/Bratislava": "slovakia", "Europe/Brussels": "belgium", "Europe/Bucharest": "romania",
    "Europe/Budapest": "hungary", "Europe/Busingen": "germany", "Europe/Chisinau": "moldova", "Europe/Copenhagen": "denmark",
    "Europe/Dublin": "ireland", "Europe/Helsinki": "finland", "Europe/Kiev": "ukraine", "Europe/Kyiv": "ukraine", "Europe/Lisbon": "portugal",
    "Europe/Ljubljana": "slovenia", "Europe/London": "united-kingdom", "Europe/Luxembourg": "luxembourg", "Europe/Madrid": "spain",
    "Europe/Malta": "malta", "Europe/Mariehamn": "finland", "Europe/Monaco": "france", "Europe/Oslo": "norway", "Europe/Paris": "france",
    "Europe/Podgorica": "montenegro", "Europe/Prague": "czechia", "Europe/Riga": "latvia", "Europe/Rome": "italy", "Europe/San_Marino": "italy",
    "Europe/Sarajevo": "bosnia-herzegovina", "Europe/Skopje": "republic-of-north-macedonia", "Europe/Sofia": "bulgaria",
    "Europe/Stockholm": "sweden", "Europe/Tallinn": "estonia", "Europe/Uzhgorod": "ukraine", "Europe/Vaduz": "switzerland",
    "Europe/Vatican": "italy", "Europe/Vienna": "austria", "Europe/Vilnius": "lithuania", "Europe/Warsaw": "poland", "Europe/Zagreb": "croatia",
    "Europe/Zaporozhye": "ukraine", "Europe/Zurich": "switzerland",
}
US = re.compile(r"^(America/(New_York|Detroit|Chicago|Menominee|Denver|Boise|Phoenix|Los_Angeles|Anchorage|Juneau|Sitka|Metlakatla|Yakutat|Nome|Adak"
                r"|Puerto_Rico|St_Thomas|(Kentucky|Indiana|North_Dakota)/\w+)|Pacific/(Honolulu|Guam|Saipan|Pago_Pago))$")

# A warning's name -> its type (WeatherModel's KMI_WARNING_TYPES where one fits) and a title in English; the first that matches wins.
TYPES = [(t, title, re.compile(words, re.I)) for t, title, words in [
    ("tornado", "Tornado warning", r"tornado"),
    ("cyclone", "Tropical storm warning", r"tropical|hurricane|typhoon|cyclone|hurac[aá]n|cicl[oó]n"),
    ("avalanche", "Avalanche warning", r"avalan"),
    ("landslide", "Landslide warning", r"landslide|deslizamiento"),
    ("ice_or_snow", "Snow and ice warning", r"snow|\bice\b|\bicy|icing|freezing (rain|spray)|blizzard|winter|sleet|nieve|nevad|neige|verglas"),
    ("thunder", "Thunderstorm warning", r"thunder|tormenta|orage|petir|el[eé]ctrica"),
    ("fire", "Fire danger warning", r"fire|red flag|incendio"),
    ("dust", "Dust warning", r"dust|\bsand|haze|polvo|poussi|\bsable|brume-s|غبار"),
    ("air_quality", "Air quality warning", r"air quality|smoke|smog"),
    ("heat", "Heat warning", r"heat|high.temp|\bhot\b|calor|chaleur|canicule|altas temp|temperaturas m[aá]x"),
    ("cold", "Cold warning", r"cold|low.temp|freez|frost|wind chill|fr[ií]o|froid|bajas temp|helada"),
    ("flood", "Flood warning", r"flood|inundaci|inondation|\bcrue"),
    ("rain", "Rain warning", r"\brain|precipit|lluvia|pluie|hujan|أمطار"),
    ("fog", "Fog warning", r"fog|niebla|brouillard"),
    ("wind", "Wind warning", r"wind|gale|gust|vient|\bvent\b|\bangin|monsoon|storm (warning|watch)"),
    ("coastal", "Coastal warning", r"coast|surge|surf|\bwaves?\b|rip current|marejada|oleaje"),
]]
SEVERITY = {"minor": 1, "moderate": 1, "severe": 2, "extreme": 3}
COLOURS = {"yellow": 1, "orange": 2, "red": 3}


def fetch(url, seconds=20):
    p = subprocess.run(["curl", "-sSfL", "--max-time", str(seconds), "--compressed", "-A", AGENT, url], stdin=subprocess.DEVNULL, capture_output=True)
    if p.returncode:
        raise OSError("curl exit %d: %s" % (p.returncode, p.stderr.decode("utf-8", "replace").strip().split("\n")[0]))
    return p.stdout


def ms(stamp):
    try:
        t = datetime.datetime.fromisoformat((stamp or "").strip())
    except ValueError:
        return None
    return int(t.timestamp() * 1000) if t.tzinfo else None


def typed(name):
    """The type and the English title of a warning's name; a name no word is known of keeps itself."""
    for kind, title, words in TYPES:
        if words.search(name):
            return kind, title
    name = " ".join(name.split())
    return "other", name[:1].upper() + name[1:] if len(name) <= 60 else "Weather warning"


def warning(level, name, from_ms, to_ms, title=None):
    kind, english = typed(name)
    return {"level": level, "type": kind, "title": title or english, "text": "", "fromMs": from_ms, "toMs": to_ms}


# ---- MeteoAlarm ------------------------------------------------------------------------------------------------------------------------------
def crosses(ring, x, y):
    """How often a ray from the point to the east meets the ring; `ring` is its [(x, y), ...]."""
    n = 0
    for (ax, ay), (bx, by) in zip(ring, ring[1:] + ring[:1]):
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
            n += 1
    return n


def unpacked(flat):
    x, y = flat[0], flat[1]
    ring = [(x, y)]
    for i in range(2, len(flat), 2):
        x, y = x + flat[i], y + flat[i + 1]
        ring.append((x, y))
    return ring


def codes_at(lat, lon, book):
    """Every code that stands for the region(s) the place is in: MeteoAlarm's own, and the other names of the same regions."""
    shapes = {code: [unpacked(r) for r in rings] for code, rings in book["regions"].items()}

    def holding(x, y):
        return {code for code, rings in shapes.items() if sum(crosses(r, x, y) for r in rings) % 2}

    x, y = lon * 1000, lat * 1000
    found = holding(x, y)
    if not found:       # between two simplified borders, or on a quay
        for dx, dy in ((NEAR, 0), (-NEAR, 0), (0, NEAR), (0, -NEAR)):
            found |= holding(x + dx, y + dy)
    return found | {alias for alias, codes in book["aliases"].items() if found.intersection(codes)}


def tag(e):
    return e.tag.rsplit("}", 1)[-1]


def fields(node):
    out = {}
    for child in node:
        out.setdefault(tag(child), (child.text or "").strip())
    return out


def meteoalarm(feed, lat, lon):
    root = ET.fromstring(fetch("https://feeds.meteoalarm.org/feeds/meteoalarm-legacy-atom-" + feed))
    entries = [e for e in root if tag(e) == "entry"]
    codes = None
    out = []
    for e in entries:
        f = fields(e)
        m = re.match(r"(\w+) (.+?) Warning issued", f.get("title", ""), re.I)
        if not m or m.group(1).lower() not in COLOURS or f.get("status") != "Actual" or f.get("message_type") == "Cancel":
            continue
        polygons = [c.text or "" for c in e if tag(c) == "polygon"]
        if polygons:
            rings = [[tuple(map(float, p.split(",")[::-1])) for p in text.split()] for text in polygons]
            here = any(r and crosses(r, lon, lat) % 2 for r in rings)
        else:
            if codes is None:
                with open(REGIONS, encoding="utf-8") as book:
                    codes = codes_at(lat, lon, json.load(book))
            here = any(fields(c).get("value") in codes for c in e if tag(c) == "geocode")
        if here:
            out.append(warning(COLOURS[m.group(1).lower()], m.group(2), ms(f.get("onset")), ms(f.get("expires"))))
    return out


# ---- the United States -----------------------------------------------------------------------------------------------------------------------
def nws(lat, lon):
    answer = json.loads(fetch("https://api.weather.gov/alerts/active?point=%s,%s" % (round(lat, 4), round(lon, 4))))
    out = []
    for f in answer["features"]:
        p = f["properties"]
        if p.get("status") != "Actual" or p.get("messageType") == "Cancel" or p.get("category") != "Met":
            continue
        # `expires` is when the MESSAGE is replaced by a newer one; the weather ends at `ends`, where it is known.
        out.append(warning(SEVERITY.get((p.get("severity") or "").lower(), 1), p.get("event") or "", ms(p.get("onset") or p.get("effective")),
                           ms(p.get("ends") or p.get("expires")), title=p.get("event")))
    return out


# ---- everywhere else -------------------------------------------------------------------------------------------------------------------------
def alert(path):
    """What one alert says, in English where it does: { event, severity, from, to }, or {} for one that was taken back."""
    root = ET.fromstring(fetch("https://severeweather.wmo.int/v2/cap-alerts/" + path, 10))
    head = fields(root)
    infos = [fields(i) for i in root if tag(i) == "info"]
    if head.get("status") != "Actual" or head.get("msgType") == "Cancel" or not infos:
        return {}
    i = next((i for i in infos if i.get("language", "").lower().startswith("en")), infos[0])
    return {"event": i.get("event", ""), "severity": i.get("severity", ""), "from": ms(i.get("onset") or i.get("effective")), "to": ms(i.get("expires"))}


def wmo(lat, lon, known):
    # In this version of the protocol a point is latitude first.
    query = {"version": "1.1.0", "request": "GetFeature", "typeName": "local_postgis:postgis_geojsons", "outputFormat": "json",
             "propertyName": "event,s,capurl",
             "cql_filter": "row_type<>'BOUNDARY' AND marine='0' AND INTERSECTS(wkb_geometry,POINT(%s %s))" % (round(lat, 4), round(lon, 4))}
    answer = json.loads(fetch("https://severeweather.wmo.int/f/wfs?" + urllib.parse.urlencode(query, quote_via=urllib.parse.quote)))
    rows = {f["properties"]["capurl"]: f["properties"] for f in answer["features"] if f["properties"].get("capurl")}
    out, alerts = [], {}
    for path, row in sorted(rows.items(), key=lambda r: -(r[1].get("s") or 0))[:MOST_ALERTS]:
        said = known.get(path)
        if said is None and re.fullmatch(r"[\w-]+(/[\w-]+)+\.xml", path):
            try:
                said = alert(path)
            except (OSError, ET.ParseError):
                said = None         # asked again next time; the map's own words stand in, without a time
        if said is not None:
            alerts[path] = said
        if said == {}:
            continue
        if said:
            out.append(warning(SEVERITY.get(said["severity"].lower(), 1), said["event"] or row.get("event") or "", said["from"], said["to"]))
        else:
            out.append(warning(max(1, (row.get("s") or 0) - 1), row.get("event") or "", None, None))
    return out, alerts


# ---- one list --------------------------------------------------------------------------------------------------------------------------------
def merged(warnings, now):
    """Without what is over; one warning for the pieces of one: a feed cuts a long storm into days, and repeats a warning per region."""
    out = []
    for w in sorted(warnings, key=lambda w: w["fromMs"] or 0):
        if w["toMs"] is not None and w["toMs"] <= now:
            continue
        same = next((o for o in out if o["title"] == w["title"] and (o["toMs"] is None or (w["fromMs"] or 0) <= o["toMs"])), None)
        if same is None:
            out.append(dict(w))
            continue
        same["level"] = max(same["level"], w["level"])
        same["toMs"] = None if same["toMs"] is None or w["toMs"] is None else max(same["toMs"], w["toMs"])
    return sorted(out, key=lambda w: (-w["level"], w["fromMs"] or 0))


def ask(zone, lat, lon, known, now):
    alerts = {}
    if zone in FEEDS:
        source, found = "meteoalarm", meteoalarm(FEEDS[zone], lat, lon)
    elif US.match(zone):
        source, found = "nws", nws(lat, lon)
    else:
        source, (found, alerts) = "wmo", wmo(lat, lon, known)
    return {"source": source, "warnings": merged(found, now)}, alerts


def main():
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    zone, lat, lon, cache = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
    try:
        with open(cache, encoding="utf-8") as f:
            known = json.load(f).get("alerts") or {}
    except (OSError, ValueError, AttributeError):
        known = {}
    now = int(time.time() * 1000)
    try:
        answer, alerts = ask(zone, lat, lon, known, now)
    except (OSError, ET.ParseError, ValueError, KeyError, TypeError) as e:
        sys.exit("%s: %s" % (type(e).__name__, e))
    with open(cache + ".new", "w", encoding="utf-8") as f:
        json.dump(dict(answer, savedAtMs=now, alerts=alerts), f)
    os.replace(cache + ".new", cache)
    print(json.dumps(answer))


if __name__ == "__main__":
    main()

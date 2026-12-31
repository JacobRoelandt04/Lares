#!/usr/bin/env bash
# The weather of a place in that place's time (docs/weather.md): the real WeatherService with a stand-in curl that answers for New York and
# Brussels and writes down what it is asked.
#
#   tools/dev/weather_place_probe.sh          last line: WEATHER_PLACE RESULT PASS|FAIL
#   ARM=<name> | ARM=all                      a fault in the copy; the named check must go red
#     fixed      the forecast is asked in Brussels' time again   -> ny.sunrise
#     everywhere KMI is asked for every place                    -> ny.nokmi
#     onestep    the zone's own changes are not asked            -> steps
#     nowhere    nothing stands in for a place nobody named      -> step0 (the two legs with no config file)
#     metric     the units do not ask the system                 -> zone.units (the same two)
#     deaf       the model leaves the official warnings out      -> ny.warning
#     twice      Belgium's warnings are asked beside KMI's       -> be.once
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
if [ "${ARM:-}" = all ]; then
    bad=0; T=$(mktemp -d "${SCRATCH:-/tmp}/wpa.XXXXXX")
    for a in ${ONLY_ARMS:-fixed everywhere onestep nowhere metric deaf twice}; do ARM=$a "$0" > "$T/$a" 2>&1 & done; wait
    for a in "$T"/*; do tail -1 "$a"; tail -1 "$a" | grep -q 'as it must' || bad=1; done
    rm -rf "$T"
    [ "$bad" = 0 ] && echo "WEATHER_PLACE ARMS PASS" || echo "WEATHER_PLACE ARMS FAIL"
    exit "$bad"
fi
W=$(mktemp -d "${SCRATCH:-/tmp}/wpp.XXXXXX")
RT=$(mktemp -d /tmp/wprt.XXXXXX)
trap '[ -n "${KEEP:-}" ] || rm -rf "$W"; rm -rf "$RT"' EXIT
SB="$W/lares-sandbox"
SANDBOX="$SB" tools/dev/sandbox.sh true || exit 1
arm() { python3 - "$SB/modules/weather/data/$1" "$2" "$3" <<'PY' || { echo "ARM $ARM: its anchor is not in $1 once: it proves nothing"; exit 1; }
import sys
p, a, b = sys.argv[1:]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}
NEEDLE=""
case "${ARM:-}" in
    "") ;;
    fixed)      NEEDLE=ny.sunrise; arm OpenMeteoSource.qml '&timezone=auto&forecast_days=16' '&timezone=Europe%2FBrussels&forecast_days=16' ;;
    everywhere) NEEDLE=ny.nokmi;   arm WeatherService.qml 'cfg.sources.kmi.enabled && root._belgian' 'cfg.sources.kmi.enabled' ;;
    onestep)    NEEDLE=steps;      arm OpenMeteoSource.qml 'now === says ? steps.join(" ")' 'false ? ""' ;;
    nowhere)    NEEDLE=step0;      arm WeatherConfig.qml '? SystemPlace.place : null' '? null : null' ;;
    deaf)       NEEDLE=ny.warning; arm WeatherModel.js ': opts.warnings || [])' ': [])' ;;
    twice)      NEEDLE=be.once;    arm WeatherService.qml ' && !kmi.wanted' '' ;;
    metric)     NEEDLE=zone.units; arm WeatherConfig.qml '[Qt.locale().measurementSystem]' '[0]' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
mkdir -p "$W/bin" "$W/cfg/quickshell/config" "$W/state" "$W/cache" "$W/data"
cat > "$W/bin/curl" <<'PY'
#!/usr/bin/env python3
# Open-Meteo's way of answering: every label at the one offset the zone has now. The sun rises at 12:17 UTC in New York, 07:43 UTC in Brussels.
import sys, os, json, datetime as dt
from urllib.parse import urlparse, parse_qs
from zoneinfo import ZoneInfo
url = sys.argv[-1]
open(os.environ["WP_LOG"], "a").write(url + "\n")
u = urlparse(url); q = parse_qs(u.query)
if u.netloc == "api.weather.gov":
    t = lambda h: (dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=h)).isoformat(timespec="seconds")
    storm = {"status": "Actual", "messageType": "Alert", "category": "Met", "severity": "Severe", "event": "Winter Storm Warning"}
    print(json.dumps({"features": [{"properties": dict(storm, onset=t(-1), expires=t(1), ends=t(9))}]}))
    sys.exit()
if "open-meteo" not in u.netloc:
    sys.exit(22)
ny = float(q["latitude"][0]) < 45
name = q["timezone"][0]
if name == "auto":
    name = "America/New_York" if ny else "Europe/Brussels"
now = dt.datetime.now(dt.timezone.utc)
off = ZoneInfo(name).utcoffset(now)
day = (now + off).replace(hour=0, minute=0, second=0, microsecond=0, tzinfo=None)
lab = lambda t: t.strftime("%Y-%m-%dT%H:%M")
n = int(q["forecast_days"][0])
hours = [lab(day + dt.timedelta(hours=i)) for i in range(24 * n)]
days = [day + dt.timedelta(days=i) for i in range(n)]
sun = lambda h, m: [lab((now.replace(hour=h, minute=m) + off).replace(tzinfo=None) + dt.timedelta(days=i)) for i in range(n)]
r = {"latitude": 1, "longitude": 1, "timezone": name, "utc_offset_seconds": int(off.total_seconds()),
     "hourly": {"time": hours, "temperature_2m": [10] * len(hours), "weather_code": [1] * len(hours), "european_aqi": [20] * len(hours)}}
if "air-quality" not in u.netloc:
    r["daily"] = {"time": [d.strftime("%Y-%m-%d") for d in days], "sunrise": sun(12, 17) if ny else sun(7, 43), "sunset": sun(21, 30) if ny else sun(15, 38)}
print(json.dumps(r))
PY
chmod +x "$W/bin/curl"
cat > "$W/cfg/quickshell/config/weather.jsonc" <<'J'
{ "currentLocation": { "enabled": false }, "aqiIndex": "belaqi",
  "locations": [ { "name": "New York", "lat": 40.71, "lon": -74.01, "default": true }, { "name": "Brussels", "lat": 50.85, "lon": 4.35 } ] }
J
# run <leg> [VAR=...]: a shell of its own; <leg> has a config file only when it is `places`
run() {
    local d="$W/$1"; shift
    mkdir -p "$d/state" "$d/cache" "$d/rt" "$d/cfg/quickshell/config"
    [ "$d" != "$W/places" ] || cp "$W/cfg/quickshell/config/weather.jsonc" "$d/cfg/quickshell/config/"
    : > "$d/asked"
    (cd "$SB" && env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u TZ PATH="$W/bin:$PATH" WP_LOG="$d/asked" LANG=C.UTF-8 XDG_RUNTIME_DIR="$RT" \
        XDG_CONFIG_HOME="$d/cfg" XDG_STATE_HOME="$d/state" XDG_CACHE_HOME="$d/cache" XDG_DATA_HOME="$W/data" SANDBOX="$SB" QT_QPA_PLATFORM=offscreen "$@" \
        timeout 40 quickshell -p tools/dev/qml/weather_place_probe.qml) > "$d/log" 2>&1
}
case "${ARM:-}" in "") LEGS="places zone utc" ;; nowhere|metric) LEGS="zone utc" ;; *) LEGS=places ;; esac
for l in $LEGS; do
    case "$l" in
        places) run places & ;;
        zone)   run zone TZ=US/Eastern WP_ZONE="New York" LC_MEASUREMENT=en_US.UTF-8 WP_UNITS="f speed mph inhg in mi" & ;;
        utc)    run utc TZ=UTC WP_ZONE=Greenwich LC_MEASUREMENT=en_GB.UTF-8 WP_UNITS="c speed mph hpa mm mi" & ;;
    esac
done
wait
for l in $LEGS; do
    rl_clean "$W/$l/log" | grep -a -o 'WP \(ok\|FAIL\) .*' | sed "s/^WP /    $l /"
    [ -z "${KEEP:-}" ] || cat "$W/$l/asked"
    rl_has "$W/$l/log" 'WEATHER_PLACE RESULT PASS' && { [ -s "$W/log" ] || cp "$W/$l/log" "$W/log"; continue; }
    cp "$W/$l/log" "$W/log"         # the leg that fails is the answer
    [ -n "$NEEDLE" ] && rl_has "$W/log" "WP FAIL $NEEDLE" || [ -z "$NEEDLE" ] && break
done
if ! rl_has "$W/log" 'WEATHER_PLACE RESULT'; then
    KEEP=1
    [ -z "$NEEDLE" ] || { echo "ARM $ARM: the armed copy did not load -- it proves nothing"; exit 1; }
fi
if [ -n "$NEEDLE" ]; then
    if rl_has "$W/log" "WP FAIL $NEEDLE"; then echo "ARM $ARM: failed as it must ($NEEDLE)"; exit 0; fi
    echo "ARM $ARM: did NOT fail on $NEEDLE"; exit 1
fi
rl_result WEATHER_PLACE "$W/log"

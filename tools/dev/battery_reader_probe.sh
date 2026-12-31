#!/usr/bin/env bash
# BatteryData (modules/common/system), the shell's one battery reader, on made-up machines: any name, either unit, two packs, a mouse's battery,
# none, a pack slid in while it runs (tools/dev/qml/battery_reader_probe.qml). Offscreen in the sandbox; the trees are its own, the machine's
# /sys is never read.
#
#   tools/dev/battery_reader_probe.sh        last line: BATTERY-READER RESULT PASS|FAIL
#   ARM=bat0only   only a supply called BAT0 is a battery           -> any-name-any-unit FAILS
#   ARM=nocharge   a pack that counts its charge has no energy      -> any-name-any-unit FAILS
#   ARM=anyscope   a device's battery counts as the machine's       -> a-mouse-is-no-battery FAILS
#   ARM=firstpack  the first pack stands for both                   -> two-packs FAILS
#   ARM=nobay      an added supply is only read, never looked for   -> a-second-pack-slid-in FAILS
#   ARM=selfpaced  a paced reader keeps its own beat                -> paced-reads-nothing-by-itself FAILS
#   ARM=all        every ARM; BATTERY-READER ARMS PASS when each one failed
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${BRP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-battery-reader}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen BRP_INNER=1 ARM="${ARM:-}" bash tools/dev/battery_reader_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
NAME="BATTERY-READER"

arm() {  # file from to: the anchor must be there exactly once
    python3 - "$@" <<'PY'
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print("ARM anchor found %d times in %s: %r" % (s.count(a), p, a[:80])); sys.exit(2)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}

supply() {  # machine name type scope [KEY=VALUE ...]: one supply of a made-up machine
    local d="$M/$1/sys/class/power_supply/$2" kv
    mkdir -p "$d"
    echo "$3" > "$d/type"
    [ -z "$4" ] || echo "$4" > "$d/scope"
    shift 4
    for kv in "$@"; do
        case "$kv" in
            online=*) echo "${kv#*=}" > "$d/online" ;;
            limit=*) echo "${kv#*=}" > "$d/charge_control_end_threshold" ;;
            *) echo "POWER_SUPPLY_$kv" >> "$d/uevent" ;;
        esac
    done
}

machines() {
    supply energy BAT0 Battery "" STATUS=Discharging PRESENT=1 CAPACITY=50 ENERGY_FULL_DESIGN=70000000 ENERGY_FULL=60000000 ENERGY_NOW=30000000 POWER_NOW=10000000 VOLTAGE_NOW=15000000
    supply energy AC0 Mains "" online=0
    supply charge BATT Battery "" STATUS=Discharging CAPACITY=40 CHARGE_FULL_DESIGN=5500000 CHARGE_FULL=5000000 CHARGE_NOW=2000000 CURRENT_NOW=1000000 VOLTAGE_NOW=11400000 VOLTAGE_MIN_DESIGN=11400000
    supply charge ADP1 Mains "" online=0
    supply signed macsmc-battery Battery System STATUS=Discharging CAPACITY=80 CHARGE_FULL=5000000 CHARGE_NOW=4000000 CURRENT_NOW=-500000 VOLTAGE_NOW=12000000
    supply signed ucsi-source-psy-USBC000:001 USB System online=0
    supply two BAT0 Battery "" STATUS=Unknown PRESENT=1 CAPACITY=100 ENERGY_FULL=20000000 ENERGY_NOW=20000000 POWER_NOW=0
    supply two BAT1 Battery "" STATUS=Discharging PRESENT=1 CAPACITY=53 ENERGY_FULL=60000000 ENERGY_NOW=32000000 POWER_NOW=13000000
    supply two BAT2 Battery "" PRESENT=0
    supply mouse hidpp_battery_0 Battery Device STATUS=Discharging CAPACITY=55
    mkdir -p "$M/none/sys/class/power_supply"
    supply limit BAT1 Battery "" "STATUS=Not charging" CAPACITY=80 ENERGY_FULL=60000000 ENERGY_NOW=48000000 POWER_NOW=0 limit=80
    supply limit AC Mains "" online=1
    supply beat BAT0 Battery "" STATUS=Discharging CAPACITY=21 ENERGY_FULL=50000000 ENERGY_NOW=10500000 POWER_NOW=10000000
    supply beat AC Mains "" online=0
    supply bay BAT0 Battery "" STATUS=Discharging CAPACITY=30 ENERGY_FULL=40000000 ENERGY_NOW=12000000 POWER_NOW=5000000
    # udev's monitor, told by a file; a desktop's must never be started
    printf '#!/bin/sh\necho "monitor will print"\nexec tail -n 0 -F "%s/feed" 2> /dev/null\n' "$M" > "$M/udevadm"
    printf '#!/bin/sh\necho started >> "%s/udevadm-no.log"\nexec sleep 60\n' "$M" > "$M/udevadm-no"
    chmod +x "$M/udevadm" "$M/udevadm-no"
    : > "$M/feed"
    local d="$M/bay/sys/class/power_supply/BAT1"
    printf 'mkdir -p "%s"\necho Battery > "%s/type"\nprintf "POWER_SUPPLY_STATUS=Not charging\\nPOWER_SUPPLY_CAPACITY=90\\nPOWER_SUPPLY_ENERGY_FULL=40000000\\nPOWER_SUPPLY_ENERGY_NOW=36000000\\nPOWER_SUPPLY_POWER_NOW=0\\n" > "%s/uevent"\necho "UDEV  [12.5] add      /devices/x/power_supply/BAT1 (power_supply)" >> "%s/feed"\n' "$d" "$d" "$d" "$M" > "$M/slide-in"
}

run_once() {  # arm -> prints the verdict, returns its status
    local tree log out rc R=modules/common/system
    tree=$(mktemp -d "$SCRATCH/brp.XXXXXX") || return 1
    rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
    case "$1" in
        "") ;;
        bat0only) arm "$tree/$R/BatteryData.qml" '\"$1\"/class/power_supply/*;' '\"$1\"/class/power_supply/{BAT0,A*};' || return 3
                  arm "$tree/$R/BatteryData.qml" '["sh", "-c", "for d in' '["bash", "-c", "for d in' || return 3 ;;
        nocharge) arm "$tree/$R/PowerMath.js" 'return wh !== null ? wh : (micro("CHARGE_" + what) || 0) * design;' 'return wh !== null ? wh : 0;' || return 3 ;;
        anyscope) arm "$tree/$R/BatteryData.qml" ' || [ \"$s\" = Device ]' '' || return 3 ;;
        firstpack) arm "$tree/$R/BatteryData.qml" 'root.take(Pm.combine(samples),' 'root.take(samples[0],' || return 3 ;;
        nobay) arm "$tree/$R/BatteryData.qml" '            if (set) {' '            if (false) {' || return 3 ;;
        selfpaced) arm "$tree/$R/BatteryData.qml" 'running: root.live && !root.paced && root._packs.length > 0' 'running: root.live && root._packs.length > 0' || return 3 ;;
        *) echo "unknown ARM $1"; return 3 ;;
    esac
    M="$tree/machines"
    machines
    mkdir -p "$tree/xdg/config" "$tree/xdg/state" "$tree/home"
    log="$tree/run.log"
    ( cd "$tree" && env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tree/xdg/config" XDG_STATE_HOME="$tree/xdg/state" HOME="$tree/home" BRP_DIR="$M" LARES_SLEEP_MONITOR=off \
        timeout 60 quickshell -n -p tools/dev/qml/battery_reader_probe.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "BATREAD RESULT .*")
    rc=$?
    printf '%s\n' "$out"
    rl_clean "$log" | grep -a "BATREAD .*: FAIL" | head -4
    if [ -e "$M/udevadm-no.log" ]; then echo "BATREAD desktop-monitor: FAIL  udev's monitor was started with no battery"; rc=1; fi
    if [ -z "$1" ] && rl_clean "$log" | rl_platform_noise | grep -aE "WARN|ERROR|TypeError|binding loop"; then echo "BATREAD log: FAIL  the log warns"; rc=1; fi
    rl_isnoresult "$out" || [ "$rc" != 0 ] || rm -rf "$tree"   # a verdict that is not PASS names the log: keep it
    return $rc
}

if [ "${ARM:-}" = all ]; then
    d=$(mktemp -d "$SCRATCH/arms.XXXXXX")
    for a in ${ONLY_ARMS:-bat0only nocharge anyscope firstpack nobay selfpaced}; do
        ( o=$(run_once "$a"); rc=$?
          if rl_isnoresult "$o"; then echo "ARM $a: the armed copy did not load (proves nothing)"
          elif [ "$rc" = 3 ]; then echo "ARM $a: its anchor is gone (proves nothing): $o"
          elif [ "$rc" = 0 ]; then echo "ARM $a: still PASSES (toothless)"
          else echo "ARM $a: failed as it must ($(printf '%s\n' "$o" | grep -a 'BATREAD .*FAIL' | head -2 | tr '\n' ';'))"; fi ) > "$d/$a" &
    done
    wait
    cat "$d"/*
    if grep -qv "failed as it must" "$d"/*; then v=FAIL; else v=PASS; fi
    rm -rf "$d" "$SCRATCH"/brp.*
    echo "$NAME ARMS $v"
    [ "$v" = PASS ]; exit
fi
out=$(run_once "${ARM:-}"); rc=$?
printf '%s\n' "$out"
rl_isnoresult "$out" && exit 1     # the probe never loaded: result_lib's verdict (printed above) is the last word
echo "$NAME RESULT $([ "$rc" = 0 ] && echo PASS || echo FAIL)"
exit $rc

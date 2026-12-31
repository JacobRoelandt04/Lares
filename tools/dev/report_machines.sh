#!/usr/bin/env bash
# report_machines.sh -- Lares on machines nobody here owns: each is made from what `lares doctor --report` said on it (report_machine.py), and tried.
#
#   tools/dev/report_machines.sh [report ...]     the reports in tools/dev/fixtures/machines, or those named; last line REPORT-MACHINES RESULT PASS|FAIL
#   KEEP=<folder> tools/dev/report_machines.sh    the made machines stay in <folder>/<name>/box; its `env` has the variables to play one yourself
#   ARM=<name>    a reader that looks at the machine itself again (`drm`, `battery`, `light`, `keys`, `doctor`): its own check must FAIL
#   ARM=all       every one; REPORT-MACHINES ARMS PASS when each failed on its words
#
# TRIED on each: (1) the doctor reads the made machine and says the same as the report, and the shell starts there, unseen; (2) the shell's live
# readers find that machine's battery, panel, lights and screens, not this one's. Somebody's issue is tried the same way: save its report in a
# file and name it here. The reports in the folder are made up, of common machines.
cd "$(dirname "$0")/../.." || exit 1
if [ -z "${RMP_INNER:-}" ]; then
    reports=(); for r in "$@"; do reports+=("$(realpath "$r")"); done
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-report-machines}"; mkdir -p "$SCRATCH"
    [ -z "${KEEP:-}" ] || { mkdir -p "$KEEP"; KEEP=$(realpath "$KEEP"); }
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen RMP_INNER=1 ARM="${ARM:-}" KEEP="${KEEP:-}" bash tools/dev/report_machines.sh "${reports[@]}"
fi
. tools/dev/result_lib.sh
NAME=REPORT-MACHINES

armed() {  # the arm's name -> file, from, to, the words of its check
    case "$1" in
        drm) A=(modules/common/system/DrmWatch.qml 'SysRoot.sys + "/class/drm"' '"/sys/class/drm"' "its screens") ;;
        battery) A=(modules/common/system/BatteryData.qml 'sysRoot: SysRoot.sys' 'sysRoot: "/nowhere"' "its battery") ;;
        light) A=(modules/osd/data/sources/BacklightSource.qml 'SysRoot.sys + "/class/backlight"' '"/sys/class/backlight"' "the panel's light") ;;
        keys) A=(modules/osd/data/sources/KbdLightSource.qml 'SysRoot.sys + "/class/leds"' '"/sys/class/leds"' "the keyboard's light") ;;
        doctor) A=(tools/lib/machine.py 'sysfs or os.environ.get("LARES_SYSFS_ROOT") or "/sys"' '"/sys"' "the doctor says") ;;
        *) return 1 ;;
    esac
}

judge() {  # report, what the doctor said, the log of the live readers -> `ok|FAIL <words>`
    python3 -B - "$@" <<'PY'
import json, re, sys
sys.path.insert(0, "tools/dev")
from report_machine import rows, MAKERS
text = [open(p, encoding="utf-8", errors="replace").read() for p in sys.argv[1:4]]
want, got = rows(text[0]), rows(text[1])
for d in (want, got):
    d.pop("kept in", None); d.pop("changed", None)
    d["system"] = ", ".join(d.get("system", "").split(", ")[:2])         # the versions of the programs are this computer's
def say(ok, words, why=""):
    print("%s %s%s" % ("ok  " if ok else "FAIL", words, "" if ok or not why else ": " + why))
bad = [k for k in want if want[k] != got.get(k)]
say(not bad, "the doctor says of it what the report said", "; ".join("%s: %r, not %r" % (k, got.get(k), want[k]) for k in bad))
starts = re.search(r"^  starts +(.*)", text[1], re.M)
say(bool(starts) and starts.group(1).startswith("yes") and "complains" not in starts.group(1), "the shell starts on it", starts.group(1) if starts else "the doctor said nothing")
found = re.search(r"RMP FOUND (\{.*\})", text[2])
if not found:
    say(False, "the live readers", "they said nothing")
    sys.exit()
f = json.loads(found.group(1))
b, lights = want["battery"], want["lights"]
say([f["battery"], f["percent"], f["limit"]] == (["", 0, False] if b == "none" else [b.split(",")[0], 64, "limit" in b]), "its battery", json.dumps([f["battery"], f["percent"], f["limit"]]))
say(f["level"] == ("300/600" if "panel's" in lights else ""), "the panel's light", json.dumps([f["backlight"], f["level"]]))
say(f["keyboard"] == ("1/3" if "keyboard's" in lights else ""), "the keyboard's light", json.dumps(f["keyboard"]))
screens = sorted(re.match(r"\S+", w).group() for w in want["screens"].split("; "))
say(f["connectors"] == screens and not f["dock"], "its screens", json.dumps(f["connectors"]))
named = [c for c in f["cards"] if c]
say(len(named) == len(f["cards"]) == len(want["graphics"].split("; ")) and bool(f["processor"]), "its parts have names", json.dumps([f["processor"], f["cards"]]))
PY
}

one() {  # tree, report: its lines
    local n w log; n=$(basename "$2" .txt); w=$3; log=$w/live.log
    mkdir -p "$w/home/.config/theme" "$w/home/.local/state" "$w/home/.cache"; printf '{"theme":"eva","mode":"dark"}\n' > "$w/home/.config/theme/state.json"
    python3 -B tools/dev/report_machine.py "$2" "$w/box" 2>&1 | sed "s/^/note /"
    local E=(env -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY PATH="$w/box/bin:$PATH" HOME="$w/home" XDG_CONFIG_HOME="$w/home/.config" XDG_STATE_HOME="$w/home/.local/state"
             XDG_CACHE_HOME="$w/home/.cache" LARES_SLEEP_MONITOR=off)
    mapfile -t -O "${#E[@]}" E < "$w/box/env"
    ( cd "$1" && "${E[@]}" bash tools/shell/lares doctor --report > "$w/doctor" 2> "$w/doctor.err"
      "${E[@]}" LARES_MACHINE_FILE="$w/home/.local/state/lares/machine.json" timeout 30 quickshell -p tools/dev/qml/report_machine_probe.qml > "$log" 2>&1 )
    judge "$2" "$w/doctor" "$log"
    rl_clean "$log" | grep -aE '^ *(WARN|ERROR)' | sed 's/^ */FAIL the live readers complain: /' | head -4
}

run_once() {  # arm, reports...
    local tree A=() rc=0 w r n; local arm=$1; shift
    w=$(mktemp -d "$SCRATCH/rm.XXXXXX") || return 1
    tree=$PWD
    if [ -n "$arm" ]; then
        armed "$arm" || { echo "unknown ARM $arm"; return 3; }
        tree=$w/tree; mkdir "$tree"; rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
        python3 - "$tree/${A[0]}" "${A[1]}" "${A[2]}" <<'PY' || return 3
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print("anchor found %d times in %s" % (s.count(a), p)); sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
    fi
    for r in "$@"; do
        n=$(basename "$r" .txt); mkdir "$w/$n"
        one "$tree" "$r" "$w/$n" > "$w/$n.lines" 2>&1 &
    done
    wait
    for r in "$@"; do
        n=$(basename "$r" .txt); echo "== $n"; cat "$w/$n.lines"
        ! grep -q '^FAIL' "$w/$n.lines" && grep -q '^ok' "$w/$n.lines" || rc=1
        [ -z "${KEEP:-}" ] || { rm -rf "${KEEP:?}/$n"; cp -a "$w/$n" "$KEEP/$n"; sed -i "s|$w/$n|$KEEP/$n|g" "$KEEP/$n/box/env"; }
    done
    rm -rf "$w"
    return $rc
}

[ "$#" -gt 0 ] || set -- "$PWD"/tools/dev/fixtures/machines/*.txt
if [ "${ARM:-}" = all ]; then
    d=$(mktemp -d "$SCRATCH/arms.XXXXXX")
    for a in drm battery light keys doctor; do
        case $a in drm) on=amd-desktop ;; *) on=amd-laptop ;; esac      # (its screens are never those of the machine this runs on)
        while [ "$(jobs -rp | wc -l)" -ge 3 ]; do wait -n; done
        ( armed "$a"; o=$(run_once "$a" "$PWD/tools/dev/fixtures/machines/$on.txt"); rc=$?
          if [ "$rc" = 3 ] || ! grep -q '^ok' <<< "$o"; then echo "ARM $a: proves nothing: $o"
          elif grep '^FAIL' <<< "$o" | grep -qF "${A[3]}"; then echo "ARM $a: failed as it must"
          else echo "ARM $a: DID NOT FAIL on '${A[3]}': $o"; fi ) > "$d/$a" 2>&1 &
    done
    wait
    cat "$d"/*
    if grep -qv "failed as it must" "$d"/*; then v=FAIL; else v=PASS; fi
    rm -rf "$d"
    echo "$NAME ARMS $v"
    [ "$v" = PASS ]; exit
fi
run_once "${ARM:-}" "$@"; rc=$?
echo "$NAME RESULT $([ "$rc" = 0 ] && echo PASS || echo FAIL)"
exit "$rc"

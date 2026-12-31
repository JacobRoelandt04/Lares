#!/usr/bin/env bash
# MachineCheck (modules/shell), the shell's look at the machine as it starts, with the real `lares doctor --json` on made-up machines: a first start, another
# graphics card, a boot in which the battery's driver is late, a doctor that fails; and Machine, which reads what it wrote (tools/dev/qml/machine_check_probe.qml). Offscreen in the sandbox; the
# state folder is its own. What the doctor makes of a machine is machine_cases.py's.
#
#   tools/dev/machine_check_probe.sh        last line: MACHINE-CHECK RESULT PASS|FAIL
#   ARM=mock     a mock shell looks too                             -> "a mock shell looks at nothing" FAILS
#   ARM=forgets  the doctor the shell asks keeps nothing            -> "the first start makes the machine file" FAILS
#   ARM=eager    the news is told whether or not anybody can see it -> "the news waits" FAILS
#   ARM=again    the news is not dropped once it is told            -> "it is said once" FAILS
#   ARM=once     a look too early in a boot is not made again       -> "after the minute" FAILS
#   ARM=unread   nobody tells Machine that there is a file now      -> "Machine has the first file" FAILS
#   ARM=nothing  no file is taken for a machine without anything    -> "with no file Machine says no to nothing" FAILS
#   ARM=all      every ARM; MACHINE-CHECK ARMS PASS when each one failed on its words
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${MCP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-machine-check}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen MCP_INNER=1 ARM="${ARM:-}" bash tools/dev/machine_check_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
NAME="MACHINE-CHECK"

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

needle() {
    case "$1" in
        mock) echo "a mock shell looks at nothing" ;;
        forgets) echo "the first start makes the machine file" ;;
        eager) echo "the news waits" ;;
        again) echo "it is said once" ;;
        once) echo "after the minute" ;;
        unread) echo "Machine has the first file" ;;
        nothing) echo "with no file Machine says no to nothing" ;;
    esac
}

run_once() {  # arm -> prints the verdict, returns its status
    local tree M log out rc C=modules/shell/MachineCheck.qml
    tree=$(mktemp -d "$SCRATCH/mcp.XXXXXX") || return 1
    rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
    case "$1" in
        "") ;;
        mock) arm "$tree/$C" 'running: root.live' 'running: true' || return 3 ;;
        forgets) arm "$tree/tools/shell/lares-doctor.sh" 'machine_ask keep; [ -n' 'machine_ask; [ -n' || return 3 ;;
        eager) arm "$tree/$C" '!n || !root.inSight ||' '!n ||' || return 3 ;;
        again) arm "$tree/$C" '        root._news = null;
' '' || return 3 ;;
        once) arm "$tree/$C" 'said.early > 0' 'false' || return 3 ;;
        unread) arm "$tree/$C" '        Machine.reload();
' '' || return 3 ;;
        nothing) arm "$tree/modules/common/system/Machine.qml" 'battery: !root.known || !!root._f.battery' 'battery: !!root._f?.battery' || return 3 ;;
        *) echo "unknown ARM $1"; return 3 ;;
    esac
    M="$tree/machines"
    python3 -B - "$M" <<'PY' || return 1
import os
import sys
sys.path.insert(0, "tools/dev")
from machine_cases import build, card
here = sys.argv[1]
other = card("0000:03:00.0", "10de:ffff", "nvidia")
battery = dict(other, **{"sys/class/power_supply/BAT0/type": "Battery"})
for name, change in (("first", card("0000:03:00.0", "1002:fffe", "amdgpu")), ("another-card", other),
                     ("booting", dict(battery, **{"proc/uptime": "58.20 90.00"})), ("booted", dict(battery, **{"proc/uptime": "61.00 95.00"}))):
    build(os.path.join(here, name), "desktop", change)
os.symlink("first", os.path.join(here, "now"))
PY
    mkdir -p "$tree/xdg/config" "$M/state" "$tree/home"
    log="$tree/run.log"
    ( cd "$tree" && env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tree/xdg/config" XDG_STATE_HOME="$M/state" HOME="$tree/home" MCP_DIR="$M" LARES_MACHINE_FILE="$M/state/lares/machine.json" PATH="$M/now/bin:$PATH" \
        LARES_SYSFS_ROOT="$M/now/sys" LARES_PROC_ROOT="$M/now/proc" LARES_SLEEP_MONITOR=off \
        timeout 60 quickshell -n -p tools/dev/qml/machine_check_probe.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "MCP RESULT .*")
    rc=$?
    printf '%s\n' "$out"
    rl_clean "$log" | grep -a "MCP FAIL"
    # one warning is right: the doctor that fails says why, in the shell's log
    if [ -z "$1" ]; then
        rl_clean "$log" | grep -aqF 'MachineCheck: `lares doctor --json` gave no answer: it broke' || { echo "MCP FAIL a doctor that fails is not in the log"; rc=1; }
        if rl_clean "$log" | rl_platform_noise | grep -aF -v "gave no answer: it broke" | grep -aE "WARN|ERROR|TypeError|binding loop"; then echo "MCP FAIL the log warns"; rc=1; fi
    fi
    rl_isnoresult "$out" || [ "$rc" != 0 ] || rm -rf "$tree"   # a verdict that is not PASS names the log: keep it
    return $rc
}

if [ "${ARM:-}" = all ]; then
    d=$(mktemp -d "$SCRATCH/arms.XXXXXX")
    for a in ${ONLY_ARMS:-mock forgets eager again once unread nothing}; do
        ( o=$(run_once "$a"); rc=$?
          if rl_isnoresult "$o"; then echo "ARM $a: the armed copy did not load (proves nothing)"
          elif [ "$rc" = 3 ]; then echo "ARM $a: its anchor is gone (proves nothing): $o"
          elif printf '%s\n' "$o" | grep -a "MCP FAIL" | grep -aqF "$(needle "$a")"; then echo "ARM $a: failed as it must"
          else echo "ARM $a: DID NOT FAIL on '$(needle "$a")': $o"; fi ) > "$d/$a" &
    done
    wait
    cat "$d"/*
    if grep -qv "failed as it must" "$d"/*; then v=FAIL; else v=PASS; fi
    rm -rf "$d" "$SCRATCH"/mcp.*
    echo "$NAME ARMS $v"
    [ "$v" = PASS ]; exit
fi
out=$(run_once "${ARM:-}"); rc=$?
printf '%s\n' "$out"
rl_isnoresult "$out" && exit 1     # the probe never loaded: result_lib's verdict (printed above) is the last word
echo "$NAME RESULT $([ "$rc" = 0 ] && echo PASS || echo FAIL)"
exit $rc

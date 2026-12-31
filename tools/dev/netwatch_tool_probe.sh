#!/usr/bin/env bash
# The REAL tools/aerial/lares-netwatch in a FAKE WORLD (tools/dev/netwatch_tool_probe.py): a private dbus-daemon with the fake NetworkManager, UDP
# DNS stubs that answer / time out / SERVFAIL by script (a "router" resolver and two "public" ones on 127.0.0.x), TCP and HTTP stubs, stub `ping`
# and `iw`. Never the machine's bus, never the internet, never the user's runs. Periods are scaled (NETWATCH_TEST_SCALE).
#
#   tools/dev/netwatch_tool_probe.sh                 ends in NETWATCH_TOOL RESULT PASS|FAIL (exit status follows)
#   ARM=<name> tools/dev/netwatch_tool_probe.sh      a fault in a COPY of tools/aerial; must FAIL on its needle
#   ARM=all                                          every ARM; NETWATCH_TOOL ARMS RESULT PASS when each failed as it must
#     cacheddns   the system path asks one name every time    -> "dns: every probe's label is new (the system path busts caches)"
#     onebad      one bad sample opens a fault                 -> "one bad sample opens no fault"
#     forkloop    a ping child per look                        -> "gateway: ONE long-lived ping child, no fork per look"
#     noverdict   the run's verdict is always clean            -> "routerdns: the verdict is routerdns"
#     german      ping speaks the system's language             -> "clean: the verdict is clean"
# Run it in a sandbox copy: SANDBOX=/tmp/lares-sbx-netwatch tools/dev/sandbox.sh tools/dev/netwatch_tool_probe.sh
# The world: every process carries NETWATCH_PROBE=<work dir> in its environment and is found through /proc/<pid>/environ (never by name). The
# run starts under `env -i`: the desktop's bus, display and runtime dir never reach it.
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
NAME=NETWATCH_TOOL
# shellcheck source=tools/dev/result_lib.sh
. tools/dev/result_lib.sh

reap_world() {
    local w=$1 p pids left
    for _ in 1 2 3; do
        pids=""
        for p in /proc/[0-9]*; do
            [ -O "$p" ] || continue
            { tr '\0' '\n' < "$p/environ"; } 2> /dev/null | grep -qx "NETWATCH_PROBE=$w" && pids="$pids ${p#/proc/}"
        done
        [ -z "$pids" ] && break
        # shellcheck disable=SC2086
        kill -TERM $pids 2> /dev/null
        sleep 0.4
        left=""
        for p in $pids; do [ -d "/proc/$p" ] && left="$left $p"; done
        # shellcheck disable=SC2086
        [ -n "$left" ] && kill -KILL $left 2> /dev/null
    done
    if [ -n "${KEEP:-}" ]; then echo "(kept: $w)"; else rm -rf "$w"; fi
}

arm_needle() {
    case $1 in
        cacheddns) echo "dns: every probe's label is new (the system path busts caches)" ;;
        onebad)    echo "one bad sample opens no fault" ;;
        forkloop)  echo "gateway: ONE long-lived ping child, no fork per look" ;;
        noverdict) echo "routerdns: the verdict is routerdns" ;;
        german)    echo "clean: the verdict is clean" ;;
    esac
}

arm_patch() {   # arm_patch <tools/aerial copy> <arm>: a lost anchor stops the run
    python3 -I - "$1" "$2" << 'PY'
import sys
d, arm = sys.argv[1:3]
def patch(old, new):
    p = d + "/lares-netwatch"
    s = open(p).read()
    if s.count(old) != 1:
        print("ARM anchor FAIL (%d matches): %r" % (s.count(old), old[:80])); sys.exit(3)
    open(p, "w").write(s.replace(old, new))
    print("ARM step ok: %s" % old[:60].replace("\n", "\\n"))
if arm == "cacheddns":
    patch('def random_label():\n    return "nw" +', 'def random_label():\n    return "nwfixedlabel01" if True else "nw" +')
elif arm == "onebad":
    patch("OPEN_AFTER, CLOSE_AFTER = 3, 5", "OPEN_AFTER, CLOSE_AFTER = 1, 5")
elif arm == "forkloop":
    patch('argv = ["ping", "-n", "-i"', 'argv = ["ping", "-c", "1", "-n", "-i"')
elif arm == "noverdict":
    patch("        verdict = V.verdict(stats)\n        with self.lock:", "        verdict = V.verdict({'durationMs': 1, 'episodes': []})\n        with self.lock:")
elif arm == "german":
    patch('os.environ["LC_ALL"] = "C"  ', 'pass  ')
else:
    print("no such ARM: " + arm); sys.exit(3)
PY
}

judge_arm() {
    local arm=$1 log=$2 needle
    needle=$(arm_needle "$arm")
    if ! rl_clean "$log" | grep -a -q "^$NAME RESULT " || rl_clean "$log" | grep -a -q "^$NAME RESULT FAIL (no result"; then
        echo "$NAME ARM $arm BAD (the armed copy printed no RESULT: it did not run to its end: $log)"; return 1
    fi
    if ! rl_clean "$log" | grep -a -q "^$NAME RESULT FAIL"; then echo "$NAME ARM $arm BAD (it PASSED: the fault is not caught)"; return 1; fi
    if ! rl_clean "$log" | grep -a "^  FAIL" | grep -aqF -- "$needle"; then
        echo "$NAME ARM $arm BAD (failed, but not on '$needle'):"; rl_clean "$log" | grep -a "^  FAIL" | head -5; return 1
    fi
    echo "$NAME ARM $arm FAILED AS IT MUST ('$needle')"
}

one() {   # one [arm]
    local arm=${1:-} W LOG rc tree=$ROOT
    W=$(mktemp -d /tmp/lrn.XXXXXX) || exit 1
    chmod 700 "$W"
    LOG=$W/probe.log
    # shellcheck disable=SC2064
    trap "reap_world '$W'" RETURN
    mkdir -p "$W/home" "$W/cache" "$W/stub"
    if [ -n "$arm" ]; then
        tree=$W/tree
        mkdir -p "$tree/tools"
        cp -r "$ROOT/tools/aerial" "$ROOT/tools/lib" "$tree/tools/"
        find "$tree" -name __pycache__ -prune -exec rm -rf {} +
        arm_patch "$tree/tools/aerial" "$arm" > "$W/arm.log" 2>&1 || { cat "$W/arm.log"; echo "$NAME ARM $arm BAD (its anchor is gone)"; return 1; }
    fi
    env -i HOME="$W/home" PATH="$ROOT/tools/dev/stubs/netwatch:$ROOT/tools/dev/stubs/aerial:/usr/local/bin:/usr/bin:/bin" LANG=C.UTF-8 TERM=dumb \
        XDG_CACHE_HOME="$W/cache" XDG_STATE_HOME="$W/home/state" XDG_CONFIG_HOME="$W/home/config" XDG_RUNTIME_DIR="$W" \
        NETWATCH_PROBE="$W" NETWATCH_STUB_DIR="$W/stub" AERIAL_STUB_DIR="$W/stub" AERIAL_FIXTURES="$ROOT/modules/aerial/data/fixtures" \
        W="$W" TREE="$tree" ROOT="$ROOT" \
        timeout -k 5 600 python3 "$ROOT/tools/dev/netwatch_tool_probe.py" > "$LOG" 2>&1
    rc=$?
    grep -a -v "^$NAME RESULT" "$LOG"
    [ "$rc" -ne 0 ] && [ -z "$arm" ] && [ -s "$W/fake.err" ] && { echo "(fake_nm stderr:)"; head -20 "$W/fake.err"; }
    if [ -n "$arm" ]; then judge_arm "$arm" "$LOG"; return $?; fi
    rl_result "$NAME" "$LOG"
}

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in cacheddns onebad forkloop noverdict german; do
        out=$(one "$a" 2>&1)
        echo "$out" | grep -a "^$NAME ARM"
        rl_isnoresult "$out" && bad=1
        echo "$out" | grep -aq "FAILED AS IT MUST" || bad=1
    done
    if [ "$bad" = 0 ]; then echo "$NAME ARMS RESULT PASS"; else echo "$NAME ARMS RESULT FAIL"; fi
    exit "$bad"
fi
one "${ARM:-}"

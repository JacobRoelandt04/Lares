#!/usr/bin/env bash
# PhoneTip (modules/bridge/data): Bridge's popup on a phone Lares has no drawing of says once a day that it can be drawn, until a button is clicked
# (tools/dev/qml/phone_tip_probe.qml). Offscreen in the sandbox, with a stub notifier; no phone, no window.
#
#   tools/dev/phone_tip_probe.sh        last line: PHONE-TIP RESULT PASS|FAIL
#   ARM=nags     the day is not remembered            -> "once a day" FAILS
#   ARM=forgets  a click does not end it              -> "never told again" FAILS
#   ARM=drawn    a phone somebody drew is told too    -> "is not plain" FAILS
#   ARM=all      every ARM; PHONE-TIP ARMS PASS when each one failed on its words
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${PTP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-phone-tip}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen PTP_INNER=1 ARM="${ARM:-}" bash tools/dev/phone_tip_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
NAME="PHONE-TIP"
F=modules/bridge/data/PhoneTip.qml

run_once() {  # arm -> prints the verdict, returns its status
    local tree log out rc
    tree=$(mktemp -d "$SCRATCH/ptp.XXXXXX") || return 1
    rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
    case "$1" in
        "") ;;
        nags) sed -i 's/told.day === today || //' "$tree/$F" ;;
        forgets) sed -i 's/told.done = true;//' "$tree/$F" ;;
        drawn) sed -i 's/ || s.designs.keyFor(dev, s.settings.devices) !== ""//' "$tree/$F" ;;
        *) echo "unknown ARM $1"; return 3 ;;
    esac
    [ -z "$1" ] || ! cmp -s "$F" "$tree/$F" || { echo "the ARM changed nothing"; return 3; }
    mkdir -p "$tree/ptp/state" "$tree/xdg/config" "$tree/home"
    log="$tree/run.log"
    ( cd "$tree" && env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$tree/xdg/config" XDG_STATE_HOME="$tree/ptp/state" HOME="$tree/home" PTP_DIR="$tree/ptp" \
        timeout 60 quickshell -n -p tools/dev/qml/phone_tip_probe.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "PTP RESULT .*")
    rc=$?
    printf '%s\n' "$out"
    rl_clean "$log" | grep -a "PTP FAIL"
    if [ -z "$1" ] && rl_clean "$log" | rl_platform_noise | grep -aE "WARN|ERROR|TypeError|binding loop"; then echo "PTP FAIL the log warns"; rc=1; fi
    rl_isnoresult "$out" || rm -rf "$tree"   # a verdict that is no result names the log: keep it
    return $rc
}

if [ "${ARM:-}" = all ]; then
    d=$(mktemp -d "$SCRATCH/arms.XXXXXX")
    for a in nags:"once a day" forgets:"never told again" drawn:"is not plain"; do
        ( o=$(run_once "${a%%:*}")
          if printf '%s\n' "$o" | grep -a "PTP FAIL" | grep -aqF "${a#*:}"; then echo "ARM ${a%%:*}: failed as it must"
          else echo "ARM ${a%%:*}: DID NOT FAIL on '${a#*:}': $o"; fi ) > "$d/${a%%:*}" &
    done
    wait
    cat "$d"/*
    if grep -qv "failed as it must" "$d"/*; then v=FAIL; else v=PASS; fi
    rm -rf "$d"
    echo "$NAME ARMS $v"
    [ "$v" = PASS ]; exit
fi
out=$(run_once "${ARM:-}"); rc=$?
printf '%s\n' "$out"
rl_isnoresult "$out" && exit 1
echo "$NAME RESULT $([ "$rc" = 0 ] && echo PASS || echo FAIL)"
exit $rc

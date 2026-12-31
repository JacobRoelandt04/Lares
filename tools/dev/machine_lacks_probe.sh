#!/usr/bin/env bash
# What a machine cannot do stays out of sight, and nothing there is a button that does nothing: the real ShellFrame over mock services that play three made-up machines, their
# machine files written by the real doctor (tools/dev/qml/machine_lacks_probe.qml): a laptop that has everything, a laptop with its graphics in the processor and no
# charge limit, a desktop with one card, no battery, no Wi-Fi and no pacman. And the updates of a machine without yay, on the live service. Offscreen in the sandbox.
#
#   tools/dev/machine_lacks_probe.sh        last line: MACHINE-LACKS RESULT PASS|FAIL
#   ARM=update   updates are there without pacman             -> "the updates' icon" FAILS
#   ARM=yay      a machine without yay is not noticed         -> "no yay" FAILS
#   ARM=reel     the power button offers everything           -> "the power button's items" FAILS
#   ARM=cast     casting without a Wi-Fi card                 -> "casting" FAILS
#   ARM=pill     silicon's pill has every part                -> "silicon's pill" FAILS
#   ARM=words    silicon explains what is not there           -> "silicon says nothing" FAILS
#   ARM=chip     a click on silicon's board always answers    -> "silicon's board" FAILS
#   ARM=board    the board does not ask where the graphics are -> "silicon's board: the small one" FAILS
#   ARM=card     a card that is alone waits for cardwire      -> "a card that is lit" FAILS
#   ARM=radio    a click on aerial's board always answers     -> "aerial's board" FAILS
#   ARM=all      every ARM; MACHINE-LACKS ARMS PASS when each one failed on its words
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${MLP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-machine-lacks}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen MLP_INNER=1 ARM="${ARM:-}" ONLY_ARMS="${ONLY_ARMS:-}" bash tools/dev/machine_lacks_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
NAME="MACHINE-LACKS"
SV=modules/shell/ShellServices.qml

armed() {  # the arm's name -> "file from to words machine", its anchor there exactly once
    case "$1" in
        update) A=("$SV" 'updatesService.available' 'true' "the updates' icon" desktop) ;;
        yay) A=(tools/lib/update_sources.py ' and shutil.which("yay")' '' "no yay" yay) ;;
        reel) A=("$SV" 'services.mock && !services.playsMachine ? s.items' 'true ? s.items' "the power button's items" desktop) ;;
        cast) A=("$SV" ' || !services.can("panorama.cast")' '' "casting" desktop) ;;
        pill) A=(modules/silicon/SiliconBarOwner.qml 'lacks: s && s.lacks ? s.lacks : ({})' 'lacks: ({})' "silicon's pill" desktop) ;;
        words) A=(modules/silicon/data/SiliconModel.js 'out.gpu = lacks.gpu ? "" : ' 'out.gpu = ' "silicon says nothing" desktop) ;;
        chip) A=(modules/silicon/SiliconPopup.qml 'const l = root.vm && root.vm.lacks ? root.vm.lacks : {};' 'const l = {};' "silicon's board" desktop) ;;
        board) A=("$SV" 'graphics: services.playsMachine ? Machine.graphics : ""' 'graphics: ""' "the small one" one-card) ;;
        card) A=(modules/silicon/scene/MotionDirector.qml 'gpuOn: gpu.present === true || gpu.lone === true' 'gpuOn: gpu.present === true' "a card that is lit" desktop) ;;
        radio) A=(modules/aerial/popup/AerialPopup.qml 'return here ? intent : "";' 'return intent;' "aerial's board" desktop) ;;
        *) return 1 ;;
    esac
}

build() {  # folder machine family name: its files, and its machine file as the real doctor writes it
    python3 -B - "$1" "$2" <<'PY' || return 1
import sys
sys.path.insert(0, "tools/dev")
from machine_cases import build
ONE = {"sys/class/power_supply/BAT0/charge_control_end_threshold": None, "sys/class/net/eth0/device/x": None, "sys/class/net/eth0/type": None}
name = sys.argv[2]
build(sys.argv[1], "desktop" if name == "desktop" else "laptop", ONE if name == "one-card" else None, daemon=name != "one-card")
PY
    env -i PATH="$1/bin:/usr/bin" HOME="$1" XDG_CONFIG_HOME="$1" XDG_STATE_HOME="$1/state" LARES_SYSFS_ROOT="$1/sys" LARES_PROC_ROOT="$1/proc" \
        python3 -B tools/shell/lares-doctor.py keep "$3" "$4" no > /dev/null
}

play() {  # tree machine: the machine's run, its lines
    local M="$1/m.$2" want family=arch name="Arch Linux" log="$1/$2.log" out rc
    case "$2" in
        laptop) want='{"power":["sleep","poweroff","reboot","logout","lock"],"update":true,"cast":true,"pill":[true,true,true],"silicon":["tuning","gpu","limit"],"board":[false,true],"aerial":["dip.wifi","dip.bt","bt.scan","beacon","mem","screw","jack","globe"]}' ;;
        one-card) want='{"power":["sleep","poweroff","reboot","logout","lock"],"update":true,"cast":true,"pill":[true,false,true],"silicon":["tuning"],"board":[true,false],"aerial":["dip.wifi","dip.bt","bt.scan","beacon","mem","screw","jack","globe"]}' ;;
        desktop) want='{"power":["poweroff","reboot","logout","lock"],"update":false,"cast":false,"pill":[false,false,false],"silicon":["tuning"],"board":[false,true],"aerial":["jack","globe"]}'
            family=debian name="Debian GNU/Linux" ;;
    esac
    ( cd "$1" && build "$M" "$2" "$family" "$name" ) || { echo "MLP FAIL $2: no machine file"; return 1; }
    # (the desktop cannot sleep either)
    [ "$2" != desktop ] || python3 -c 'import json,sys; p=sys.argv[1]; f=json.load(open(p)); f["cannot"]["power.suspend"]="no sleep"; json.dump(f,open(p,"w"))' "$M/state/lares/machine.json"
    mkdir -p "$M/xdg/theme" "$M/xstate" "$M/cache"; printf '{"theme":"eva","mode":"dark"}\n' > "$M/xdg/theme/state.json"
    ( cd "$1" && env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE HOME="$M" XDG_CONFIG_HOME="$M/xdg" XDG_STATE_HOME="$M/xstate" XDG_CACHE_HOME="$M/cache" LARES_MACHINE_FILE="$M/state/lares/machine.json" \
        LARES_SLEEP_MONITOR=off MLP_WANT="$want" timeout 40 quickshell -p tools/dev/qml/machine_lacks_probe.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "MLP RESULT .*"); rc=$?
    ! rl_isnoresult "$out" || printf '%s\n' "$out"
    rl_clean "$log" | grep -a "MLP \(ok\|FAIL\)" | sed "s/.*MLP \(ok  \|FAIL\) /MLP \1 $2: /"
    return $rc
}
play_yay() {  # tree: the live update service where yay is not there, then is
    local M="$1/m.yay" log="$1/yay.log" out rc
    mkdir -p "$M/bin" "$M/xdg" "$M/state" "$M/cache"
    printf '#!/bin/sh\nexit 2\n' > "$M/bin/checkupdates"; printf '#!/bin/sh\nexit 0\n' > "$M/bin/pacman"; cp "$M/bin/pacman" "$M/bin/flatpak"
    # Give the checker only the stubs and its interpreter: a real yay may be anywhere on PATH.
    chmod +x "$M"/bin/*
    for tool in python3 cp sh; do ln -s "$(command -v "$tool")" "$M/bin/$tool"; done
    ( cd "$1" && env -u WAYLAND_DISPLAY HOME="$M" PATH="$M/bin" XDG_CONFIG_HOME="$M/xdg" XDG_STATE_HOME="$M/state" XDG_CACHE_HOME="$M/cache" MLP_YAY="$M/bin/" \
        "$(command -v timeout)" 40 "$(command -v quickshell)" -p tools/dev/qml/machine_lacks_yay.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "MLP RESULT .*"); rc=$?
    ! rl_isnoresult "$out" || printf '%s\n' "$out"
    rl_clean "$log" | grep -a "MLP \(ok\|FAIL\)" | sed "s/.*MLP \(ok  \|FAIL\) /MLP \1 /"
    return $rc
}

run_once() {  # arm: prints the lines, returns the verdict (3: the arm has nothing to hold on to)
    local tree A=() rc=0 m d
    tree=$(mktemp -d "$SCRATCH/mlp.XXXXXX") || return 1
    rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
    if [ -n "$1" ]; then
        armed "$1" || { echo "unknown ARM $1"; return 3; }
        python3 - "$tree/${A[0]}" "${A[1]}" "${A[2]}" <<'PY' || return 3
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print("anchor found %d times in %s" % (s.count(a), p)); sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
    fi
    d=$(mktemp -d "$tree/out.XXXXXX")
    for m in $([ -n "$1" ] && echo "${A[4]}" || echo laptop one-card desktop yay); do
        ( if [ "$m" = yay ]; then play_yay "$tree"; else play "$tree" "$m"; fi; echo $? > "$d/$m.rc" ) > "$d/$m" &
    done
    wait
    for m in "$d"/*.rc; do cat "${m%.rc}"; [ "$(cat "$m")" = 0 ] || rc=1; done
    [ "$rc" != 0 ] && [ -z "$1" ] && echo "(kept: $tree)" || rm -rf "$tree"
    return $rc
}

if [ "${ARM:-}" = all ]; then
    d=$(mktemp -d "$SCRATCH/arms.XXXXXX")
    for a in ${ONLY_ARMS:-update yay reel cast pill words chip board card radio}; do
        while [ "$(jobs -rp | wc -l)" -ge 3 ]; do wait -n; done
        ( armed "$a"; o=$(run_once "$a"); rc=$?
          if [ "$rc" = 3 ] || rl_isnoresult "$o"; then echo "ARM $a: proves nothing: $o"
          elif printf '%s\n' "$o" | grep -a "MLP FAIL" | grep -aqF "${A[3]}"; then echo "ARM $a: failed as it must"
          else echo "ARM $a: DID NOT FAIL on '${A[3]}': $o"; fi ) > "$d/$a" &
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
echo "$NAME RESULT $([ "$rc" = 0 ] && echo PASS || echo FAIL)"
exit "$rc"

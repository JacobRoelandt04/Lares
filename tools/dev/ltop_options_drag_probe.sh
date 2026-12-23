#!/usr/bin/env bash
# ltop_options_drag_probe.sh -- ltop's options: a column dragged to a new place (modules/ltop/parts/LtopOptions.qml `moved`), pressed, moved
# and released for real on the real component (tools/dev/qml/ltop_options_drag_probe.qml), every frame sampled.
#
#   tools/dev/ltop_options_drag_probe.sh       LTOP_OPTIONS_DRAG RESULT PASS | FAIL (<n>/<n> checks)
#   OUT=<dir> ...      keeps the mid-drag PNGs there (pid-down-a/b/c, cpu-up-a/b/c)
#   ARM=nogap ...      the rows snap to the gap: "the gap opens while the hand drags" goes red
#   ARM=wrongindex ... moved says the index one past the right one: "emits moved(pid, 2)" goes red
#   ARM=all            both: LTOP_OPTIONS_DRAG ARMS RESULT PASS | FAIL
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
if [ "${ARM:-}" = all ]; then
    bad=""
    for a in nogap wrongindex; do
        out=$(ARM=$a "$0" 2>&1); rc=$?
        echo "$out" | tail -1
        [ "$rc" -eq 0 ] || bad="$bad $a"
    done
    [ -z "$bad" ] && { echo "LTOP_OPTIONS_DRAG ARMS RESULT PASS"; exit 0; }
    echo "LTOP_OPTIONS_DRAG ARMS RESULT FAIL ($bad)"; exit 1
fi
D="$(mktemp -d "${SCRATCH:-/tmp}/lopd.XXXXXX")"
KEEP_D=0
trap '[ "$KEEP_D" = 1 ] || [ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/out"
cat > "$D/arm.py" <<'ARMPY'
import sys
p, a, b = sys.argv[1:4]
s = open(p).read()
if s.count(a) != 1:
    print("ARM anchor gone (%d): %r" % (s.count(a), a[:80])); sys.exit(1)
open(p, "w").write(s.replace(a, b))
ARMPY
ARMCMD="" NEEDLE=""
F=modules/ltop/parts/LtopOptions.qml
arm() { ARMCMD="python3 $D/arm.py $1 $(printf '%q' "$2") $(printf '%q' "$3")"; NEEDLE=$4; }
case "${ARM:-}" in
    "") ;;
    nogap) arm $F 'enabled: o._live && !r.carried' 'enabled: false' 'the gap opens while the hand drags' ;;
    wrongindex) arm $F 'o.moved(o._dragKey, o._gap);' 'o.moved(o._dragKey, o._gap + 1);' 'emits moved(pid, 2)' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"${ARMCMD:+$ARMCMD; }"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QML_DISABLE_DISTANCEFIELD=1 LOPTD_OUT='"$D"'/out XDG_CONFIG_HOME='"$D"'/config XDG_CACHE_HOME='"$D"'/cache XDG_STATE_HOME='"$D"'/state timeout 90 quickshell -p tools/dev/qml/ltop_options_drag_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o 'LOPTD FAIL.*'
rl_clean "$D/log" | grep -a -E 'Binding loop|non-existent|Unable to assign|TypeError|ReferenceError' | head -5
if [ -n "${ARM:-}" ]; then
    if rl_clean "$D/log" | grep -a 'LOPTD FAIL' | grep -a -q -F -e "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    if ! rl_has "$D/log" 'LOPTD RESULT'; then KEEP_D=1; echo "ARM $ARM: the armed copy did not load -- it proves nothing ($D/log)"; exit 1; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result LTOP_OPTIONS_DRAG "$D/log" 'LOPTD RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP_D=1; printf '%s\n' "$res"; exit 1; fi
if rl_has "$D/log" 'Binding loop|non-existent|Unable to assign|TypeError|ReferenceError'; then rc=1; res="LOPTD RESULT FAIL (warnings in the log: $D/log)"; KEEP_D=1; fi
if [ -n "${OUT:-}" ]; then mkdir -p "$OUT"; cp "$D"/out/*.png "$OUT"/ 2>/dev/null; fi
[ "$rc" -eq 0 ] || KEEP_D=1
printf '%s\n' "$res" | sed 's/^LOPTD RESULT/LTOP_OPTIONS_DRAG RESULT/'
exit $rc

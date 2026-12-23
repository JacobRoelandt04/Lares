#!/usr/bin/env bash
# gooey_stack_probe.sh -- THE POPUP STACK (GooeyEngine): a popup a key opens with no button of its own (the clipboard, the
# launcher, the picker, ltop: `popup.stack`) opens over another without closing it for good, and each close goes back one
# step (round 4, feedback/ltop.md "Active window behaviour": a real stack, up to four memories). The real engine, offscreen, in a
# sandbox copy (tools/dev/qml/gooey_stack_probe.qml).
#
#   tools/dev/gooey_stack_probe.sh              GOOEY_STACK RESULT PASS|FAIL
#   ARM=onelevel tools/dev/gooey_stack_probe.sh   the stack holds one memory (round 3's): must FAIL ("each close goes back")
#   ARM=nofilter tools/dev/gooey_stack_probe.sh   a joiner opening is not taken out of the stack: must FAIL ("taken out")
#   ARM=keepstale tools/dev/gooey_stack_probe.sh  a close that gives nothing back keeps the stack: must FAIL ("forgets")
#   ARM=all                                        every arm, each must fail its own check
# Nothing touches the desktop: offscreen, a private config / cache / state home.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
NAME=GOOEY_STACK
if [ "${ARM:-}" = all ]; then
    bad=0
    for a in onelevel:"each close goes back" nofilter:"taken out" keepstale:"forgets"; do
        arm="${a%%:*}"; needle="${a#*:}"
        out="$(ARM="$arm" "$0" 2>&1)"
        if printf '%s\n' "$out" | grep -q "^STACK FAIL .*$needle"; then
            echo "GOOEY_STACK ok   ARM=$arm fails its check ($needle)"
        else
            echo "GOOEY_STACK FAIL ARM=$arm did not fail its check ($needle)"; printf '%s\n' "$out" | tail -3; bad=1
        fi
    done
    echo "GOOEY_STACK RESULT $([ $bad = 0 ] && echo PASS || echo FAIL) (arms)"
    exit $bad
fi
D="$(mktemp -d "${SCRATCH:-/tmp}/gooeystack.XXXXXX")"
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/cache" "$D/state"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"
E=modules/bar/gooey/GooeyEngine.qml
patch() { printf "python3 -c \"import sys; p='%s'; s=open(p).read(); a=%s; b=%s; n=s.count(a); print('ARM anchor', n); sys.exit(1) if n != 1 else open(p,'w').write(s.replace(a, b))\"" "$E" "$1" "$2"; }
case "${ARM:-}" in
    "") ARMCMD="" ;;
    onelevel) ARMCMD="$(patch "'while (rest.length > Math.max(1, engine.stackDepth))'" "'while (rest.length > 1)'")" ;;
    nofilter) ARMCMD="$(patch "'const rest = engine._stack.filter(e => e.ownerId !== ownerId);'" "'const rest = engine._stack.slice();'")" ;;
    keepstale) ARMCMD="$(patch "'        engine.dropStack();'" "''")" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"${ARMCMD:+$ARMCMD; }"'env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="'"$D/cfg"'" XDG_CACHE_HOME="'"$D/cache"'" XDG_STATE_HOME="'"$D/state"'" QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi RUN=1 timeout 120 quickshell -p tools/dev/qml/gooey_stack_probe.qml > "'"$D"'/log" 2>&1 || true'
SANDBOX="${SANDBOX:-/tmp/lares-sandbox-gooey-stack}" tools/dev/sandbox.sh bash -c "$run" > "$D/run.log" 2>&1
grep -h "ARM anchor" "$D/run.log" "$D/log" 2>/dev/null
grep -ho "STACK \(ok\|FAIL\) .*" "$D/log" 2>/dev/null
res="$(grep -ho "GOOEY_STACK RESULT [A-Z]*.*" "$D/log" 2>/dev/null | tail -1)"
if [ -z "$res" ]; then
    echo "GOOEY_STACK RESULT FAIL (no result: the probe did not load or did not finish)"; tail -5 "$D/log" "$D/run.log" 2>/dev/null; exit 1
fi
echo "$res"
case "$res" in *PASS*) exit 0 ;; *) exit 1 ;; esac

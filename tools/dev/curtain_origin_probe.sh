#!/usr/bin/env bash
# curtain_origin_probe.sh -- where the theme curtain starts (shell.jsonc `theme.curtainOrigin`: cursor | static | dynamic):
# tools/dev/qml/curtain_origin_probe.qml, offscreen, in a sandbox copy. ThemeControl with no config; nothing runs, nothing of the
# machine is touched.
#
#   tools/dev/curtain_origin_probe.sh                CURTAIN_ORIGIN RESULT PASS | FAIL
#   ARM=nostatic  static gives no share (the pointer is used): "static: the middle of the output" red
#   ARM=nocloud   dynamic draws uniformly over the clamp: "dynamic: biased towards the middle" red
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-cop}"
D="$(mktemp -d "${SCRATCH:-/tmp}/cop.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/state" "$D/cache"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"
ARMCMD="" NEEDLE=""
arm() {   # arm <file> <old> <new>
    printf '%s' "$2" > "$D/arm.from"; printf '%s' "$3" > "$D/arm.to"
    ARMCMD="python3 -c 'import sys; p=sys.argv[1]; a=open(sys.argv[2]).read(); b=open(sys.argv[3]).read(); s=open(p).read(); sys.exit(\"ARM anchor gone\") if s.count(a)!=1 else open(p,\"w\").write(s.replace(a,b))' $1 $D/arm.from $D/arm.to; "
}
case "${ARM:-}" in
    "") ;;
    nostatic) arm modules/shell/ThemeControl.qml '            return { x: 0.5, y: 0.5 };' '            return null;'; NEEDLE="static: the middle of the output" ;;
    nocloud) arm modules/shell/ThemeControl.qml '            return Math.max(0.12, Math.min(0.88, 0.5 + 0.15 * z));' '            return 0.12 + 0.76 * v;'; NEEDLE="dynamic: biased towards the middle" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"$ARMCMD"'env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CONFIG_HOME='"$D"'/cfg XDG_STATE_HOME='"$D"'/state XDG_CACHE_HOME='"$D"'/cache timeout 60 quickshell -p tools/dev/qml/curtain_origin_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o -E 'COP (ok|FAIL) .*'
warn=$(rl_clean "$D/log" | rl_platform_noise | grep -a -E 'WARN|ERROR|Unable to assign|Binding loop|non-existent|TypeError|ReferenceError' | head -5)
[ -z "$warn" ] || echo "COP FAIL warnings: $warn"
if [ -n "${ARM:-}" ]; then
    if rl_has "$D/log" 'ARM anchor gone'; then echo "ARM $ARM: its anchor is gone -- it proves nothing"; exit 1; fi
    if ! rl_has "$D/log" 'COP RESULT'; then KEEP=1; echo "ARM $ARM: the armed copy did not load -- it proves nothing ($D/log)"; exit 1; fi
    if rl_clean "$D/log" | grep -a 'COP FAIL' | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result CURTAIN_ORIGIN "$D/log" 'COP RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
[ -z "$warn" ] || rc=1
printf '%s\n' "$res" | sed 's/^COP RESULT/CURTAIN_ORIGIN RESULT/' | { [ "$rc" = 0 ] && cat || sed 's/RESULT PASS/RESULT FAIL/'; }
exit $rc

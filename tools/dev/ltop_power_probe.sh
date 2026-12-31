#!/usr/bin/env bash
# ltop_power_probe.sh -- ltop's total power in QML (tools/dev/qml/ltop_power_probe.qml, offscreen, in a sandbox copy): PictureProbe's
# luminance on known pictures, then LtopPower fed scripted ticks -- the battery's watts while discharging, the screen sampler's asks,
# the lessons that teach the model and end, the estimate on AC within 6 %, the sensor winning, another place, power.estimate off, and
# power-model.json written and read back by a second LtopPower. A private state dir and a stand-in backlight file; nothing of the
# machine is read but PanelBacklight's own read-only scan. The fit's numbers are tools/dev/ltop_power_cases.js's (node, quick tier).
#
#   tools/dev/ltop_power_probe.sh                 LTOP_POWER_PROBE RESULT PASS | FAIL
#   ARM=nosensor   the sensor is not looked at first                   -> "sensor: on AC the sensor wins"
#   ARM=noload     power-model.json is not read at the start            -> "state: power-model.json brings the model back"
#   ARM=nolearn    no sample reaches the model                          -> "estimate: the model learned on battery"
#   ARM=blind      the quick ticks go on while the screen is not seen     -> "lesson: rests while the screen is not"
#   ARM=noplace    nobody asks where the model is                         -> "place: a new one brings a lesson back"
#   ARM=noluma     PictureProbe sums no luminance                        -> "luma: grey"
#   ARM=openblind  the sampler does not speed up with ltop open on AC    -> "sampler: ltop open on AC asks every 5 s"
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-ltopp}"
D="$(mktemp -d "${SCRATCH:-/tmp}/ltopp.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/state" "$D/cache" "$D/tmp"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"
printf '60\n' > "$D/brightness"
ARMCMD="" NEEDLE=""
arm() {   # arm <file> <old> <new>
    printf '%s' "$2" > "$D/arm.from"; printf '%s' "$3" > "$D/arm.to"
    ARMCMD="python3 -c 'import sys; p=sys.argv[1]; a=open(sys.argv[2]).read(); b=open(sys.argv[3]).read(); s=open(p).read(); sys.exit(\"ARM anchor gone\") if s.count(a)!=1 else open(p,\"w\").write(s.replace(a,b))' $1 $D/arm.from $D/arm.to; "
}
case "${ARM:-}" in
    "") ;;
    nosensor) arm modules/ltop/data/LtopPowerModel.js 'if (o.sensorW !== null)
        return' 'if (false)
        return'; NEEDLE="sensor: on AC the sensor wins" ;;
    noload) arm modules/ltop/data/LtopPower.qml 'root._loaded = text ? JSON.parse(text) : null;' 'root._loaded = null;'; NEEDLE="state: power-model.json brings the model back" ;;
    nolearn) arm modules/ltop/data/LtopPowerModel.js '    addSample(m, x, tr.yL, opts);' ''; NEEDLE="estimate: the model learned on battery" ;;
    blind) arm modules/ltop/data/LtopPower.qml 'root._due && (root._seen || !root._looks)' 'root._due'; NEEDLE="lesson: rests while the screen is not" ;;
    noplace) arm modules/ltop/data/LtopPower.qml 'P.at(root._model, root.place, wall)' 'false'; NEEDLE="place: a new one brings a lesson back" ;;
    noluma) arm modules/common/components/PictureProbe.qml 'sum += lum[code] || 0;' 'sum += 0;'; NEEDLE="luma: grey" ;;
    openblind) arm modules/ltop/data/LtopPower.qml 'readonly property int lumaIntervalMs: root.open ? 5000 : 20000' 'readonly property int lumaIntervalMs: 20000'; NEEDLE="sampler: ltop open on AC asks every 5 s" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"$ARMCMD"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi LTOPP_STATE='"$D"'/state/lares/ltop LTOPP_BL='"$D"'/brightness LTOPP_TMP='"$D"'/tmp XDG_CONFIG_HOME='"$D"'/cfg XDG_STATE_HOME='"$D"'/state XDG_CACHE_HOME='"$D"'/cache timeout 120 quickshell -p tools/dev/qml/ltop_power_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o -E 'LTOPP .*'
warn=$(rl_clean "$D/log" | grep -a -E 'WARN|ERROR|TypeError|Unable to assign|Binding loop|ReferenceError' | grep -a -v -F 'This plugin does not support setting window masks' | rl_platform_noise | head -5)
[ -n "$warn" ] && printf '%s\n' "$warn"
if [ -n "${ARM:-}" ]; then
    if ! rl_has "$D/log" 'LTOP_POWER_PROBE RESULT'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; cp "$D/log" "${TMPDIR:-/tmp}/ltop_power_probe.log"; echo "LTOP_POWER_PROBE RESULT FAIL (no result: ${TMPDIR:-/tmp}/ltop_power_probe.log)"; exit 1; fi
    if rl_clean "$D/log" | grep -a 'LTOPP .* FAIL' | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result LTOP_POWER_PROBE "$D/log" 'LTOP_POWER_PROBE RESULT .*'); rc=$?
if rl_isnoresult "$res"; then cp "$D/log" "${TMPDIR:-/tmp}/ltop_power_probe.log"; printf '%s\n' "$res"; exit 1; fi
if [ -n "$warn" ]; then echo "LTOP_POWER_PROBE RESULT FAIL (warnings)"; exit 1; fi
printf '%s\n' "$res"
exit $rc

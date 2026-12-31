#!/usr/bin/env bash
# ltop_shell_probe.sh -- ltop in the MOCK shell (tools/dev/qml/ltop_shell_probe.qml: one ShellServices, one ShellFrame, the real
# engine and ShortcutRouter, offscreen, in a sandbox copy): the key opens it bottom-left and closes it, no letter closes it, Escape
# leaves the filter and then closes, the keyboard is held (PopupKeys keyHeld) without a grab, the processes are listed and sorted, t + Yes
# signals one's own process, a resize is kept for the next open, a beat under the theme crossfade waits for its end. Nothing of the machine is reached (the mock daemon).
#
#   tools/dev/ltop_shell_probe.sh                 LTOP_SHELL RESULT PASS | FAIL
#   LTOP_SHOT=<png> tools/dev/ltop_shell_probe.sh  also the window once ltop stands
#   ARM=qcloses   q answers as Escape                              -> "letters: none closes"
#   ARM=escclose  Escape closes over the filter                     -> "escape: leaves the filter"
#   ARM=nosize    a resize is not handed to the service             -> "size: kept by the service"
#   ARM=nohold    a beat under the theme crossfade lands at once   -> "theme: a beat under the fade waits"
#   ARM=nocorner  round 1's plain open (cornerAnim2D false)           -> "open: from the corner on both axes"
#   ARM=norelease the interval stays asked after the close           -> "interval: let go once closed"
#   ARM=noview    the view is not handed to the service               -> "view: kept in view.json"
#   ARM=pluslost  + / - expand and collapse only (round 1)            -> "interval: - steps down"
#   ARM=ringlen   the rings sized by the history's length (round 2)   -> "rings: the daemon's size"
#   ARM=nofirst   no `history` for an ltopd of the first protocol      -> "first: the past"
#   ARM=stale     only the rows of a tick are the list                -> "rows: one that stood still stays"
#   ARM=forget    the list goes as the popup does, not as ltopd is told -> "rows: whole after one goes"
#   ARM=chatty    ltopd ticks on as if ltop were open                 -> "closed: a tick in five minutes"
#   ARM=twice     a change is said at once, not once a turn             -> "open: one tick for it"
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-ltops}"
D="$(mktemp -d "${SCRATCH:-/tmp}/ltops.XXXXXX")"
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
    ringlen) arm modules/ltop/data/LtopService.qml 'root._cap = Math.max(60, Number(root.hello.historyCap) || 1800);' 'root._cap = Math.max(60, root.histLen);'; NEEDLE="rings: the daemon's size" ;;
    nofirst) arm modules/ltop/data/LtopService.qml 'if (!(m.v >= 2))' 'if (false)'; NEEDLE="first: the past" ;;
    stale) arm modules/ltop/data/LtopService.qml 'const byPid = root._byPid;' 'const byPid = root._byPid = {};'; NEEDLE="rows: one that stood still stays" ;;
    forget) arm modules/ltop/data/LtopService.qml '    property var _shown: []         // [{ by, what }]' '    property var _shown: []
    onProcsShownChanged: root._forgetProcs()'; NEEDLE="rows: whole after one goes" ;;
    chatty) arm modules/ltop/data/LtopService.qml 'powerModel.lesson ? 5000 : 300000' 'powerModel.lesson ? 5000 : 1000'; NEEDLE="closed: a tick in five minutes" ;;
    twice) arm modules/ltop/data/LtopService.qml 'on_AsksChanged: Qt.callLater(root._tell)' 'on_AsksChanged: root._tell()'; NEEDLE="open: one tick for it" ;;
    qcloses) arm modules/ltop/data/LtopModel.js 'case "q": return "";' 'case "q": return "escape";'; NEEDLE="letters: none closes" ;;
    escclose) arm modules/ltop/LtopPopup.qml 'onBack: pop._cancelFilter() }' 'tries: () => { pop._cancelFilter(); return false; } }'; NEEDLE="escape: leaves the filter" ;;
    nosize) arm modules/ltop/LtopOwner.qml 'owner.service.saveSize(w, h, shift);' 'void 0;'; NEEDLE="size: kept by the service" ;;
    nohold) arm modules/ltop/data/LtopService.qml 'if (Theme.crossfading)
                root._heldTicks.push(m);' 'if (false)
                root._heldTicks.push(m);'; NEEDLE="theme: a beat under the fade waits" ;;
    nocorner) arm modules/ltop/LtopOwner.qml 'stack: true; corner: true }' 'stack: true }'; NEEDLE="open: from the corner on both axes" ;;
    norelease) arm modules/ltop/LtopOwner.qml 'const want = owner.popupMine && !!owner.service;' 'const want = owner._rateHeld || (owner.popupMine && !!owner.service);'; NEEDLE="interval: let go once closed" ;;
    noview) arm modules/ltop/LtopPopup.qml 'on_ViewChanged: if (pop._restored && pop.service) pop.service.saveView(pop._view)' 'on_ViewChanged: void 0'; NEEDLE="view: kept in view.json" ;;
    pluslost) arm modules/ltop/data/LtopModel.js 'case "-": return c.tree && c.selected ? "collapse" : "rate-down";' 'case "-": return c.tree ? "collapse" : "";'; NEEDLE="interval: - steps down" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
shot="${LTOP_SHOT:-}"
run='set -e; '"$ARMCMD"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QML_DISABLE_DISTANCEFIELD=1 LTOP_SHOT='"$shot"' XDG_CONFIG_HOME='"$D"'/cfg XDG_STATE_HOME='"$D"'/state XDG_CACHE_HOME='"$D"'/cache timeout 120 quickshell -p tools/dev/qml/ltop_shell_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o -E 'LTOPS .*'
# The mock shell has warnings of its own; ltop's are ltop's.
ltopwarn=$(rl_clean "$D/log" | grep -a -E 'WARN|ERROR|TypeError|Unable to assign|Binding loop' | grep -a -i 'ltop' | rl_platform_noise | head -5)
[ -n "$ltopwarn" ] && printf '%s\n' "$ltopwarn"
if [ -n "${ARM:-}" ]; then
    if ! rl_has "$D/log" 'LTOP_SHELL RESULT'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; cp "$D/log" "${TMPDIR:-/tmp}/ltop_shell_probe.log"; echo "LTOP_SHELL RESULT FAIL (no result: ${TMPDIR:-/tmp}/ltop_shell_probe.log)"; exit 1; fi
    if rl_clean "$D/log" | grep -a 'LTOPS .* FAIL' | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result LTOP_SHELL "$D/log" 'LTOP_SHELL RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
if [ -n "$ltopwarn" ]; then echo "LTOP_SHELL RESULT FAIL (warnings)"; exit 1; fi
printf '%s\n' "$res"
exit $rc

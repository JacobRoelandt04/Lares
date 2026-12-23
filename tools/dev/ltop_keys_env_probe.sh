#!/usr/bin/env bash
# ltop_keys_env_probe.sh -- ltop opened by its key keeps the keyboard and leaves the pointer to the windows, and once the pointer
# has been on it the keys follow the pointer (PopupKeys "keyHeld"; feedback/ltop.md "Active window behaviour";
# docs/contracts/popup_keys.md). The REAL shell.qml on its mock services (LtopMock) in the nested Hyprland of
# tools/dev/lock_env.sh, beside an app (tools/dev/qml/notes_keys_client.qml as `lares-lkc`: a toplevel that logs its clicks,
# wheels and keys). The checks are tools/dev/ltop_keys_env_probe.py: opens, wheel, filter, visit, handback, open.
#
#   tools/dev/ltop_keys_env_probe.sh              LTOP_KEYS RESULT PASS | FAIL
#   ARM=grab   tools/dev/ltop_keys_env_probe.sh   the old owner: a HyprlandFocusGrab over the bar window while key-opened (the
#                                                 content asks for no keyboard meanwhile): a focus grab takes the pointer from
#                                                 every other window, "LK wheel FAIL" must show (the user's bug)
#   ARM=hover  tools/dev/ltop_keys_env_probe.sh   the key-opened popup is "hover" from the start (onDemand, no pointer on it):
#                                                 the letters typed at once do not reach ltop, "LK filter FAIL" must show
#
# The sandbox copy's LtopPopup logs its filter (`LTOPKEYS filter "<text>"`): the probe reads what ltop received from there.
# Runs in its own sandbox copy and its own nested env (LOCK_ENV, default lkeys); nothing reaches the desktop.
{
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$PWD"
. "$ROOT/tools/dev/result_lib.sh"
E="$ROOT/tools/dev/lock_env.sh"
export LOCK_ENV="${LOCK_ENV:-lkeys}"
SANDBOX="${SANDBOX:-${SCRATCH:-/tmp}/lares-sandbox-lkeys}"
SCR="${SCRATCH:-/tmp}/ltop-keys-$LOCK_ENV"
QPID=""; SPID=""; _cleaned=0; _ok=0
cleanup() {
    [ "$_cleaned" = 1 ] && return
    _cleaned=1
    [ -n "$SPID" ] && kill "$SPID" 2> /dev/null
    [ -n "$QPID" ] && kill "$QPID" 2> /dev/null
    "$E" down > /dev/null 2>&1
    wait 2> /dev/null
    rm -rf "$SANDBOX"
    [ "$_ok" = 1 ] && [ "${LK_KEEP:-0}" != 1 ] && rm -rf "$SCR"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM HUP
rm -rf "$SCR"; mkdir -p "$SCR"
SANDBOX="$SANDBOX" tools/dev/sandbox.sh > /dev/null || { echo "LTOP_KEYS RESULT FAIL (the sandbox did not sync)"; exit 1; }
SB="$SANDBOX"

arm() {  # file count from to
    python3 - "$@" <<'PY' || { echo "ARM ${ARM:-}: anchor check failed"; exit 2; }
import sys
p, n, a, b = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
s = open(p, encoding="utf-8").read()
c = s.count(a)
if c != n:
    print(f"FAIL  anchor found {c} times in {p}, expected {n}: {a[:70]!r}")
    sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
    [ -n "${ARM:-}" ] && echo "ARMED ${ARM:-} in $(basename "$1")"
}
# the probe's ear in the copy: ltop says its filter
ARM= arm "$SB/modules/ltop/LtopPopup.qml" 1 '    property string filter: ""
' '    property string filter: ""
    onFilterChanged: console.log("LTOPKEYS filter " + JSON.stringify(pop.filter))
'
case "${ARM:-}" in
    "") ;;
    grab)
        # the owner as it was before PopupKeys (commit 730b0065): the grab over the bar window, the content asking for none
        arm "$SB/modules/ltop/LtopOwner.qml" 1 '    property var config: ({})
' '    property var config: ({})
    HyprlandFocusGrab {
        active: owner.keyOpened && owner.popupMine && owner.grabWindows.length > 0
        windows: owner.grabWindows
        onCleared: owner.engine.keyOwners = []
    }
'
        arm "$SB/modules/ltop/LtopOwner.qml" 1 'import "../common/popup"' 'import "../common/popup"
import Quickshell.Hyprland'
        arm "$SB/modules/ltop/LtopOwner.qml" 1 'keyMode: "keyHeld"' 'keyMode: "none"' ;;
    hover) arm "$SB/modules/ltop/LtopOwner.qml" 1 'keyMode: "keyHeld"' 'keyMode: "hover"' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

"$E" down > /dev/null 2>&1
OUTPUTS=1 "$E" up > /dev/null || { echo "LTOP_KEYS RESULT FAIL (the nested Hyprland did not come up)"; exit 1; }
"$E" hyprctl eval 'hl.layer_rule({ name = "lares_bar_noanim", match = { namespace = "^lares-bar$" }, no_anim = true })' > /dev/null

CLOG="$SCR/client.log"; SLOG="$SCR/shell.log"
"$E" run env NKC_RUN=1 NKC_TITLE=lares-lkc QS_DISABLE_CRASH_HANDLER=1 quickshell -n -p "$SB/tools/dev/qml/notes_keys_client.qml" > "$CLOG" 2>&1 &
QPID=$!
for _ in $(seq 1 100); do grep -aq "NKC ready" "$CLOG" 2> /dev/null && break; sleep 0.2; done
grep -aq "NKC ready" "$CLOG" || { rl_noresult LTOP_KEYS "$CLOG"; exit 1; }

"$E" run env SHELL_SERVICES=mock SHELL_FOCUS=live QS_DISABLE_CRASH_HANDLER=1 QS_DISABLE_FILE_WATCHER=1 quickshell -n -p "$SB/shell.qml" > "$SLOG" 2>&1 &
SPID=$!
for _ in $(seq 1 300); do
    grep -aq "LARES ready" "$SLOG" 2> /dev/null && break
    kill -0 "$SPID" 2> /dev/null || break
    sleep 0.3
done
grep -aq "LARES ready" "$SLOG" || { rl_noresult LTOP_KEYS "$SLOG"; exit 1; }
sleep 3

python3 tools/dev/ltop_keys_env_probe.py "$ROOT" "$SB" "$LOCK_ENV" "$CLOG" "$SLOG" 2>&1 | tee "$SCR/checks.log" | grep -a "^LK " | grep -av "^LK SUMMARY"
rc=${PIPESTATUS[0]}
sum=$(grep -a "^LK SUMMARY" "$SCR/checks.log" | tail -1 | sed 's/^LK SUMMARY //')
if [ -n "${ARM:-}" ]; then
    case "$ARM" in grab) need="LK wheel FAIL" ;; hover) need="LK filter FAIL" ;; esac
    if grep -aq "^$need" "$SCR/checks.log"; then echo "ARM $ARM: failed as it must ($need)"; exit 0; fi
    [ -z "$sum" ] && { echo "ARM $ARM: the armed run gave no summary -- it proves nothing (see $SCR)"; exit 1; }
    echo "ARM $ARM: DID NOT FAIL -- '$need' did not show"; exit 1
fi
fail=0
[ "$rc" = 0 ] || fail=1
kill -0 "$SPID" 2> /dev/null || { echo "    FAIL the shell died during the run (see $SLOG)"; fail=1; }
warns=$(rl_clean "$SLOG" | rl_platform_noise | grep -aE "^\s*(WARN|ERROR)|Unable to assign|Binding loop|non-existent property" \
    | grep -avE "quickshell.tooling|--- WARNING ---|actually running wayland|does not support setting window masks|Failed to register with host portal|Could not load icon|Qt 6\.12\.0 but the system")
if [ -n "$warns" ]; then
    echo "    FAIL the shell's log complains:"; printf '%s\n' "$warns" | sed 's/^ *//' | sort | uniq -c | sort -rn | head -8 | sed 's/^/        /'
    fail=1
fi
if [ "$fail" = 0 ]; then echo "LTOP_KEYS RESULT PASS ($sum)"; _ok=1; exit 0; fi
echo "LTOP_KEYS RESULT FAIL (${sum:-no summary}; see $SCR)"
exit 1
}

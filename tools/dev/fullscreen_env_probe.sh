#!/usr/bin/env bash
# fullscreen_env_probe.sh -- the shell and a FULLSCREEN window: what stands under it is out of reach (no click, no wheel, no key, no
# Escape, nothing drawn above it), what floats over it is the user's, and all of it is back when the fullscreen ends (ShellScreen, OVER A
# FULLSCREEN WINDOW; GooeyEngine.popupCovered; feedback/general.md "Lares' role and fullscreen focussed windows"). The REAL shell.qml on its
# mock services in the nested Hyprland of tools/dev/lock_env.sh, two outputs, beside an app that logs its clicks, wheels and keys
# (tools/dev/qml/notes_keys_client.qml as `lares-game`). The scenes are tools/dev/fullscreen_env_probe.py's.
#
#   tools/dev/fullscreen_env_probe.sh [scene ...]   FULLSCREEN RESULT PASS | FAIL        (about a minute; no scene named: all)
#   ARM=<name> tools/dev/fullscreen_env_probe.sh    one fault in the copy, and the scene it must break:
#     escape    a covered popup still wants Escape                              -> covered.escape
#     focused   fullscreen is the FOCUSED screen's alone                        -> focus.away
#     keys      the keyboard of a covered popup is let go in no frame           -> keys.game
#     stack     a joiner gives a covered popup back at once                     -> joiner.close
#     maximized a maximized window counts as fullscreen                         -> maximized
#     bridge    the floating chain's bodies are related to nothing              -> chain
#     edge      the shell's ring and shadow go with the bars                    -> chain.edge
#     born      a window that maps under a fullscreen one stays on Top          -> born.unseen
#               (it shows only when the first frame is drawn before the shell hears of the fullscreen: ARM=all tries an arm up to three times)
#   ARM=all    every one of them, three at a time: FULLSCREEN ARMS RESULT PASS | FAIL
#
# Runs in its own sandbox copy and its own nested env (LOCK_ENV, default fs); nothing reaches the desktop.
{
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$PWD"
. "$ROOT/tools/dev/result_lib.sh"
ARMS="escape focused keys stack maximized bridge edge born"
if [ "${ARM:-}" = all ]; then
    # (numbered, not named: Hyprland's socket lies deep in the env's folder, and a path of 108 characters is too long for one)
    out=$(printf '%s\n' $ARMS | awk '{ print $1, NR }' | xargs -P 3 -L 1 sh -c 'for i in 1 2 3; do o=$(ARM="$2" LOCK_ENV="$1$3" SANDBOX= "$0" 2>&1) && break; done; echo "$o"' "$ROOT/tools/dev/fullscreen_env_probe.sh" "${LOCK_ENV:-fs}" 2>&1)
    printf '%s\n' "$out" | grep -a "^ARM\|RESULT FAIL"
    n=$(printf '%s\n' "$out" | grep -ac "failed as it must")
    [ "$n" = "$(echo $ARMS | wc -w)" ] && { echo "FULLSCREEN ARMS RESULT PASS ($n)"; exit 0; }
    echo "FULLSCREEN ARMS RESULT FAIL ($n of $(echo $ARMS | wc -w) failed as they must)"; exit 1
fi
E="$ROOT/tools/dev/lock_env.sh"
export LOCK_ENV="${LOCK_ENV:-fs}"
SANDBOX="${SANDBOX:-${SCRATCH:-/tmp}/lares-sandbox-$LOCK_ENV}"
SCR="${SCRATCH:-/tmp}/fullscreen-$LOCK_ENV"
QPID=""; _cleaned=0; _ok=0
cleanup() {
    [ "$_cleaned" = 1 ] && return
    _cleaned=1
    [ -s "$SCR/shell.pid" ] && kill "$(cat "$SCR/shell.pid")" 2> /dev/null
    [ -n "$QPID" ] && kill "$QPID" 2> /dev/null
    "$E" down > /dev/null 2>&1
    wait 2> /dev/null
    rm -rf "$SANDBOX"
    [ "$_ok" = 1 ] && [ "${FS_KEEP:-0}" != 1 ] && rm -rf "$SCR"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM HUP
rm -rf "$SCR"; mkdir -p "$SCR"
SANDBOX="$SANDBOX" tools/dev/sandbox.sh > /dev/null || { echo "FULLSCREEN RESULT FAIL (the sandbox did not sync)"; exit 1; }
SB="$SANDBOX"

arm() {  # file from to
    python3 - "$SB/$1" "$2" "$3" <<'PY' || { echo "FULLSCREEN RESULT FAIL (${ARM:-the copy}: anchor check failed)"; exit 2; }
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print(f"FAIL  anchor found {s.count(a)} times in {p}: {a[:70]!r}")
    sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}
FRAME=modules/shell/ShellFrame.qml; SCREEN=modules/shell/ShellScreen.qml; ENGINE=modules/bar/gooey/GooeyEngine.qml
# (without the warm-up after a start: its shaders compile on the CPU here and hold the shell's thread for up to 13 s, a key pressed then waits that long)
arm $FRAME 'property bool prewarm: true' 'property bool prewarm: false'
scenes="$*"; need=""
case "${ARM:-}" in
    "") ;;
    escape) scenes=covered; need="FS covered.escape FAIL"
        arm $FRAME 'gooeyEngine.popupOpen && !gooeyEngine.popupCovered && !frame' 'gooeyEngine.popupOpen && !frame' ;;
    focused) scenes=focus; need="FS focus.away FAIL"
        arm $FRAME 'frame.screenName !== "" && frame.services.focus.fullscreenOn(frame.screenName)' \
            'frame.services.focus.name === frame.screenName && frame.services.focus.fullscreen' ;;
    keys) scenes=keys; need="FS keys.game FAIL"
        arm $SCREEN 'win._keysTold !== "none" || !win._drawn' '!win._drawn' ;;
    stack) scenes=joiner; need="FS joiner.close FAIL"
        arm $ENGINE 'if (back.covered && engine.fullscreenHere)' 'if (false)' ;;
    maximized) scenes=maximized; need="FS maximized FAIL"
        arm modules/common/system/HyprWs.js '(Number(w.fullscreen) & 2) !== 0' 'Number(w.fullscreen) !== 0' ;;
    bridge) scenes=chain; need="FS chain FAIL"
        arm $ENGINE 'body.adrift = engine._bodyIdOf(engine._chainRoot(S));' 'body.free = true;' ;;
    edge) scenes=chain; need="FS chain.edge FAIL"
        arm $FRAME 'borderWidth: ShellEdge.ring' 'borderWidth: ShellEdge.ring * (1 - frame.hideT)' ;;
    born) scenes=born; need="FS born.unseen FAIL"
        arm $SCREEN 'win._keysTold !== "none" || !win._drawn || win.remapping || Date.now() - win._newOnTopAt < win.newOnTopMs' 'win._keysTold !== "none"' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

"$E" down > /dev/null 2>&1
OUTPUTS=2 "$E" up > /dev/null || { echo "FULLSCREEN RESULT FAIL (the nested Hyprland did not come up)"; exit 1; }
"$E" hyprctl eval 'hl.layer_rule({ name = "lares_bar_noanim", match = { namespace = "^lares-bar$" }, no_anim = true })' > /dev/null

CLOG="$SCR/client.log"; SLOG="$SCR/shell.log"
"$E" run env NKC_RUN=1 NKC_TITLE=lares-game QS_DISABLE_CRASH_HANDLER=1 quickshell -n -p "$SB/tools/dev/qml/notes_keys_client.qml" > "$CLOG" 2>&1 &
QPID=$!
"$E" run env SHELL_SERVICES=mock SHELL_FOCUS=live SHELL_ESC=live QS_DISABLE_CRASH_HANDLER=1 QS_DISABLE_FILE_WATCHER=1 quickshell -n -p "$SB/shell.qml" > "$SLOG" 2>&1 &
SPID=$!
echo "$SPID" > "$SCR/shell.pid"
for _ in $(seq 1 300); do
    grep -aq "LARES ready" "$SLOG" 2> /dev/null && grep -aq "NKC ready" "$CLOG" 2> /dev/null && break
    kill -0 "$SPID" 2> /dev/null || break
    sleep 0.2
done
grep -aq "NKC ready" "$CLOG" || { rl_noresult FULLSCREEN "$CLOG"; exit 1; }
grep -aq "LARES ready" "$SLOG" || { rl_noresult FULLSCREEN "$SLOG"; exit 1; }
sleep 1

# shellcheck disable=SC2086
python3 tools/dev/fullscreen_env_probe.py "$ROOT" "$SB" "$LOCK_ENV" "$CLOG" "$SLOG" "$SCR/shell.pid" $scenes 2>&1 | tee "$SCR/checks.log" | grep -a "^FS \|Error" | grep -av "^FS SUMMARY"
rc=${PIPESTATUS[0]}
sum=$(grep -a "^FS SUMMARY" "$SCR/checks.log" | tail -1 | sed 's/^FS SUMMARY //')
if [ -n "${ARM:-}" ]; then
    if grep -aq "^$need" "$SCR/checks.log"; then echo "ARM $ARM: failed as it must ($need)"; _ok=1; exit 0; fi
    [ -z "$sum" ] && { echo "ARM $ARM: the armed run gave no summary -- it proves nothing (see $SCR)"; exit 1; }
    echo "ARM $ARM: DID NOT FAIL -- '$need' did not show"; exit 1
fi
fail=0
[ "$rc" = 0 ] || fail=1
kill -0 "$(cat "$SCR/shell.pid")" 2> /dev/null || { echo "    FAIL the shell died during the run (see $SLOG)"; fail=1; }
warns=$(for l in "$SLOG" "$SLOG.born"; do [ -e "$l" ] && rl_clean "$l"; done | rl_platform_noise | grep -aE "^\s*(WARN|ERROR)|Unable to assign|Binding loop|non-existent property" \
    | grep -avE "quickshell.tooling|--- WARNING ---|actually running wayland|does not support setting window masks|Failed to register with host portal|Could not load icon|Qt 6\.12\.0 but the system")
if [ -n "$warns" ]; then
    echo "    FAIL the shell's log complains:"; printf '%s\n' "$warns" | sed 's/^ *//' | sort | uniq -c | sort -rn | head -8 | sed 's/^/        /'
    fail=1
fi
if [ "$fail" = 0 ]; then echo "FULLSCREEN RESULT PASS ($sum)"; _ok=1; exit 0; fi
echo "FULLSCREEN RESULT FAIL (${sum:-no summary}; see $SCR)"
exit 1
}

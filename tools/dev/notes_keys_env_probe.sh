#!/usr/bin/env bash
# notes_keys_env_probe.sh -- the notes popup opened by key keeps the keyboard and leaves the pointer to the other windows
# (feedback/notes.md "Scrolling while open"): the REAL shell.qml on its mock services in the nested Hyprland of
# tools/dev/lock_env.sh, beside an app (tools/dev/qml/notes_keys_client.qml: a toplevel that logs its clicks, wheels and keys).
# The checks are tools/dev/notes_keys_env_probe.py: opens, pointer, open, typed, bind.
#
#   tools/dev/notes_keys_env_probe.sh              NOTES_KEYS RESULT PASS | FAIL
#   ARM=nohold  tools/dev/notes_keys_env_probe.sh   notes.jsonc holdKeys false (the popup as it was, Alt+N's focus grab): the click
#                                                   on the app (a window without the focus) passes and takes the keys with it,
#                                                   "NK typed FAIL" must show. (On the FOCUSED window the grab eats the click and
#                                                   closes notes instead: measured, the user's "cannot click".)
#   ARM=onDemand tools/dev/notes_keys_env_probe.sh  the held popup asks for an on-demand keyboard (PopupKeys "hover"): the click on the app takes the
#                                                   keys with it, "NK typed FAIL" must show
#
# Two app windows (`lares-nkc`, the one clicked, and `lares-nkc2`, clicked before notes opens), so the click on the app is a
# click in a window that does NOT have the focus: on-demand, it would take the keys.
#
# Runs in its own sandbox copy and its own nested env (LOCK_ENV, default nkeys); nothing reaches the desktop.
{
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$PWD"
. "$ROOT/tools/dev/result_lib.sh"
E="$ROOT/tools/dev/lock_env.sh"
export LOCK_ENV="${LOCK_ENV:-nkeys}"
SANDBOX="${SANDBOX:-${SCRATCH:-/tmp}/lares-sandbox-nkeys}"
SCR="${SCRATCH:-/tmp}/notes-keys-$LOCK_ENV"
QPID=""; QPID2=""; SPID=""; _cleaned=0; _ok=0
cleanup() {
    [ "$_cleaned" = 1 ] && return
    _cleaned=1
    [ -n "$SPID" ] && kill "$SPID" 2> /dev/null
    [ -n "$QPID" ] && kill "$QPID" 2> /dev/null
    [ -n "$QPID2" ] && kill "$QPID2" 2> /dev/null
    "$E" down > /dev/null 2>&1
    wait 2> /dev/null
    rm -rf "$SANDBOX"
    [ "$_ok" = 1 ] && [ "${NK_KEEP:-0}" != 1 ] && rm -rf "$SCR"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM HUP
rm -rf "$SCR"; mkdir -p "$SCR"
SANDBOX="$SANDBOX" tools/dev/sandbox.sh > /dev/null || { echo "NOTES_KEYS RESULT FAIL (the sandbox did not sync)"; exit 1; }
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
    echo "ARMED ${ARM:-} in $(basename "$1")"
}
HOLD=true
case "${ARM:-}" in
    "") ;;
    nohold) HOLD=false ;;
    onDemand) arm "$SB/modules/notes/NotesBarOwner.qml" 1 'keyMode: owner.holdKeys ? "held" : "keyGrab"' 'keyMode: owner.holdKeys ? "hover" : "keyGrab"' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

"$E" down > /dev/null 2>&1
OUTPUTS=1 "$E" up > /dev/null || { echo "NOTES_KEYS RESULT FAIL (the nested Hyprland did not come up)"; exit 1; }
"$E" hyprctl eval 'hl.layer_rule({ name = "lares_bar_noanim", match = { namespace = "^lares-bar$" }, no_anim = true })' > /dev/null
MOCK="$("$E" dir)/state/lares-shell-mock"
mkdir -p "$MOCK/config" "$MOCK/notes"
printf '{ "openAt": "new", "holdKeys": %s }\n' "$HOLD" > "$MOCK/config/notes.jsonc"

CLOG="$SCR/client.log"; SLOG="$SCR/shell.log"
"$E" run env NKC_RUN=1 QS_DISABLE_CRASH_HANDLER=1 quickshell -n -p "$SB/tools/dev/qml/notes_keys_client.qml" > "$CLOG" 2>&1 &
QPID=$!
for _ in $(seq 1 100); do grep -aq "NKC ready" "$CLOG" 2> /dev/null && break; sleep 0.2; done
grep -aq "NKC ready" "$CLOG" || { rl_noresult NOTES_KEYS "$CLOG"; exit 1; }
CLOG2="$SCR/client2.log"
"$E" run env NKC_RUN=1 NKC_TITLE=lares-nkc2 QS_DISABLE_CRASH_HANDLER=1 quickshell -p "$SB/tools/dev/qml/notes_keys_client.qml" > "$CLOG2" 2>&1 &
QPID2=$!
for _ in $(seq 1 100); do grep -aq "NKC ready" "$CLOG2" 2> /dev/null && break; sleep 0.2; done
grep -aq "NKC ready" "$CLOG2" || { rl_noresult NOTES_KEYS "$CLOG2"; exit 1; }

"$E" run env SHELL_SERVICES=mock SHELL_FOCUS=live QS_DISABLE_CRASH_HANDLER=1 QS_DISABLE_FILE_WATCHER=1 quickshell -n -p "$SB/shell.qml" > "$SLOG" 2>&1 &
SPID=$!
for _ in $(seq 1 300); do
    grep -aq "LARES ready" "$SLOG" 2> /dev/null && break
    kill -0 "$SPID" 2> /dev/null || break
    sleep 0.3
done
grep -aq "LARES ready" "$SLOG" || { rl_noresult NOTES_KEYS "$SLOG"; exit 1; }
sleep 3

python3 tools/dev/notes_keys_env_probe.py "$ROOT" "$SB" "$LOCK_ENV" "$CLOG" "$MOCK/notes" 2>&1 | tee "$SCR/checks.log" | grep -a "^NK " | grep -av "^NK SUMMARY"
rc=${PIPESTATUS[0]}
sum=$(grep -a "^NK SUMMARY" "$SCR/checks.log" | tail -1 | sed 's/^NK SUMMARY //')
if [ -n "${ARM:-}" ]; then
    case "$ARM" in nohold) need="NK typed FAIL" ;; onDemand) need="NK typed FAIL" ;; esac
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
if [ "$fail" = 0 ]; then echo "NOTES_KEYS RESULT PASS ($sum)"; _ok=1; exit 0; fi
echo "NOTES_KEYS RESULT FAIL (${sum:-no summary}; see $SCR)"
exit 1
}

#!/usr/bin/env bash
# lares_lua_env_probe.sh -- tools/shell/lares.lua in a real Hyprland (nested and headless: tools/dev/lock_env.sh), loaded the way a newcomer does:
# a `lares_keys` table and the one line `lares binds` prints, at the end of the config. What it starts are stand-ins that write their command line down.
#
#   tools/dev/lares_lua_env_probe.sh                 LARES_LUA RESULT PASS | FAIL
#   ARM=silent tools/dev/lares_lua_env_probe.sh      a mistyped action is passed over in silence    -> "a mistyped action is said"
#   ARM=nolock    a volume key gets no { locked = true }                                            -> "the options come with the action"
#   ARM=nostart   the shell is not started                                                          -> "at login, each once"
#
# Checks: the config loads; the keys of the table are bound with their options and carry the action's name; a mistyped action stands in Hyprland's
# own bar of errors (`hyprctl configerrors`); the start lines ran once each, with QS_CONFIG_PATH set; a pressed key runs its command; a
# reload binds each key once and starts nothing again; the line alone, with nothing deployed, is no error.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
mkdir -p "${SCRATCH:-/tmp}"
D="$(mktemp -d "${SCRATCH:-/tmp}/llu.XXXXXX")"
export LOCK_ENV="${LOCK_ENV:-lareslua}"
down() { tools/dev/lock_env.sh down > /dev/null 2>&1; [ -n "${KEEP:-}" ] || rm -rf "$D"; }
trap down EXIT
FAILS=0 FAILED=""
check() { local l=$1; shift; if "$@"; then echo "  ok   $l"; else echo "  FAIL $l"; FAILS=$(( FAILS + 1 )); FAILED+="$l"$'\n'; fi; }
H() { tools/dev/lock_env.sh hyprctl "$@"; }

HOME_="$D/home"; S="$HOME_/.local/state/lares"; LOG="$D/ran"; : > "$LOG"
mkdir -p "$S"/{shell/current/tools/{shell,theme,osd},lock/current/tools/lockscreen} "$HOME_/.config/hypr"
cp tools/shell/lares.lua "$S/shell/current/tools/shell/"
for p in shell/current/tools/shell/lares shell/current/tools/theme/themectl shell/current/tools/osd/shot.sh lock/current/tools/lockscreen/lares-lock-session lock/current/tools/lockscreen/lares-lock-warm; do
    printf '#!/bin/sh\necho "${0##*/} $* | $QS_CONFIG_PATH" >> %s\n' "$LOG" > "$S/$p"; chmod +x "$S/$p"
done
case "${ARM:-}" in
    "") ;;
    silent)  python3 - "$S/shell/current/tools/shell/lares.lua" '    else -- a key' '    elseif false then --' ;;
    nolock)  python3 - "$S/shell/current/tools/shell/lares.lua" 'locked = a.opt == "locked"' 'locked = false' ;;
    nostart) python3 - "$S/shell/current/tools/shell/lares.lua" '    hl.exec_cmd(SH .. "/tools/shell/lares start")' '    --' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac << 'PY'
import sys
p, a, b = sys.argv[1:]
s = open(p).read()
assert s.count(a) == 1, "ARM anchor FAIL"
open(p, "w").write(s.replace(a, b))
PY
case "${ARM:-}" in "") NEEDLE="" ;; silent) NEEDLE="a mistyped action is said" ;; nolock) NEEDLE="the options come with the action" ;; nostart) NEEDLE="at login, each once" ;; esac

# the line as the tool prints it for a home with nothing of Lares in its config
printf 'hl.env("A", "b")\n' > "$HOME_/.config/hypr/hyprland.lua"
LINE=$(env -i HOME="$HOME_" PATH="$PATH" XDG_RUNTIME_DIR="$D" tools/shell/lares binds | grep -o 'pcall(dofile.*')
echo "the line: $LINE"
check "lares binds prints the one line" test -n "$LINE"
LINE=${LINE/os.getenv(\"HOME\")/\"$HOME_\"}             # the nested session keeps the real HOME (lock_env.sh)
EXTRA_LUA="pcall(dofile, \"$HOME_/nothing/here/tools/shell/lares.lua\")
lares_keys = {
    [\"ALT + J\"] = \"restart\",
    [\"ALT + SPACE\"] = \"launcher\",
    [\"XF86AudioMute\"] = \"osd-volume-mute\",
    [\"CAPS + Caps_Lock\"] = \"osd-lockkeys\",
    [\"ALT + K\"] = \"lauchner\",
}
$LINE" OUTPUTS=1 tools/dev/lock_env.sh up > "$D/up.log" 2>&1 || { cat "$D/up.log"; echo "LARES_LUA RESULT FAIL (the nested Hyprland did not come up)"; exit 1; }
binds() { H -j binds | jq -r '.[] | select(.description | startswith("lares:")) | "\(.modmask) \(.key) \(.description) \(.locked) \(.non_consuming)"' | sort; }
want="0 XF86AudioMute lares:osd-volume-mute true false
2 Caps_Lock lares:osd-lockkeys false true
8 J lares:restart false false
8 SPACE lares:launcher false false"
check "the options come with the action, and its name with the bind" test "$(binds)" = "$want"
errors=$(H configerrors)
check "a mistyped action is said in Hyprland's own bar of errors" grep -q 'lares_keys has no action "lauchner"' <<< "$errors"
check "... and nothing else is an error, not even the line that names a file that is not there" test "$(grep -c . <<< "$errors")" -eq 1
for _ in $(seq 1 50); do [ "$(wc -l < "$LOG")" -ge 4 ] && break; sleep 0.1; done
ran() { LC_ALL=C sort "$LOG"; }
Q="$S/shell/current/shell.qml"
check "what starts at login ran, at login, each once, with QS_CONFIG_PATH set" test "$(ran)" = "lares start | $Q
lares-lock-session --boot | $Q
lares-lock-warm --if-stale | $Q
themectl apply --login | $Q"
# (wtype's keys make no bind fire: the keyboard with a laptop's keycodes does -- KEY_LEFTALT 56, KEY_J 36)
. tools/dev/vkbd.sh; vkbd_build "$D/vkbd" || echo "the virtual keyboard did not build"
tools/dev/lock_env.sh run "$D/vkbd" down 56 sleep 50 tap 36 sleep 50 up 56 sleep 300 > "$D/vkbd.log" 2>&1; sleep 0.5
check "a pressed key runs its command" test "$(grep -c '^lares restart' "$LOG")" -eq 1
H reload > /dev/null; sleep 1
# `lares keys` reads that list: a home whose config files say nothing, so that all it knows is Hyprland's own answer
mkdir -p "$D/k/.config/hypr"; printf '#!/bin/sh\nLOCK_ENV="%s" HOME="%s" exec "%s/tools/dev/lock_env.sh" hyprctl "$@"\n' "$LOCK_ENV" "$HOME" "$PWD" > "$D/k/hyprctl"; chmod +x "$D/k/hyprctl"
HOME="$D/k" XDG_CONFIG_HOME="$D/k/.config" XDG_STATE_HOME="$D/k/state" LARES_HYPRCTL="$D/k/hyprctl" tools/shell/lares keys > "$D/keys.out" 2>&1
check "lares keys knows from Hyprland alone which keys are Lares's, and proposes none that is taken" bash -c '
    grep -qE "^  ALT \+ SPACE +launcher " "$1" && grep -qE "^  ALT \+ J +restart " "$1" && grep -qE "^  XF86AudioMute +osd-volume-mute " "$1" &&
    grep -qF "[\"ALT + V\"] = \"clipboard\"" "$1" && ! grep -q "did not answer" "$1"' _ "$D/keys.out"
check "a reload binds each key once" test "$(binds)" = "$want"
check "... and starts nothing again" test "$(grep -c 'lares start\|--boot' "$LOG")" -eq "$([ "${ARM:-}" = nostart ] && echo 1 || echo 2)"
grep -q "lares keys" <<< "$FAILED" && head -12 "$D/keys.out"
if [ -n "$NEEDLE" ]; then
    if grep -qF -- "$NEEDLE" <<< "$FAILED"; then echo "LARES_LUA ARM $ARM RED AS IT MUST ($NEEDLE)"; echo "LARES_LUA RESULT PASS"; exit 0; fi
    echo "LARES_LUA RESULT FAIL (ARM $ARM was not seen)"; exit 1
fi
[ "$FAILS" -eq 0 ] && echo "LARES_LUA RESULT PASS" || { echo "LARES_LUA RESULT FAIL ($FAILS)"; exit 1; }

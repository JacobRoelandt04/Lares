#!/usr/bin/env bash
# special_mark_env_probe.sh -- the mark of a special workspace in the bar (modules/bar/workspaces/SpecialMark.qml, workspaces.jsonc `special`)
# against a real Hyprland: the REAL shell.qml on its mock services, its focus the compositor's, in the nested Hyprland of tools/dev/lock_env.sh
# with two outputs. A window goes to a scratchpad, the mark comes; clicks on it show and hide the scratchpad on the display they are made on.
#
#   tools/dev/special_mark_env_probe.sh            SPECIAL_MARK RESULT PASS | FAIL      (about half a minute)
#   ARM=fullname tools/dev/special_mark_env_probe.sh   a click asks for "special:pad", not "pad"   -> "SM shown FAIL"
#
# Runs in its own sandbox copy and its own nested env (LOCK_ENV, default sm); nothing reaches the desktop. SHOTS=<dir> keeps a picture of each step.
{
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$PWD"
. "$ROOT/tools/dev/result_lib.sh"
E="$ROOT/tools/dev/lock_env.sh"
export LOCK_ENV="${LOCK_ENV:-sm}"
SB="${SANDBOX:-${SCRATCH:-/tmp}/lares-sandbox-$LOCK_ENV}"
SCR="${SCRATCH:-/tmp}/special-$LOCK_ENV"
QPID="" SPID="" _cleaned=0 _ok=0
cleanup() {
    [ "$_cleaned" = 1 ] && return
    _cleaned=1
    [ -n "$SPID" ] && kill "$SPID" 2> /dev/null
    [ -n "$QPID" ] && kill "$QPID" 2> /dev/null
    "$E" down > /dev/null 2>&1
    wait 2> /dev/null
    rm -rf "$SB"
    [ "$_ok" = 1 ] && rm -rf "$SCR"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM HUP
rm -rf "$SCR"; mkdir -p "$SCR/state/lares-shell-mock/config"
printf '{ "special": true }\n' > "$SCR/state/lares-shell-mock/config/workspaces.jsonc"
SANDBOX="$SB" tools/dev/sandbox.sh > /dev/null || { echo "SPECIAL_MARK RESULT FAIL (the sandbox did not sync)"; exit 1; }
need=""
case "${ARM:-}" in
    "") ;;
    fullname) need="SM shown FAIL"
        f="$SB/modules/bar/workspaces/Workspaces.qml"
        [ "$(grep -c 'root._luaString(name)' "$f")" = 1 ] || { echo "SPECIAL_MARK RESULT FAIL (ARM anchor gone)"; exit 2; }
        sed -i 's/root._luaString(name)/root._luaString("special:" + name)/' "$f" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
"$E" down > /dev/null 2>&1
OUTPUTS=2 "$E" up > /dev/null || { echo "SPECIAL_MARK RESULT FAIL (the nested Hyprland did not come up)"; exit 1; }
SLOG="$SCR/shell.log" CLOG="$SCR/client.log"
"$E" run env NKC_RUN=1 NKC_TITLE=lares-pad QS_DISABLE_CRASH_HANDLER=1 quickshell -n -p "$SB/tools/dev/qml/notes_keys_client.qml" > "$CLOG" 2>&1 &
QPID=$!
"$E" run env SHELL_SERVICES=mock SHELL_FOCUS=live XDG_STATE_HOME="$SCR/state" QS_DISABLE_CRASH_HANDLER=1 QS_DISABLE_FILE_WATCHER=1 quickshell -n -p "$SB/shell.qml" > "$SLOG" 2>&1 &
SPID=$!
for _ in $(seq 1 200); do
    grep -aq "LARES ready" "$SLOG" && grep -aq "NKC ready" "$CLOG" && break
    kill -0 "$SPID" 2> /dev/null || break
    sleep 0.2
done
grep -aq "NKC ready" "$CLOG" || { rl_noresult SPECIAL_MARK "$CLOG"; exit 1; }
grep -aq "LARES ready" "$SLOG" || { rl_noresult SPECIAL_MARK "$SLOG"; exit 1; }
sleep 2     # the first second and a half after the screens came up is no move (ShellFrame.lenArmed)
python3 - "$E" "$SB/shell.qml" "${SHOTS:-}" > "$SCR/checks.log" 2>&1 <<'PY'
import json, subprocess, sys, time
E, QML, SHOTS = sys.argv[1:4]
fails = 0
def sh(*a):
    r = subprocess.run([E, *a], capture_output=True, text=True, timeout=20)
    return r.stdout + r.stderr
def hj(what):
    return json.loads(sh("hyprctl", "-j", what))
def bars():
    return json.loads(sh("run", "quickshell", "ipc", "-p", QML, "call", "shell", "probe"))["screens"]
def mark(screen):
    return bars()[screen]["special"]
def shown():
    return {m["name"]: m["specialWorkspace"]["name"] for m in hj("monitors")}
def focus(name):
    sh("hyprctl", "dispatch", 'hl.dsp.focus({ monitor = "' + name + '" })')
def until(cond, limit=4):
    end = time.time() + limit
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.1)
    return False
def say(name, ok, detail=""):
    global fails
    fails += not ok
    if SHOTS:
        time.sleep(0.4)
        sh("shot", f"{SHOTS}/{name}.png")
    print(f"SM {name} {'PASS' if ok else 'FAIL'} ({detail or (shown(), mark('LOCK-1'), mark('LOCK-2'))})", flush=True)
def click(screen):
    ms = hj("monitors")
    m = next(x for x in ms if x["name"] == screen)
    s = bars()[screen]
    k, bar = s["scale"]["frame"], s["special"]["at"]
    x, y = round(m["x"] + bar[0] * k), round(m["y"] + bar[1] * k)
    w = round(max(q["x"] + q["width"] / q["scale"] for q in ms))
    h = round(max(q["y"] + q["height"] / q["scale"] for q in ms))
    sh("point", f"abs {x - 3} {y} {w} {h}", "sleep 60", f"abs {x} {y} {w} {h}", "sleep 60", "click")
lit = lambda: (mark("LOCK-1")["lit"], mark("LOCK-2")["lit"])
P = "special:pad"

before = bars()["LOCK-1"]
say("none", before["special"]["name"] == "" and "mark" not in before["lengths"])
sh("hyprctl", "dispatch", 'hl.dsp.window.move({ workspace = "special:pad", follow = false, window = "title:lares-pad" })')
came = until(lambda: mark("LOCK-1")["name"] == mark("LOCK-2")["name"] == "pad")
time.sleep(0.4)
now = bars()["LOCK-1"]
say("comes", came and lit() == (False, False) and now["lengths"]["centre"] - before["lengths"]["centre"] == now["lengths"].get("mark"))
focus("LOCK-1")
click("LOCK-1")
say("shown", until(lambda: shown()["LOCK-1"] == P and lit() == (True, False)))
# shown on LOCK-1, which has the focus: a click on LOCK-2's mark brings it to LOCK-2
click("LOCK-2")
say("taken", until(lambda: shown() == {"LOCK-1": "", "LOCK-2": P} and lit() == (False, True)))
click("LOCK-2")
say("hidden", until(lambda: set(shown().values()) == {""} and lit() == (False, False)) and mark("LOCK-2")["name"] == "pad")
sh("hyprctl", "dispatch", 'hl.dsp.window.move({ workspace = "1", follow = false, window = "title:lares-pad" })')
gone = until(lambda: mark("LOCK-1")["name"] == mark("LOCK-2")["name"] == "")
time.sleep(0.4)
say("goes", gone and bars()["LOCK-1"]["lengths"] == before["lengths"])
print(f"SM SUMMARY {6 - fails}/6")
PY
grep -a "^SM [a-z]\|Error" "$SCR/checks.log"
sum=$(grep -a "^SM SUMMARY" "$SCR/checks.log" | sed 's/^SM SUMMARY //')
if [ -n "${ARM:-}" ]; then
    if grep -aq "^$need" "$SCR/checks.log"; then echo "ARM $ARM: failed as it must"; _ok=1; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL on '$need' (see $SCR)"; exit 1
fi
if [ "$sum" = 6/6 ] && kill -0 "$SPID" 2> /dev/null; then echo "SPECIAL_MARK RESULT PASS ($sum)"; _ok=1; exit 0; fi
echo "SPECIAL_MARK RESULT FAIL (${sum:-no summary}; see $SCR)"
exit 1
}

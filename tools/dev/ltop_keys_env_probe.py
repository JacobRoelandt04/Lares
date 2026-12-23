#!/usr/bin/env python3
"""The checks of tools/dev/ltop_keys_env_probe.sh: ltop opened BY ITS KEY over an app, in the real shell (mock services) in the
nested Hyprland of tools/dev/lock_env.sh. feedback/ltop.md "Active window behaviour"; PopupKeys "keyHeld".

  ARGV:  <root> <sandbox> <lock_env_name> <client_log> <shell_log>

The app is tools/dev/qml/notes_keys_client.qml titled `lares-lkc` (it logs every click, wheel and key it gets); ltop's filter
is read from the sandbox copy's `LTOPKEYS filter "<text>"` lines. Prints one `LK <name> PASS|FAIL (...)` per check, then
`LK SUMMARY <passed>/<total>`; exits 0 when none failed.

  opens     ltop opens by its global with the pointer resting on the app
  wheel     with ltop open, wheels over the app reach the app (no click first: the user's bug)
  filter    "/" and letters typed at once (no hover) start ltop's filter, and the app gets none of them
  visit     after the pointer has moved onto ltop, letters still reach ltop
  handback  then a click on the app, and letters typed reach the app, not ltop
  open      ltop is still open after all of it
"""
import json
import os
import re
import subprocess
import sys
import time

ROOT, SB, ENVNAME, CLIENT_LOG, SHELL_LOG = sys.argv[1:6]
E = os.path.join(ROOT, "tools", "dev", "lock_env.sh")
ENV = dict(os.environ, LOCK_ENV=ENVNAME)
SHELL_QML = os.path.join(SB, "shell.qml")
fails = 0
checks = 0


def sh(*args, timeout=30):
    r = subprocess.run(list(args), cwd=ROOT, env=ENV, capture_output=True, text=True, timeout=timeout)
    return (r.stdout or "") + (r.stderr or "")


def say(name, ok, detail=""):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
    print(f"LK {name} {'PASS' if ok else 'FAIL'}" + (f" ({detail})" if detail else ""), flush=True)


def hj(what):
    try:
        return json.loads(sh(E, "hyprctl", "-j", what))
    except ValueError:
        return []


def probe():
    for _ in range(6):
        t = sh(E, "run", "quickshell", "ipc", "-p", SHELL_QML, "call", "shell", "probe")
        try:
            return json.loads(t)
        except ValueError:
            time.sleep(0.3)
    return {"screens": {}}


def ltop_popup():
    for s in probe().get("screens", {}).values():
        p = s.get("popup") or {}
        if p.get("open") and p.get("owner") == "ltop" and p.get("phase") == "open":
            return p, s
    return None


def wait_for(cond, timeout=8.0, step=0.2):
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            v = cond()
        except Exception:
            v = None
        if v:
            return v
        time.sleep(step)
    return None


def extent():
    ms = hj("monitors")
    x1 = max(m["x"] + m["width"] / m["scale"] for m in ms)
    y1 = max(m["y"] + m["height"] / m["scale"] for m in ms)
    return round(x1), round(y1)


def point(x, y):
    w, h = extent()
    return f"abs {round(x)} {round(y)} {w} {h}"


def client_lines(kind):
    try:
        txt = open(CLIENT_LOG, errors="ignore").read()
    except OSError:
        return []
    return re.findall(r"NKC " + kind + r" (.*)", txt)


def letters(lines):
    return [k for k in lines if re.search(r'"[a-z/]"', k)]


def ltop_filter():
    try:
        txt = open(SHELL_LOG, errors="ignore").read()
    except OSError:
        return ""
    got = re.findall(r'LTOPKEYS filter (".*")', txt)
    return json.loads(got[-1]) if got else ""


def type_(word):
    # wtype's first key as F24: a bare keycode 9 is the shell's Escape bind
    sh(E, "run", "wtype", "-p", "F24", "--", word)


def global_ltop():
    return sh(E, "hyprctl", "dispatch", 'hl.dsp.global("lares:ltop")').strip()


app = [c for c in hj("clients") if c.get("title") == "lares-lkc"]
if not app:
    print("LK SUMMARY 0/1 (the app's window is not listed)")
    sys.exit(1)
(ax, ay), (aw, ah) = app[0]["at"], app[0]["size"]

# the app has the focus and the pointer, as a user would leave it (a focus dispatch warps the pointer, so a click)
cx, cy = ax + aw // 2, ay + ah // 2
sh(E, "point", point(cx - 3, cy), "sleep 80", point(cx, cy), "sleep 120", "click")
time.sleep(0.6)
say("setup", (hj("activewindow") or {}).get("title", "") == "lares-lkc", "the app has the focus before ltop opens")

global_ltop()
got = wait_for(ltop_popup, 10)
say("opens", bool(got), "ltop opened by its global")
if not got:
    print(f"LK SUMMARY {checks - fails}/{checks}")
    sys.exit(1)
time.sleep(1.0)
pop, scr = got
bx, by, bw, bh = pop.get("box") or [0, 0, 0, 0]
print(f"LK note: ltop's box {pop.get('box')}, keyboardFocus {scr.get('keyboardFocus')!r}, app at {ax},{ay} {aw}x{ah}", flush=True)


def inside_box(x, y):
    return bx <= x < bx + bw and by <= y < by + bh


# a spot on the app away from ltop (it rises from the bottom-left corner): the app's top right, else any free corner
spot = None
for fx, fy in ((0.85, 0.15), (0.85, 0.5), (0.15, 0.15), (0.5, 0.15), (0.85, 0.85)):
    x, y = ax + aw * fx, ay + ah * fy
    if not inside_box(x, y):
        spot = (round(x), round(y))
        break
if spot is None:
    print("LK SUMMARY 0/1 (ltop covers the whole app: no spot to wheel on)")
    sys.exit(1)
px, py = spot

# (1) the wheel, with the pointer moved over the app only (no click)
n_wheel = len(client_lines("wheel"))
sh(E, "point", point(px - 20, py - 10), "sleep 80", point(px, py), "sleep 150", "wheel 15", "sleep 150", "wheel 15", "sleep 200")
time.sleep(0.8)
dw = len(client_lines("wheel")) - n_wheel
say("wheel", dw >= 1, f"the app got {dw} wheel(s) with ltop open")

# (2) letters typed at once (the pointer still on the app): ltop's filter
n_key = len(client_lines("key"))
type_("/kq")
time.sleep(1.0)
leaked = letters(client_lines("key")[n_key:])
f1 = ltop_filter()
say("filter", f1 == "kq" and not leaked, f"ltop's filter {f1!r}; the app got {len(leaked)} letter key(s)")

# (3a) the pointer moves onto ltop (two motions inside its box), letters still reach ltop
lx, ly = round(bx + bw * 0.5), round(by + bh * 0.4)
sh(E, "point", point(lx - 6, ly - 4), "sleep 100", point(lx, ly), "sleep 150", point(lx + 4, ly + 3), "sleep 200")
time.sleep(0.5)
n_key = len(client_lines("key"))
type_("z")
time.sleep(0.8)
leaked = letters(client_lines("key")[n_key:])
f2 = ltop_filter()
say("visit", f2 == "kqz" and not leaked, f"after the pointer visited ltop, its filter {f2!r}; the app got {len(leaked)} letter key(s)")

# (3b) a click on the app, then letters: the app's
sh(E, "point", point(px - 8, py), "sleep 100", point(px, py), "sleep 150", "click")
time.sleep(0.8)
n_key = len(client_lines("key"))
type_("abc")
time.sleep(1.0)
got_keys = letters(client_lines("key")[n_key:])
f3 = ltop_filter()
say("handback", len(got_keys) >= 3 and f3 == f2, f"after a click on the app it got {len(got_keys)} letter key(s); ltop's filter {f3!r}")
say("open", bool(ltop_popup()), "ltop is still open")

global_ltop()
wait_for(lambda: not ltop_popup(), 6)
print(f"LK SUMMARY {checks - fails}/{checks}")
sys.exit(1 if fails else 0)

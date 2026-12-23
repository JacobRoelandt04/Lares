#!/usr/bin/env python3
"""The checks of tools/dev/notes_keys_env_probe.sh: the notes popup opened BY KEY over an app, in the real shell (mock services)
in the nested Hyprland of tools/dev/lock_env.sh. feedback/notes.md "Scrolling while open".

  ARGV:  <root> <sandbox> <lock_env_name> <client_log> <notes_dir>

The app is tools/dev/qml/notes_keys_client.qml (a toplevel that logs every click, wheel and key it gets). Prints one
`NK <name> PASS|FAIL (...)` per check, then `NK SUMMARY <passed>/<total>`; exits 0 when none failed.

  pointer   with notes open (by Alt+N's global), a wheel and a click on the app reach the app
  open      notes is still open after them (nothing outside closes it)
  first     a title typed right after the key opened it (a new note, openAt "new") is the note's, before any click
  typed     a word typed after the click on the app lands in the note, and the app gets none of its keys
  bind      the global still fires while notes holds the keys: a second Alt+N closes it
"""
import glob
import json
import os
import re
import subprocess
import sys
import time

ROOT, SB, ENVNAME, CLIENT_LOG, NOTES_DIR = sys.argv[1:6]
E = os.path.join(ROOT, "tools", "dev", "lock_env.sh")
ENV = dict(os.environ, LOCK_ENV=ENVNAME)
SHELL_QML = os.path.join(SB, "shell.qml")
WORD = "nkzebraword"
FIRST = "nkfirstword"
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
    print(f"NK {name} {'PASS' if ok else 'FAIL'}" + (f" ({detail})" if detail else ""), flush=True)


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


def notes_open():
    for s in probe().get("screens", {}).values():
        p = s.get("popup") or {}
        if p.get("open") and p.get("owner") == "notes" and p.get("phase") == "open":
            return True
    return False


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


def note_text():
    out = ""
    for p in glob.glob(os.path.join(NOTES_DIR, "**", "*.md"), recursive=True):
        try:
            out += os.path.basename(p) + "\n" + open(p, errors="ignore").read() + "\n"
        except OSError:
            pass
    return out


def global_notes():
    return sh(E, "hyprctl", "dispatch", 'hl.dsp.global("lares:notes")').strip()


app = [c for c in hj("clients") if c.get("title") == "lares-nkc"]
if not app:
    print("NK SUMMARY 0/1 (the app's window is not listed)")
    sys.exit(1)
ax, ay = app[0]["at"]
aw, ah = app[0]["size"]
# a spot on the app's right side: the notes popup hangs from the left bar
px, py = ax + aw - 80, ay + ah // 2
# the OTHER app has the focus when notes opens (clicked, as a user would: a focus dispatch warps the pointer), so the click
# on this one is a click in a window without the focus
other = [c for c in hj("clients") if c.get("title") == "lares-nkc2"]
if other:
    (ox, oy), (ow, oh) = other[0]["at"], other[0]["size"]
    qx, qy = ox + ow // 2, oy + oh // 2
    sh(E, "point", point(qx - 3, qy), "sleep 80", point(qx, qy), "sleep 120", "click")
    time.sleep(0.6)
active = (hj("activewindow") or {}).get("title", "")
say("setup", active == "lares-nkc2" and bool(other), f"the focused window before notes opens: {active!r}")

global_notes()
ok = wait_for(notes_open, 10)
say("opens", bool(ok), "notes opened by its global")
time.sleep(1.0)
# typed at once, the pointer still on the app: the key-opened popup has the keys from the start
sh(E, "run", "wtype", "-p", "F24", "--", FIRST + "\nbody ")
time.sleep(0.8)
if os.environ.get("NK_SHOT"):
    sh(E, "shot", os.environ["NK_SHOT"])
# the pointer moves on the app, wheels and clicks there
n_wheel, n_click = len(client_lines("wheel")), len(client_lines("click"))
sh(E, "point", point(px - 20, py - 10), "sleep 80", point(px, py), "sleep 150", "wheel 15", "sleep 150", "wheel 15",
   "sleep 200", "click")
time.sleep(1.0)
now = (hj("activewindow") or {}).get("title", "")
print(f"NK note: the focused window after the click: {now!r}", flush=True)
dw, dc = len(client_lines("wheel")) - n_wheel, len(client_lines("click")) - n_click
say("pointer", dw >= 1 and dc >= 1, f"the app got {dw} wheel(s) and {dc} click(s)")
say("open", notes_open(), "notes is still open after the click on the app")
# the keys: notes, not the app (wtype's first key as F24: a bare keycode 9 is the shell's Escape)
n_key = len(client_lines("key"))
sh(E, "run", "wtype", "-p", "F24", "--", WORD)
time.sleep(1.2)
got = client_lines("key")[n_key:]
leaked = [k for k in got if re.search(r'"[a-z]"', k)]
# closed by its own global: the store writes the note as the popup stops being ours
global_notes()
closed = wait_for(lambda: not notes_open(), 8)
saved = bool(wait_for(lambda: WORD in note_text(), 6))
first = FIRST in note_text()
say("first", first, "the title typed right after the key opened notes is the note's")
say("typed", saved and not leaked, f"note has the word: {saved}; the app got {len(leaked)} letter key(s)")
if not saved:
    files = glob.glob(os.path.join(NOTES_DIR, "**", "*"), recursive=True)
    print("NK note files: " + "; ".join(f"{os.path.relpath(f, NOTES_DIR)}={open(f, errors='ignore').read()[:60]!r}"
                                       for f in files if os.path.isfile(f))[:600] or "NK note files: none", flush=True)
say("bind", bool(closed), "a second press of the global closes notes")
print(f"NK SUMMARY {checks - fails}/{checks}")
sys.exit(1 if fails else 0)

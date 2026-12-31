#!/usr/bin/env python3
"""The checks of tools/dev/fullscreen_env_probe.sh: the shell under and over a fullscreen window (ShellScreen, OVER A FULLSCREEN WINDOW;
GooeyEngine.popupCovered), the real shell on mock services in the nested Hyprland of tools/dev/lock_env.sh, two outputs.

  ARGV:  <root> <sandbox> <lock_env_name> <client_log> <shell_log> <shell_pid_file> [scene ...]

The "game" is tools/dev/qml/notes_keys_client.qml on LOCK-1: it logs every click, wheel and key it gets. Prints one
`FS <name> PASS|FAIL (...)` per check, then `FS SUMMARY <passed>/<total>`; exits 0 when none failed. The scenes:

  covered   a popup is out when the game goes fullscreen: the pointer over its place is the game's, and so is Escape; it stays open
  focus     the focus goes to the other output and back: the shell's window neither draws nor comes above the game
  keys      a popup that HOLDS the keyboard when the game goes fullscreen gives it up: every letter is the game's
  ownkey    the key of the popup that is under the game shows it over the game, and Escape is then the popup's
  joiner    ltop over a game that covers the player: its close brings nothing over the game; the end of the fullscreen gives the player back
  maximized a maximized window is no fullscreen: the bars stay, a popup hangs from its bar
  other     Escape is the game's while a popup is open on the other output, and that popup's once its output has the focus
  chain     ltop's options over the game are joined to ltop (a pixel in the corner between the two is the shell's surface), and both have
            the shell's edge: a ring round them, and past it a shadow on the game
  born      a shell that starts under the game shows nothing, takes nothing, and is there when the fullscreen ends
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

ROOT, SB, ENVNAME, CLIENT_LOG, SHELL_LOG, PIDFILE = sys.argv[1:7]
SCENES = sys.argv[7:] or ["covered", "focus", "keys", "ownkey", "joiner", "maximized", "other", "chain", "born"]
E = os.path.join(ROOT, "tools", "dev", "lock_env.sh")
ENV = dict(os.environ, LOCK_ENV=ENVNAME)
SHELL_QML = os.path.join(SB, "shell.qml")
fails = checks = 0


def sh(*args, timeout=30):
    r = subprocess.run(list(args), cwd=ROOT, env=ENV, capture_output=True, text=True, timeout=timeout)
    return (r.stdout or "") + (r.stderr or "")


def say(name, ok, detail=""):
    global fails, checks
    checks += 1
    fails += not ok
    print(f"FS {name} {'PASS' if ok else 'FAIL'}" + (f" ({detail})" if detail else ""), flush=True)


def hj(what):
    try:
        return json.loads(sh(E, "hyprctl", "-j", what))
    except ValueError:
        return []


def dispatch(what):
    sh(E, "hyprctl", "dispatch", what)


def state(screen="LOCK-1"):
    for _ in range(6):
        try:
            d = json.loads(sh(E, "run", "quickshell", "ipc", "-p", SHELL_QML, "call", "shell", "probe"))
            s = d["screens"][screen]
            s["escapeWanted"] = d["escape"]["wanted"]
            return s
        except (ValueError, KeyError):
            time.sleep(0.2)
    return {"popup": {}, "escapeWanted": None}


def wait(cond, timeout=5.0, step=0.1):
    t0 = time.time()
    while time.time() - t0 < timeout:
        v = cond()
        if v:
            return v
        time.sleep(step)
    return None


def layer(screen="LOCK-1"):
    """(level, counts as above a fullscreen window) of the shell's window, as Hyprland has it"""
    t = sh(E, "hyprctl", "eval", 'for _,l in ipairs(hl.get_layers()) do if l.namespace=="lares-bar" and l.monitor.name=="'
           + screen + '" then error("LAYER "..tostring(l.layer).." "..tostring(l.above_fullscreen)) end end')
    m = re.search(r"LAYER (\d) (\w+)", t)
    return (int(m.group(1)), m.group(2) == "true") if m else (-1, None)


def point(x, y, *then):
    ms = hj("monitors")
    w = round(max(m["x"] + m["width"] / m["scale"] for m in ms))
    h = round(max(m["y"] + m["height"] / m["scale"] for m in ms))
    sh(E, "point", f"abs {round(x) - 4} {round(y)} {w} {h}", "sleep 60", f"abs {round(x)} {round(y)} {w} {h}", "sleep 60", *then)


def heard(kind):
    with open(CLIENT_LOG, errors="ignore") as f:
        return len(re.findall(r"NKC " + kind + " ", f.read()))


def gets(kind, act, n=1):
    """how many of `kind` the game heard from act()"""
    was = heard(kind)
    act()
    wait(lambda: heard(kind) - was >= n, 1.2)
    return heard(kind) - was


def again(ok, act, want):
    """what a failed act() does a while later (late, or never?), and what stands where: for the failure's line"""
    if ok:
        return ""
    s, t0 = state(), time.time()
    lv = layer()
    wait(lambda: act() == want, 6, 0)
    return f"; level {lv}, frozen {s.get('frozen')}, keyboard {s.get('keyboardFocus')}, {'right' if time.time() - t0 < 6 else 'STILL WRONG'} after {time.time() - t0:.1f} s"


def click(x, y):
    return gets("click", lambda: point(x, y, "click"))


def wheel(x, y):
    return gets("wheel", lambda: point(x, y, "wheel 15"))


def keys(*names):
    return gets("key", lambda: sh(E, "key", *names), len(names))


def game():
    return next((c for c in hj("clients") if c.get("title") == "lares-game"), {})


def fullscreen(mode):
    """2 fullscreen, 1 maximized, 0 neither"""
    if game().get("fullscreen") != mode:
        want = mode or game().get("fullscreen")
        dispatch('hl.dsp.window.fullscreen({ window = "title:lares-game"' + (', mode = "maximized"' if want == 1 else "") + " })")
        wait(lambda: game().get("fullscreen") == mode)
    # what the shell makes of it: the read, and the frame that follows it
    wait(lambda: (state().get("fullscreenHere") is True) == (mode == 2), 3)
    time.sleep(0.35)


def key_opens(name, owner=None, screen="LOCK-1", over=False):
    """the popup of that key, open and at rest (`over`: floating over the game)"""
    dispatch(f'hl.dsp.global("lares:{name}")')

    def there():
        p = state(screen)["popup"]
        return p if p.get("open") and p.get("owner") == (owner or name) and p.get("phase") == "open" and (p.get("floating") or not over) else None
    p = wait(there, 8)
    if not p:
        s = state(screen)
        print(f"FS note: the key {name} did not bring its popup in 8 s; popup {s.get('popup')}, layer {layer(screen)}, frozen {s.get('frozen')}, "
              f"focus {[m['name'] for m in hj('monitors') if m['focused']]}", flush=True)
    return p or {}


def shut():
    """back to the start: no fullscreen, nothing open, the game with the focus and the pointer"""
    fullscreen(0)
    for name in ("LOCK-1", "LOCK-2"):
        for _ in range(3):
            if not state(name)["popup"].get("open"):
                break
            dispatch('hl.dsp.global("lares:popup-escape")')
            wait(lambda: not state(name)["popup"].get("open"), 2)
    point(1400, 1100, "click")
    time.sleep(0.4)


def middle(p):
    x, y, w, h = p["box"]
    return x + w / 2, y + h / 2


def remaps():
    with open(SHELL_LOG, errors="ignore") as f:
        return len(re.findall(r"LARES remap LOCK-1 \(", f.read()))


def covered():
    p = key_opens("player")
    if not p:
        return say("covered.opens", False, "the player did not open")
    x, y = middle(p)
    fullscreen(2)
    say("covered.click", click(x, y) == 1 and wheel(x, y) == 1, "a click and a wheel over the unseen player are the game's")
    say("covered.bar", click(1440, 18) == 1, "and one over the unseen bar")
    got = keys("Escape")
    q = state()["popup"]
    say("covered.escape", got == 1 and q.get("open") and not q.get("floating"), f"Escape: the game heard {got}, the player open {q.get('open')}")
    fullscreen(0)
    s = state()
    say("covered.back", s["popup"].get("open") and s["popup"].get("box") == p["box"] and s["hideT"] == 0, "the fullscreen over, the player is where it was")


def focus():
    p = key_opens("player")
    x, y = middle(p)
    fullscreen(2)
    n = remaps()
    point(4000, 700)
    wait(lambda: any(m["name"] == "LOCK-2" and m["focused"] for m in hj("monitors")))
    time.sleep(0.4)
    s = state()
    say("focus.away", s["frozen"] is True, "the focus on the other output, the covered window still does not draw")
    point(x, y)
    time.sleep(0.4)
    lv = layer()
    say("focus.back", remaps() == n and lv == (2, False) and click(x, y) == 1, f"level {lv[0]}, above the game {lv[1]}, {remaps() - n} remaps")


def keyboard():
    p = key_opens("notes")
    say("keys.held", p.get("keyboard") == "exclusive", "the notes, opened by their key, hold the keyboard")
    fullscreen(2)
    got = keys("a", "b", "c")
    x, y = middle(p)
    say("keys.game", got == 3, f"the game heard {got} of 3 letters{again(got == 3, lambda: keys('d'), 1)}")
    say("keys.empty", click(x, y) == 1 and state()["popup"].get("open"), "and a click over the notes; they are still open under it")
    fullscreen(0)
    say("keys.after", state()["keyboardFocus"] == "none", "the fullscreen over, the notes do not take the keyboard by themselves")


def ownkey():
    n = remaps()
    key_opens("player")
    fullscreen(2)
    p = key_opens("player", over=True)
    s = state()
    say("ownkey.over", s["popup"].get("floating") and s["overlay"], "the player's key shows it over the game")
    time.sleep(0.3)
    got = click(*middle(s["popup"])) if p else -1
    more = again(got == 0, lambda: click(*middle(s["popup"])), 0)
    say("ownkey.click", got == 0, f"a click on it is its own (the game heard {got}, {remaps() - n} remaps{more})")
    got = keys("Escape")
    say("ownkey.escape", got == 0 and wait(lambda: not state()["popup"].get("open"), 3), "Escape closes it and does not reach the game")
    say("ownkey.gone", keys("Escape") == 1 and click(1440, 400) == 1, "the next Escape and a click are the game's")


def joiner():
    key_opens("player")
    fullscreen(2)
    p = key_opens("ltop")
    say("joiner.over", p.get("floating") is True, "ltop floats over the game")
    keys("Escape")
    wait(lambda: not state()["popup"].get("open"), 3)
    time.sleep(0.5)
    s = state()
    say("joiner.close", not s["popup"].get("open") and s["keys"]["stacked"] == "player", "its close brings no player over the game")
    fullscreen(0)
    q = wait(lambda: (lambda r: r if r.get("open") and r.get("phase") == "open" else None)(state()["popup"]), 4) or {}
    say("joiner.end", q.get("owner") == "player" and q.get("floating") is False, "the fullscreen over, the player is on its bar again")


def maximized():
    fullscreen(1)
    p = key_opens("clock")
    s = state()
    say("maximized", p.get("floating") is False and s["hideT"] == 0 and s["fullscreenHere"] is False and s["escapeWanted"],
        f"floating {p.get('floating')}, bars away {s.get('hideT')}")


def other():
    point(4000, 700)
    wait(lambda: any(m["name"] == "LOCK-2" and m["focused"] for m in hj("monitors")))
    time.sleep(0.2)
    p = key_opens("clock", screen="LOCK-2")
    say("other.opens", bool(p), "the clock on the other output")
    point(1400, 1100, "click")
    time.sleep(0.3)
    fullscreen(2)
    got = keys("Escape")
    say("other.game", got == 1 and state("LOCK-2")["popup"].get("open"), f"Escape in the game: the game heard {got}, the clock stays")
    point(4300, 900)
    wait(lambda: state()["escapeWanted"], 2)
    keys("Escape")
    say("other.popup", bool(wait(lambda: not state("LOCK-2")["popup"].get("open"), 2)), "with the focus on its output Escape closes the clock")


def picture(name):
    from PIL import Image
    shot = os.path.join(os.path.dirname(SHELL_LOG), name + ".png")
    sh(E, "shot", shot)
    return Image.open(shot).convert("RGB")


def near(a, c):
    return max(abs(i - j) for i, j in zip(a, c)) < 24


def chain():
    fullscreen(2)
    p = key_opens("ltop")
    sh(E, "run", "wtype", "-p", "F24", "--", "o")

    def kid():
        ks = state().get("children") or []
        return ks[0]["box"] if ks and ks[0].get("phase") == "open" else None
    b = wait(kid, 5)
    if not b:
        return say("chain", False, "ltop's options did not open")
    time.sleep(0.3)
    im = picture("chain")
    face = p["box"][0] + p["box"][2]          # ltop's side, which the options stand against
    skin = im.getpixel((round(b[0] + b[2] / 2), round(b[1] + 3)))
    corners = [im.getpixel((round(face + 2), round(y))) for y in (b[1] - 3, b[1] + b[3] + 2)]
    say("chain", state()["popup"].get("floating") is True and all(near(c, skin) for c in corners),
        f"the corners between ltop and its options {corners}, the surface {skin}")
    y = round(b[1] + b[3] / 2)
    side = round(b[0] + b[2])                 # the options' far side (a shadow on a game this dark is a step or two of 255)
    film, ring, shade = im.getpixel((side + 60, y)), im.getpixel((side + 1, y)), im.getpixel((side + 5, y))
    say("chain.edge", not near(ring, film) and not near(ring, skin) and shade != film,
        f"outward from the options: the ring {ring}, the shadow {shade}, the game {film}")


def born():
    fullscreen(2)
    with open(PIDFILE) as f:
        pid = int(f.read())
    os.kill(pid, signal.SIGTERM)
    time.sleep(0.5)
    log = SHELL_LOG + ".born"
    with open(log, "w") as f:
        q = subprocess.Popen([E, "run", "env", "SHELL_SERVICES=mock", "SHELL_FOCUS=live", "SHELL_ESC=live", "QS_DISABLE_CRASH_HANDLER=1",
                              "QS_DISABLE_FILE_WATCHER=1", "quickshell", "-n", "-p", SHELL_QML], cwd=ROOT, env=ENV, stdout=f, stderr=f)
    with open(PIDFILE, "w") as f:
        f.write(str(q.pid))
    wait(lambda: "LARES ready" in open(log, errors="ignore").read(), 60, 0.3)
    time.sleep(0.8)
    im = picture("born")
    bar, film = im.getpixel((1440, 3)), im.getpixel((1440, 1300))
    say("born.unseen", near(bar, film), f"a shell started under the game: {bar} where its bar is, the game {film}")
    say("born.click", click(1440, 18) == 1 and click(120, 18) == 1, "clicks over its bar are the game's")
    fullscreen(0)
    n = click(1440, 18)
    say("born.after", n == 0 and state()["hideT"] == 0, "the fullscreen over, the bar is there and takes them")


ALL = {"covered": covered, "focus": focus, "keys": keyboard, "ownkey": ownkey, "joiner": joiner, "maximized": maximized, "other": other,
       "chain": chain, "born": born}
if not game():
    print("FS SUMMARY 0/1 (the game's window is not listed)")
    sys.exit(1)
for name in SCENES:
    shut()
    try:
        ALL[name]()
    except (KeyError, TypeError, IndexError) as ex:
        say(name, False, f"the scene broke off: {ex!r}")
print(f"FS SUMMARY {checks - fails}/{checks}")
sys.exit(1 if fails else 0)

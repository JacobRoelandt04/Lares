#!/usr/bin/env python3
"""lares-doctor.py -- `lares doctor`'s two middle questions: what is this machine, and what can each module do with it.

    lares-doctor.py look FAMILY NAME yes|no            the machine as JSON: the facts (tools/lib/machine.py has them one by one) and `cannot`, what
                                                       can never work here and why. The distribution's family and name as `lares` read them
                                                       (os_read), and whether SDDM logs somebody in by itself. It only reads
    lares-doctor.py keep FAMILY NAME yes|no            the same, kept in the machine file (below), and `look`: what there is to say of this look.
                                                       `lares doctor --json` prints it
    lares-doctor.py tell SOFTWARE SCREENS SCALES UPDATES
                                                       that JSON, read from stdin, for the eye. SOFTWARE a line of versions; SCREENS what Hyprland says of
                                                       the monitors ([{ name, width, height, scale }], [] outside it); SCALES the shell's own size on
                                                       each (`name=1.25 ...`), as the unseen start worked it out. UPDATES lists available sources
    lares-doctor.py clean                              a text from stdin without what is somebody's own, line by line (`lares doctor --report`): their home,
                                                       their names, this computer's name, mail and network addresses, serial numbers and ids.
                                                       The facts have none of these; a line of a log or a path in a step can

The first question (does the shell start) and the last (what could still be set) are `lares`' own: tools/shell/lares, doctor_cmd.

THE MACHINE FILE, ~/.local/state/lares/machine.json: what the last look found, so that nobody else has to look. No setting: deleted, it is made again
by the next look. The shell looks once at each of its starts (modules/shell/MachineCheck.qml), which takes 0.1 s, so what no notification is worth (a new
kernel, a driver, a socket) is right in it too. `look` is not in the file:

    news     other hardware than the last look found, { title, lines } for a notification, or null. What counts is the model, the graphics cards built
             in and whether there is a battery: never a screen, a card in a dock or a driver
    early    in the first minute of a boot a driver may still be missing that the last look saw: until then the file is not touched and there is no
             news, and this is the seconds to wait before asking again. 0: this look counts
    error    why the file could not be written, "" when it is there
"""
import glob
import ipaddress
import json
import os
import pwd
import re
import socket
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lib"))
import atomic  # noqa: E402
import jsonc  # noqa: E402
import machine  # noqa: E402

SETTLED = 60        # the seconds of a boot in which a driver can be late
MAKERS = {"8086": "Intel", "10de": "NVIDIA", "1002": "AMD"}
# always there: lares.jsonc has no switch for them
FIXED = ["clock", "windowtray", "notifications", "launcher", "osd", "lock", "snapshots"]


def row(name, text):
    print("  %-12s %s" % (name, text))


def plain(name):
    return re.sub(r"\s+", " ", re.sub(r"\((R|TM|C)\)|[®™©]", " ", name)).strip()


def card_name(c):
    """"AD107M [GeForce RTX 4060 Max-Q / Mobile]" -> "NVIDIA GeForce RTX 4060 Max-Q / Mobile"."""
    inner = re.search(r"\[(.*)\]", c["name"])
    name = plain(inner.group(1) if inner else c["name"])
    maker = MAKERS.get(c["id"].split(":")[0], "")
    if not name:
        return ("a card of %s" % maker if maker else "a card") + (" (%s)" % (c["driver"] or c["id"]) if c["driver"] or c["id"] else "")
    return name if name.startswith(maker) else maker + " " + name


def model_name(f):
    """ASUS writes the board's name twice: "15 N1234_N1234"."""
    return re.sub(r"\b(\S+)_\1\b", r"\1", f["model"]["name"]) or "a machine without a name"


def news(old, f):
    """What is other hardware in `f` than in `old`, None when nothing is."""
    if old["model"]["name"] != f["model"]["name"]:
        return {"title": "This is another machine", "lines": ["%s in place of %s" % (model_name(f), model_name(old))]}
    lines = []
    for was, now in machine.pairs(old, f):
        if not was:
            lines.append("New graphics card: " + card_name(now))
        elif not now:
            lines.append("Graphics card gone: " + card_name(was))
        elif was["id"] and now["id"] and was["id"] != now["id"]:
            lines.append("Graphics card: %s in place of %s" % (card_name(now), card_name(was)))
    if bool(old["battery"]) != bool(f["battery"]):
        lines.append("There is a battery now" if f["battery"] else "The battery is gone")
    return {"title": "The hardware has changed", "lines": lines} if lines else None


def keep(f, uptime):
    """The facts of a look, and what there is to say of it; the machine file has them from now on."""
    old, look = machine.last(), {"news": None, "early": max(0, SETTLED - uptime), "error": ""}
    try:
        if old and old["model"] == f["model"]:
            for was, now in machine.pairs(old, f):
                if was and now and now["ports"] is None and (not was["id"] or now["id"] in ("", was["id"])):
                    now["ports"] = was.get("ports")                 # the same card, and no driver has it now
                elif not now and f["model"]["kind"] == "laptop":
                    f["cards"].append(dict(was, here=False))        # switched off, with no cardwire to say so
        look["news"] = news(old, f) if old and not look["early"] else None
    except (KeyError, TypeError, AttributeError):
        old = None                                  # somebody wrote in it
    f["cannot"] = machine.cannot(f)
    if f != old and not (old and look["early"]):
        try:
            atomic.write_json(machine.FILE, f, indent=2)
        except OSError as e:
            look["error"] = e.strerror
    return dict(f, look=look)


def wifi_name(w):
    name = plain((w or {}).get("sub") or (w or {}).get("name") or "")
    maker = plain((w or {}).get("maker", "")).split(" ")[0]
    return "" if not name else name if name.lower().startswith(maker.lower()) else maker + " " + name


def screen(s, scales):
    size = "%s %d x %d" % (s["name"], s["width"], s["height"])
    if s["name"] not in scales:
        return "%s at %g" % (size, s["scale"])
    return "%s at %g, the shell at %s" % (size, s["scale"], scales[s["name"]])


def tell_machine(f, software, screens, scales):
    kind = {"laptop": "a laptop", "desktop": "a desktop"}.get(f["model"]["kind"], "")
    row("model", ", ".join(w for w in (model_name(f), kind) if w))
    row("system", ", ".join(w for w in (f["system"]["name"], "Linux " + f["system"]["kernel"], software) if w))
    row("processor", "%s, %d threads, %.0f GB of memory" % (plain(f["names"]["cpu"]) or "no name", f["threads"], f["memory"] / 2 ** 30))
    row("graphics", "; ".join(card_name(c) + ("" if c["separate"] else ", in the processor") + ("" if c["here"] else ", switched off now") + ("" if c["builtin"] else ", in a dock") for c in f["cards"]) or "no card of its own")
    row("screens", "; ".join(screen(s, scales) for s in screens)
        or "%s (Hyprland does not run here: no size and no scale to tell)" % (", ".join(f["connectors"]) or "none"))
    b = f["battery"]
    row("battery", "none" if not b else b["name"] + (", with a charge limit" if b["limit"] else ""))
    row("profiles", ", ".join(f["profiles"]) or ("the processor's energy preference" if f["epp"] else "none"))
    row("network", ", ".join(w for w in (("Wi-Fi (%s)" % wifi_name(f["names"]["wifi"])).replace(" ()", "") if f["wifi"] else "", "a cable" if f["wired"] else "",
                                         "Bluetooth" if f["bluetooth"] else "") if w) or "none")
    row("lights", ", ".join(w for w in ("the panel's" if f["backlights"] else "", "the keyboard's" if f["keyboardLight"] else "") if w) or "none of its own")
    s = f["sleep"]
    row("sleep", "not known (logind does not answer)" if not s["suspend"]
        else ", ".join(w for w, k in (("suspend", "suspend"), ("hibernation", "hibernate")) if s[k] in ("yes", "challenge")) or "neither suspend nor hibernation")
    row("login", "SDDM logs in by itself" if f["system"]["autologin"] else "asks for the password")
    look, file = f["look"], re.sub("^%s/" % re.escape(os.path.expanduser("~")), "~/", machine.FILE)
    if look["news"]:
        row("changed", "; ".join(look["news"]["lines"]))
    row("kept in", file if not look["error"] else "no file: %s cannot be written (%s)" % (file, look["error"]))


def modules_off():
    """The modules lares.jsonc switches off."""
    conf = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"), "quickshell", "config")
    try:
        said = jsonc.load(os.path.join(conf, "lares.jsonc"))["modules"]
        return [k for k, v in said.items() if v is False]
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return []


def tell_modules(cannot, updates):
    off = modules_off()
    every = [m for m in list(jsonc.load(os.path.join(HERE, "..", "..", ".examples", "lares.jsonc"))["modules"]) + FIXED if m not in off]
    lacks = {m: list(dict.fromkeys(why for k, why in cannot.items() if k.startswith(m + "."))) for m in every}
    if "update" in lacks:
        lacks["update"].append("sources: " + (updates or "none enabled and installed (see system_update.jsonc)"))
    row("everything", ", ".join(m for m in every if not lacks[m]))
    for m in every:
        if lacks[m]:
            row(m, "; ".join(lacks[m]))
    if off:
        row("off", "%s (lares.jsonc, \"modules\")" % ", ".join(off))


# a computer or a login called this says nothing of anybody, and the word is in every report
ANYBODYS = {"arch", "archlinux", "cachyos", "computer", "debian", "desktop", "endeavouros", "fedora", "laptop", "lares", "linux", "localhost", "nixos", "opensuse", "root", "suse",
            "ubuntu", "user"}
PATTERNS = [(re.compile(p), into) for p, into in (
    (r"[\w.+-]+@[\w-]+(\.[\w-]+)+", "<mail>"),
    (r"(?<![0-9A-Fa-f])[0-9A-Fa-f]{2}([:_-][0-9A-Fa-f]{2}){5}(?![0-9A-Fa-f])", "<address>"),
    (r"(?<![\w.])\d{1,3}(\.\d{1,3}){3}(?![\w.]*\d)", "<address>"),
    (r"(?<![0-9A-Fa-f])[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}(?![0-9A-Fa-f])", "<id>"),
    (r"(?<![0-9A-Fa-f])[0-9a-f]{32}(?![0-9A-Fa-f])", "<id>"),
    (r"(/home/|/run/media/<user>/|/media/<user>/)(?!<)[^/\s'\":]+", r"\1<name>"))]
SIX = re.compile(r"(?<![\w:])[0-9A-Fa-f]*:[0-9A-Fa-f:]*:[0-9A-Fa-f]*(?![\w:])")


def six(m):
    try:
        ipaddress.IPv6Address(m.group())
        return "<address>"
    except ValueError:
        return m.group()


def own_words():
    """[(what is this person's or this computer's own, what stands for it)], the longest first."""
    me, words = pwd.getpwuid(os.getuid()), {}
    for path in glob.glob(os.path.join(os.environ.get("LARES_SYSFS_ROOT") or "/sys", "class/*/*/*serial*")) + glob.glob(
            os.path.join(os.environ.get("LARES_SYSFS_ROOT") or "/sys", "class/*/*/device/*serial*")):
        try:
            with open(path, encoding="utf-8", errors="replace") as f:
                words[f.read(200).strip()] = "<serial>"
        except OSError:
            pass                                    # root's
    words = {w: into for w, into in words.items() if len(w) > 4}
    full = me.pw_gecos.split(",")[0].strip()
    for w in [socket.gethostname(), socket.gethostname().split(".")[0]]:
        words[w] = "<host>"
    for w in [full] + [w for w in full.split() if len(w) > 2] + [me.pw_name, os.environ.get("USER", "")]:
        words[w] = "<user>"
    return sorted(((w, into) for w, into in words.items() if len(w) > 1 and w.lower() not in ANYBODYS), key=lambda x: -len(x[0]))


def cleaner():
    """-> a function that takes what is somebody's own out of a line"""
    homes = sorted({h.rstrip("/") for h in (os.path.expanduser("~"), os.path.realpath(os.path.expanduser("~")), pwd.getpwuid(os.getuid()).pw_dir)} - {""}, key=lambda h: -len(h))
    first = [(re.compile(re.escape(h) + r"(?![\w-])"), "~") for h in homes]
    first += [(re.compile(r"(?<![^\W_])" + re.escape(w) + r"(?![^\W_])", re.I), into) for w, into in own_words()]

    def clean(line):
        for pattern, into in first:
            line = pattern.sub(lambda _, into=into: into, line)
        for pattern, into in PATTERNS:
            line = pattern.sub(into, line)
        return SIX.sub(six, line)
    return clean


def main(argv):
    if len(argv) == 4 and argv[0] in ("look", "keep"):
        m = machine.Machine()
        uptime, f = m.uptime(), m.facts(argv[1], argv[2], argv[3] == "yes")
        f = keep(f, uptime) if argv[0] == "keep" else dict(f, cannot=machine.cannot(f))
        print(json.dumps(f, indent=2, ensure_ascii=False))
        return 0
    if len(argv) == 5 and argv[0] == "tell":
        f = json.load(sys.stdin)
        print("this machine")
        tell_machine(f, argv[1], json.loads(argv[2] or "[]"), dict(w.split("=", 1) for w in argv[3].split() if "=" in w))
        print()
        print("what each module can do with it")
        tell_modules(f["cannot"], argv[4])
        return 0
    if argv == ["clean"]:
        clean = cleaner()
        for line in sys.stdin:
            print(clean(line.rstrip("\n")), flush=True)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

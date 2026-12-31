#!/usr/bin/env python3
"""one_of_each.py -- a solved problem is solved in one place (AGENTS.md, "One of each"; docs/contracts/popup_owner.md), static.

    python3 -B tools/dev/one_of_each.py             ONE_OF_EACH RESULT PASS | FAIL
    ARM=<name> python3 -B tools/dev/one_of_each.py  one second copy, which must be found; ARM=all: every one

WHY. Nineteen popup owners each held a copy of the same skeleton, five ways to say "its key opened it", three ways to ask which window has the
focus. Every copy was right the day it was made, and nothing said there was already one. A finding here names the part to use.

To allow a file: add it to HOMES with the reason in the same commit. A home that no longer has the pattern is a finding too.
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
C, S = "modules/common/", "modules/shell/"

# name: (what is looked for in the code, the files that may have it, what to use instead)
HOMES = {
    "focusgrab": (r"\bHyprlandFocusGrab\s*\{", {
        C + "components/PopupKeys.qml": "the part",
        S + "ShellFrame.qml": "a click outside a popup that has no grab of its own"},
        "PopupKeys (`popup.keys: \"keyGrab\"` in a PopupOwner)"),
    "shortcut": (r"\bGlobalShortcut\s*\{", {
        S + "ShortcutRouter.qml": "every popup's key",
        "modules/osd/OsdShortcuts.qml": "the media keys",
        "modules/dictation/DictationShortcuts.qml": "press and release of the talk key"},
        "a row in ShortcutRouter's `keys`"),
    "edge": (r"\bTheme\.shell(Shadow|Border)\b", {
        C + "theme/ShellEdge.qml": "the part",
        "modules/bar/gooey/GooeyField.qml": "the field's defaults",
        "modules/bar/gooey/GooeyEngine.qml": "the engine's defaults"},
        "ShellPlate for a floating plate, ShellEdge for the numbers"),
    "open": (r"[eE]ngine\.(open|prebuild)\(", {
        C + "popup/PopupOwner.qml": "the part",
        "modules/bar/gooey/GooeyEngine.qml": "the engine: toggle, and the stack giving a place back",
        "modules/lockscreen/LockOwner.qml": "the lock process: one popup carried over every screen"},
        "PopupOwner (`open()`, `popup.prebuild`)"),
    "popupmine": (r"\bpopupOwnerId\s*===", {
        C + "popup/PopupOwner.qml": "the part",
        "modules/launcher/ConfirmFlourish.qml": "a flourish on the engine, which has no owner at hand",
        "modules/lockscreen/LockOwner.qml": "the lock process",
        S + "ShellServices.qml": "the probe's dump"},
        "the owner's `popupMine` (PopupOwner)"),
    "activewindow": (r"[\"' ]activewindow\b", {
        C + "system/WindowUnder.qml": "the part",
        "modules/clipboard/data/ClipboardService.qml": "asked again right before each paste key, in the paste's own queue",
        "modules/windowtray/data/ActiveWindowService.qml": "the title's own source, four requests on one socket",
        "modules/idle/ClassHold.qml": "with the clients, in one batch",
        "modules/dictation/DictationService.qml": "the command it is handed for a probe"},
        "WindowUnder (modules/common/system)"),
    "notifserver": (r"\bNotificationServer\s*\{", {
        "modules/notifications/data/NotificationServerBridge.qml": "the shell's one server"},
        "DesktopNotifier to send, NotificationService to read"),
    "sysroot": (r"[\"'`]/sys(/|[\"'`])|[\"'`]/proc/(net|stat|meminfo|cpuinfo|acpi|swaps)\b", {
        C + "system/SysRoot.qml": "the part",
        "modules/bar/llm/components/LlmTools.qml": "a control group of its own, no hardware"},
        "SysRoot.sys and SysRoot.proc (modules/common/system): the shell must be able to play another machine"),
    "heardline": (r"console\.log\(\"(LARES (ready|settled|scale)|LARESLOCK (ready|secure|unlocked|rekey|shell|pam)|WARM)\b", {},
        "console.info: a tool waits for this line, and Fedora's Qt has console.log switched off"),
}
# an owner that is not a PopupOwner, and why
OTHER_OWNERS = {
    C + "popup/PopupOwner.qml": "the part",
    "modules/windowtray/WindowTrayOwner.qml": "it is the reel slot's",
    "modules/osd/OsdOwner.qml": "the OSD slot's: no popup",
    "modules/auth/AuthOwner.qml": "one card over every screen, not a bar's popup",
    "modules/lockscreen/LockOwner.qml": "the lock process: one popup carried over every screen",
}
# an Escape that is not a content's
OTHER_ESCAPES = {
    C + "popup/EscapeLayers.qml": "the part",
    "modules/bar/gooey/GooeyEngine.qml": "the engine asks",
    "modules/windowtray/WindowTrayOwner.qml": "the reel slot's chain of menus, by level",
}
# reads a key's own text, and composes nothing
LETTERS = {
    C + "components/ComposeKeys.qml": "the part",
    "modules/lockscreen/lock/LockRoot.qml": "whether it was a letter at all; what it writes is AuthController's, in a PasswordBuffer",
}

# keeps the Latin letters of a text and nothing else: right for words a program wrote, never for a name somebody gave
LATIN = {
    "modules/aerial/data/AerialModel.js": "the labels Proton's program prints",
    "modules/bar/player/components/GenreIcons.js": "the genres it knows, by their English names",
    C + "components/PlayerRules.js": "the names of programs",
    "modules/panorama/data/DdcParse.js": "a monitor's model, which is ASCII",
    "modules/picker/data/PickerModel.js": "the signs' English names",
    "modules/presets/data/PresetFixtures.js": "a mock's own names",
    "modules/weather/data/WeatherModel.js": "KMI's kinds of warning",
}

# a first line that names one place of bash, python3 or node: NixOS has none there
FIXED = re.compile(r"#!\s*/(usr/)?bin/(bash|python3|node)\b")
FIXED_HOME = "tools/snapshot/root/"         # root's own programs, and mkinitcpio's hooks: never the first one on somebody's PATH


def first_lines(change):
    """{file: its first line} of every tracked program."""
    out = subprocess.run(["git", "grep", "-nIE", "^#!", "--", "."], cwd=ROOT, capture_output=True, text=True).stdout
    got = {f: line for f, n, line in (r.split(":", 2) for r in out.splitlines()) if n == "1"}
    got.update({f: t for f, t in change.items() if t.startswith("#!")})
    return got


def latin(change):
    """The files of the shell and its tools that keep nothing but Latin letters."""
    out = subprocess.run(["git", "grep", "-lIF", "--untracked", "[^a-z0-9]", "--", "modules/*.js", "modules/*.qml", "tools/*.py", ":!tools/dev"],
                         cwd=ROOT, capture_output=True, text=True).stdout.split()
    return {f for f in out if f not in change} | {f for f, t in change.items() if "[^a-z0-9]" in t}


def code(text):
    """The text without its comments; line numbers stay."""
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"(^|[\s;{}(,])//[^\n]*", r"\1", text)


def files(change):
    out = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "modules", "lock"], cwd=ROOT, capture_output=True, text=True).stdout.split("\n")
    got = {}
    for f in out:
        if f.endswith(".qml") and os.path.exists(os.path.join(ROOT, f)):
            with open(os.path.join(ROOT, f), encoding="utf-8") as h:
                got[f] = h.read()
    got.update(change)
    return {f: code(t) for f, t in got.items() if t is not None}


def body(text, at):
    """The braces' content from the first { after `at`."""
    i = text.index("{", at)
    depth = 0
    for j in range(i, len(text)):
        depth += {"{": 1, "}": -1}.get(text[j], 0)
        if depth == 0:
            return text[i:j]
    return text[i:]


def findings(change=None):
    tree = files(change or {})
    bad = []
    if len(tree) < 300:
        bad.append("only %d QML files found under modules/: the check did not see the tree" % len(tree))
    for name, (pat, homes, use) in HOMES.items():
        for f, text in sorted(tree.items()):
            m = re.search(pat, text)
            if m and f not in homes:
                bad.append("%s:%d: `%s`: use %s" % (f, text.count("\n", 0, m.start()) + 1, m.group(0).strip(), use))
        for f in homes:
            if f not in tree or not re.search(pat, tree[f]):
                bad.append("%s no longer has what it is a home of (%s): take it out of HOMES" % (f, name))
    for f, text in sorted(tree.items()):
        root = re.search(r"^([A-Z]\w*)\s*\{", text, re.M)
        root = root.group(1) if root else ""
        owner = f.endswith("Owner.qml")
        if owner and f not in OTHER_OWNERS and root not in ("PopupOwner", "PastePopupOwner"):
            bad.append("%s: its root is %s: an owner is a PopupOwner (docs/contracts/popup_owner.md)" % (f, root or "nothing"))
        if owner and root in ("PopupOwner", "PastePopupOwner"):
            m = re.search(r"^\s+([A-Z]\w*(?:Service|Store|Watcher))\s*\{", text, re.M)
            if m:
                bad.append("%s builds a %s: an owner builds no service, ShellServices does and hands it in" % (f, m.group(1)))
        read = {}
        for m in re.finditer(r"\b(e|ev|event)\.(text|key|modifiers)\b", text):
            read.setdefault((m.group(1), m.group(2) == "text"), m.start())
        at = [read[v, True] for v in ("e", "ev", "event") if (v, True) in read and (v, False) in read]
        if at and f not in LETTERS and not re.search(r"\b(KeySink|ComposeKeys)\s*\{", text):
            bad.append("%s:%d reads letters from its key events, and a dead key has none: KeySink for a query, ComposeKeys for a terminal, PasswordBuffer"
                       " for a password" % (f, text.count("\n", 0, at[0]) + 1))
        if re.search(r"\bPasswordBuffer\s*\{", text) and re.search(r"\bKeySink\s*\{", text):
            bad.append("%s: a password goes through no text field (letters overtake one another): PasswordBuffer composes by itself" % f)
        for m in re.finditer(r"function (handleEscape|stepBack)\(", text):
            if f not in OTHER_ESCAPES and body(text, m.end()).count("return true") > 1:
                bad.append("%s:%d: %s() is a chain: list the layers in an EscapeLayers" % (f, text.count("\n", 0, m.start()) + 1, m.group(1)))
    for f in list(OTHER_OWNERS) + list(OTHER_ESCAPES) + list(LETTERS):
        if f not in tree:
            bad.append("%s is gone: take it out of the list" % f)
    found = latin(change or {})
    bad += ["%s keeps only the Latin letters of a text (/[^a-z0-9]/): of a name in another script nothing is left: Names.words, tools/lib/names.py" % f
            for f in sorted(found - set(LATIN))]
    bad += ["%s keeps every letter now: take it out of LATIN" % f for f in sorted(set(LATIN) - found)]
    for f, line in sorted(first_lines(change or {}).items()):
        if FIXED.match(line) and not f.startswith(FIXED_HOME):
            bad.append("%s begins with %s: use #!/usr/bin/env" % (f, line.strip()))
    return bad


NEW = "modules/zz/ZzPopup.qml"
OWN = "modules/zz/ZzBarOwner.qml"
ARMS = {
    "focusgrab": ({NEW: "Item {\n    HyprlandFocusGrab {\n    }\n}\n"}, "use PopupKeys"),
    "shortcut": ({NEW: "Item {\n    GlobalShortcut {\n    }\n}\n"}, "ShortcutRouter"),
    "edge": ({NEW: "Item {\n    Rectangle {\n        border.color: Theme.shellBorder\n    }\n}\n"}, "use ShellPlate"),
    "open": ({NEW: "Item {\n    function go() {\n        root.engine.open(\"zz\", \"top\", 10);\n    }\n}\n"}, "use PopupOwner"),
    "prebuild": ({NEW: "Item {\n    onIntent: owner.engine.prebuild(\"zz\", c)\n}\n"}, "use PopupOwner"),
    "popupmine": ({NEW: "Item {\n    readonly property bool mine: e.popupOpen && e.popupOwnerId === \"zz\"\n}\n"}, "popupMine"),
    "activewindow": ({NEW: "Process {\n    command: [\"hyprctl\", \"-j\", \"activewindow\"]\n}\n"}, "use WindowUnder"),
    "notifserver": ({NEW: "Item {\n    NotificationServer {\n    }\n}\n"}, "DesktopNotifier"),
    "heardline": ({"lock/zz.qml": "Item {\n    Component.onCompleted: console.log(\"LARES ready screens=1\")\n}\n"}, "use console.info"),
    "sysroot": ({NEW: "Item {\n    property string leds: \"/sys/class/leds\"\n}\n"}, "SysRoot.sys"),
    "ownroot": ({OWN: "Item {\n    property string ownerId: \"zz\"\n}\n"}, "an owner is a PopupOwner"),
    "ownservice": ({OWN: "PopupOwner {\n    ZzService {\n    }\n}\n"}, "builds a ZzService"),
    "chain": ({NEW: "Item {\n    function handleEscape(): bool {\n        if (a) {\n            return true;\n        }\n        if (b)\n            return true;\n        return false;\n    }\n}\n"}, "is a chain"),
    "typed": ({NEW: "Item {\n    Keys.onPressed: e => {\n        if (e.key !== Qt.Key_Tab)\n            query += e.text;\n    }\n}\n"}, "a dead key has none"),
    "secretfield": ({NEW: "Item {\n    PasswordBuffer { id: b }\n    KeySink { onTyped: t => b.type(t) }\n}\n"}, "goes through no text field"),
    "latin": ({"modules/zz/zz.js": "function slug(s) { return s.toLowerCase().replace(/[^a-z0-9]/g, \"\"); }\n"}, "of a name in another script nothing is left"),
    "deadhome": ({C + "system/WindowUnder.qml": "Item {\n}\n"}, "no longer has what it is a home of"),
    "shebang": ({"tools/zz.sh": "#!/bin/bash\n"}, "use #!/usr/bin/env"),
    # a pattern in a comment is no copy: this one must find NOTHING
    "comment": ({NEW: "Item {\n    // HyprlandFocusGrab { is what PopupKeys holds\n    readonly property string u: \"http://x\"\n}\n"}, None),
}


def main():
    arm = os.environ.get("ARM", "")
    if arm:
        ok = True
        for a in (ARMS if arm == "all" else [arm]):
            change, needle = ARMS[a]
            bad = findings(change)
            hit = (not bad) if needle is None else any(needle in b for b in bad)
            print("ARM %s: %s" % (a, ("found nothing, as it must" if needle is None else "found, as it must") if hit else "WRONG: %s" % bad))
            ok = ok and hit
        print("ONE_OF_EACH ARMS %s" % ("PASS" if ok else "FAIL"))
        return 0 if ok else 1
    bad = findings()
    for b in bad:
        print("  " + b)
    print("ONE_OF_EACH RESULT %s (%d patterns, %d bad)" % ("FAIL" if bad else "PASS", len(HOMES) + 6, len(bad)))
    return 1 if bad else 0


sys.exit(main())

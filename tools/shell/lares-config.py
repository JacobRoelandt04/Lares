#!/usr/bin/env python3
"""lares-config.py -- reads the user's Hyprland config for tools/shell/lares; called by it only.

    lares-config.py check --ctx CTX.json [--summary]     `lares binds`: the lines the shell needs, and how the config compares
    lares-config.py keys --ctx CTX.json [--live BINDS.json]   `lares keys`: what can have a key, what has one, which keys are free
    lares-config.py cleanup-marks --state DIR --persist DIR [--file PATH]... [--dry-run]
                                                      `lares cleanup-marks`: the one write -- see CLEANUP below

CHECK. What the shell needs is written in ONE place, tools/shell/lares.lua: the file a config loads by one line. This tool reads that
file (Lares) and the config beside it. The config is Lua (Hyprland 0.57): every `.lua` file under the Hyprland config dir is read, comments
and strings skipped, and every call of hl.bind / hl.exec_cmd / hl.env / hl.layer_rule is taken with its arguments (a call may span lines; a text
may be put together from literals, the file's own `local`s and os.getenv). A line the shell needs (a layer rule, the environment line, an
autostart line) is there when the config has it itself or loads lares.lua. A KEY is never needed: which keys somebody has is theirs, `lares keys`
is the command about them; here a key is only judged when it is one of Lares's. Each row is one of
    ok        the config has it
    MISSING   neither the config nor lares.lua has it: the line to add (a config with nothing of Lares gets the one line that loads the file)
    CONFLICT  a key of Lares's is bound to something else too (Hyprland runs every bind of a key)
    DIFFERS   the line is there with another option or value (a volume key without { locked = true } does nothing on the lock)
    STALE     a bind of a lares: global the shell does not have, a `lares` command that is gone, a path into the
              deployed snapshot that the snapshot does not have -- and, since the project became Lares, a line that still names
              the OLD name: a quickshell:<name> global (the app id is lares), qs-shell / qs-lock-session / qs-lock-held /
              qs-lock-warm, a path under ~/.local/state/quickshell/{shell,lock}, a layer rule of the qs-bar / qs-curtain
              namespaces; `lares deploy` keeps a one-line shim at each old entry-point name until you have changed the line
              (`lares cleanup-old-name` refuses before that)
    note      a line that is not wrong, only not needed (lares.lua has it too; the geoclue agent, which `lares start` starts itself)
    -         not set up, and nothing is broken by it (Panorama before its import)
The exit status is 0 when nothing is MISSING / CONFLICT / DIFFERS / STALE, 1 otherwise. Nothing is written.

KEYS. The actions are lares.lua's. A key is taken when a file of the config binds it, or when Hyprland itself says so (--live: the answer of
`hyprctl -j binds`, which also knows the keys of a loop or a plugin). What has no key yet gets a free one beside it: lares.lua's proposal, else the same
letter with other modifiers; no two get the same. Nobody's key is judged, and the exit status is 0.

CLEANUP. An earlier version of `lares deploy` edited the user's configs and marked every line it touched:
    <c> qs-shell deploy BEGIN <id>[: <why>]     the lines it added follow, up to
    <c> qs-shell deploy END <id>
    <c> qs-shell deploy: <a line it took out>
(<c> is the file's comment: -- Lua, # hyprlang and bash, // JSONC). The cleanup keeps the added lines as plain lines and drops
the BEGIN / END marks and the taken-out lines; a run of blank lines that a dropped block leaves behind becomes one. Every other
line stays byte for byte. The files are the ones named with --file and every file deploy's record (STATE/record.json) names,
except chezmoi's source dir (${XDG_DATA_HOME:-~/.local/share}/chezmoi): chezmoi is not used, so the cleanup never runs it and
leaves its sources exactly as they are (the user's call, 2026-11-10). The plan and its diff are shown, then a typed yes; before anything is written every
file is read again, and one that changed since the plan REFUSES the run. Each file is written whole (a temp file renamed over
it, its mode kept); a failed write puts back what this run wrote. Then deploy's record goes: STATE (record.json, deploy.json,
originals/ -- the files as they were before the first deploy, the user's) is moved into PERSIST/deploy-archive-<date>/, with the
logs an earlier trial left (PERSIST/last-trial/); PERSIST/first-trial-done is removed. REFUSED, with nothing written: a block
that never ends (or an END with no BEGIN, or one inside another), a marked file that is a symlink.
"""
import argparse
import datetime
import difflib
import hashlib
import json
import os
import re
import shlex
import shutil
import sys

MARK_BEGIN = re.compile(r"^\s*(?:--|#|//) qs-shell deploy BEGIN (\S+?)(?::.*)?\s*$")
MARK_END = re.compile(r"^\s*(?:--|#|//) qs-shell deploy END (\S+)\s*$")
MARK_OLD = re.compile(r"^\s*(?:--|#|//) qs-shell deploy:")


class Refused(Exception):
    pass


def sha(data):
    return hashlib.sha256(data if isinstance(data, bytes) else data.encode()).hexdigest()


def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if home and path.startswith(home + "/") else path


# ==================================================================================================
# Lua: the calls of a config file
# ==================================================================================================
def no_comments(text):
    """The text with every comment turned into spaces: every offset and line stays."""
    out, i = [], 0
    while i < len(text):
        j = i + 1
        if text[i] in "\"'":
            j = skip_string(text, i)
            out.append(text[i:j])
        elif text.startswith("--", i):
            m = re.match(r"--\[(=*)\[", text[i:])
            j = text.find("]" + m.group(1) + "]", i) if m else text.find("\n", i)
            j = len(text) if j < 0 else j + len(m.group(1)) + 2 if m else j
            out.append(re.sub(r"[^\n]", " ", text[i:j]))
        else:
            out.append(text[i])
        i = j
    return "".join(out)


def lua_finds(text, pat):
    """(match, line) of every place the pattern matches outside strings (the text has no comments: no_comments)."""
    i = 0
    while i < len(text):
        m = pat.match(text, i) if i == 0 or not (text[i - 1].isalnum() or text[i - 1] in "_.") else None
        if m:
            yield m, text.count("\n", 0, i) + 1
            i = m.end()
        else:
            i = skip_string(text, i) if text[i] in "\"'" else i + 1


def lua_calls(text, names):
    """[(name, line, [arg texts])] for every call of one of the names, outside strings."""
    out = []
    for m, line in lua_finds(text, re.compile("(" + "|".join(re.escape(x) for x in names) + r")\s*\(")):
        end = balanced(text, m.end() - 1)
        if end is not None:
            out.append((m.group(1), line, split_args(text[m.end():end - 1])))
    return out


def lua_locals(text):
    """{name: text} of the file's own `local x = <a text>` (a later one wins; what is no text is left out)."""
    out = {}
    for m, _ in lua_finds(text, re.compile(r"local\s+(\w+)\s*(?:<\w+>\s*)?=[ \t]*(?=[\"'\w])")):
        j = m.end()
        while j < len(text) and text[j] != "\n":
            j = skip_string(text, j) if text[j] in "\"'" else j + 1
        v = lua_value(text[m.end():j].strip().rstrip(";"), out)
        if v is not None:
            out[m.group(1)] = v
    return out


def skip_string(text, i):
    q, j = text[i], i + 1
    while j < len(text):
        if text[j] == "\\":
            j += 2
            continue
        if text[j] == q or text[j] == "\n":
            return j + 1
        j += 1
    return j


def balanced(text, open_at):
    """The index after the ")" that closes the "(" at open_at; None when it never closes."""
    depth, i = 0, open_at
    while i < len(text):
        c = text[i]
        if c in "\"'":
            i = skip_string(text, i)
            continue
        if c in "({[":
            depth += 1
        elif c in ")}]":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return None


def split_args(s):
    args, depth, cur, i = [], 0, "", 0
    while i < len(s):
        c = s[i]
        if c in "\"'":
            j = skip_string(s, i)
            cur += s[i:j]
            i = j
            continue
        if c in "({[":
            depth += 1
        elif c in ")}]":
            depth -= 1
        if c == "," and depth == 0:
            args.append(cur.strip())
            cur = ""
        else:
            cur += c
        i += 1
    if cur.strip():
        args.append(cur.strip())
    return args


ESC = {"n": "\n", "t": "\t", "\\": "\\", '"': '"', "'": "'"}


def lua_string(arg):
    """The value of a single string literal; None for anything else (a variable, a concatenation)."""
    m = re.match(r'^"((?:[^"\\\n]|\\.)*)"$', arg) or re.match(r"^'((?:[^'\\\n]|\\.)*)'$", arg)
    if not m:
        return None
    return re.sub(r"\\(.)", lambda e: ESC.get(e.group(1), e.group(1)), m.group(1))


def lua_value(expr, names):
    """The text of an expression put together with `..` from literals, NAMES and os.getenv("X"); None for anything else."""
    parts, cur, i = [], "", 0
    while i < len(expr):
        if expr[i] in "\"'":
            j = skip_string(expr, i)
            cur, i = cur + expr[i:j], j
        elif expr.startswith("..", i):
            parts, cur, i = parts + [cur], "", i + 2
        else:
            cur, i = cur + expr[i], i + 1
    out = ""
    for p in (x.strip() for x in parts + [cur]):
        env = re.match(r"""^os\.getenv\(\s*(["'])(\w+)\1\s*\)$""", p)
        v = os.environ.get(env.group(2)) if env else names.get(p) if re.match(r"^[A-Za-z_]\w*$", p) else lua_string(p)
        if v is None:
            return None
        out += v
    return out


def modmask_key(spec):   # Hyprland's modifier mask: a lock key is bound WITH its own modifier on 0.57 (CAPS + Caps_Lock, MOD2 + Num_Lock)
    mod, key = 0, ""
    for part in spec.split("+"):
        u = part.strip().upper()
        if u == "SHIFT":
            mod |= 1
        elif u in ("CAPS", "LOCK"):
            mod |= 2
        elif u in ("CTRL", "CONTROL"):
            mod |= 4
        elif u in ("ALT", "MOD1"):
            mod |= 8
        elif u == "MOD2":
            mod |= 16
        elif u == "MOD3":
            mod |= 32
        elif u in ("SUPER", "WIN", "LOGO", "MOD4"):
            mod |= 64
        elif u == "MOD5":
            mod |= 128
        else:
            key = part.strip()
    return mod, key.lower()


def lock_key_unmodded(mk):
    """A bind of Caps_Lock without CAPS, or Num_Lock without MOD2: Hyprland 0.57 holds a lock key's own modifier while the key is down
    and matches binds with it applied, so such a bind never fires (tools/dev/osd_lockkeys_probe.sh)."""
    mod, key = mk
    return (key == "caps_lock" and not mod & 2) or (key == "num_lock" and not mod & 16)


def dispatcher(arg, names):
    """("global", name) | ("exec", command) | ("other", text)."""
    m = re.match(r"^hl\.dsp\.(global|exec_cmd)\(\s*(.*?)\s*\)$", arg, re.S)
    v = lua_value(m.group(2), names) if m else None
    if v is None:
        return ("other", re.sub(r"\s+", " ", arg))
    if m.group(1) == "exec_cmd":
        return ("exec", v)
    for app, kind in (("lares:", "global"), ("quickshell:", "oldglobal")):
        if v.startswith(app):
            return (kind, v[len(app):])
    return ("other", arg)


def words(cmd):
    try:
        return shlex.split(cmd)
    except ValueError:
        return cmd.split()


# ==================================================================================================
# check
# ==================================================================================================
def rule_of(arg):
    nm = re.search(r"\bname\s*=\s*(\"[^\"]*\"|'[^']*')", arg)
    ns = re.search(r"\bnamespace\s*=\s*(\"[^\"]*\"|'[^']*')", arg)
    return {"name": lua_string(nm.group(1)) if nm else None, "ns": lua_string(ns.group(1)) if ns else None,
            "no_anim": bool(re.search(r"\bno_anim\s*=\s*true", arg))}


class Lares:
    """tools/shell/lares.lua, read: its actions, rules, environment line and start lines, with the snapshot's paths filled in."""

    def __init__(self, path, shell, lock):
        text = open(path, encoding="utf-8").read()
        names = {"SHELL": shell, "LOCK": lock, "SH": shlex.quote(shell), "LK": shlex.quote(lock)}
        self.actions = []
        for m in re.finditer(r"^    \{ (name = .*) \},$", text, re.M):
            row = {}
            for f in split_args(m.group(1)):
                k, v = (x.strip() for x in f.split("=", 1))
                row[k] = True if v == "true" else lua_value(v, names)
            self.actions.append(row)
        self.by_name = {a["name"]: a for a in self.actions}
        calls = lua_calls(no_comments(text), ["hl.layer_rule", "hl.env", "hl.exec_cmd"])
        self.rules = [rule_of(args[0]) for n, _, args in calls if n == "hl.layer_rule"]
        self.env = [(lua_string(args[0]), lua_value(args[1], names)) for n, _, args in calls if n == "hl.env"]
        lines = text.split("\n")
        self.starts = []
        for n, line, args in calls:
            if n == "hl.exec_cmd":
                label, why = lines[line - 1].split("-- ", 1)[1].split(": ", 1)
                self.starts.append({"label": label, "why": why, "cmd": lua_value(args[0], names)})

    def action_of(self, disp):
        """The action a bind's dispatcher runs, "" when it is none of Lares's."""
        kind, v = disp
        if kind in ("global", "action"):
            return v if v in self.by_name else ""
        return next((a["name"] for a in self.actions if a.get("run") and same_exec(v, a["run"])), "") if kind == "exec" else ""


LOADED = "/tools/shell/lares.lua"


class Config:
    def __init__(self, hypr_dir):
        self.binds, self.execs, self.envs, self.rules, self.loads, self.tables = [], [], [], [], [], []
        files = []
        for d, ds, fs in os.walk(hypr_dir):
            ds[:] = sorted(x for x in ds if not x.startswith("."))
            files += [os.path.join(d, f) for f in sorted(fs) if f.endswith(".lua")]
        for path in files:
            try:
                text = no_comments(open(path, encoding="utf-8").read())
            except (OSError, UnicodeDecodeError):
                continue
            where = os.path.relpath(path, hypr_dir)
            names = lua_locals(text)
            for name, line, args in lua_calls(text, ["hl.bind", "hl.exec_cmd", "hl.env", "hl.layer_rule", "pcall", "dofile", "loadfile"]):
                at = "%s:%d" % (where, line)
                if name == "hl.bind" and len(args) >= 2:
                    keys = lua_value(args[0], names)
                    if keys is None:
                        continue
                    opts = args[2] if len(args) > 2 else ""
                    self.bind(at, keys, dispatcher(args[1], names), bool(re.search(r"\blocked\s*=\s*true", opts)),
                              bool(re.search(r"\bnon_consuming\s*=\s*true", opts)))
                elif name == "hl.exec_cmd" and args:
                    v = lua_value(args[0], names)
                    if v is not None:
                        self.execs.append({"id": len(self.execs), "at": at, "cmd": v})
                elif name == "hl.env" and len(args) >= 2:
                    k, v = lua_string(args[0]), lua_value(args[1], names)
                    if k is not None:
                        self.envs.append({"at": at, "name": k, "value": v})
                elif name == "hl.layer_rule" and args:
                    self.rules.append(dict(rule_of(args[0]), at=at))
                elif args and (name != "pcall" or args[0] in ("dofile", "loadfile")):
                    v = lua_value(args[-1], names) or ""
                    if v.endswith(LOADED):
                        self.loads.append({"at": at, "file": where, "line": line, "path": v})
            for m, line in lua_finds(text, re.compile(r"(local\s+)?lares_keys\s*=\s*\{")):
                end = balanced(text, m.end() - 1)
                rows, i = [], m.end()
                for item in split_args(text[i:end - 1]) if end else []:
                    i = text.index(item, i)
                    pair = re.match(r"^\[\s*(.*?)\s*\]\s*=\s*(.*)$", item, re.S)
                    if pair:
                        rows.append((lua_value(pair.group(1), names), lua_value(pair.group(2), names), "%s:%d" % (where, text.count("\n", 0, i) + 1)))
                    i += len(item)
                self.tables.append({"at": "%s:%d" % (where, line), "file": where, "line": line, "local": bool(m.group(1)), "rows": rows})
        if self.loads:             # what lares.lua binds: the table that stands when it is loaded
            for t in self.tables:
                for keys, name, at in t["rows"]:
                    if keys and name and not t["local"]:
                        self.bind(at, keys, ("action", name), True, True)

    def bind(self, at, keys, disp, locked, nonconsuming):
        self.binds.append({"id": len(self.binds), "at": at, "keys": keys, "mk": modmask_key(keys), "disp": disp, "locked": locked, "nonconsuming": nonconsuming})


class Report:
    PROBLEMS = ("MISSING", "CONFLICT", "DIFFERS", "STALE")

    def __init__(self):
        self.sections, self.counts = [], {k: 0 for k in self.PROBLEMS}

    def section(self, title):
        self.sections.append((title, []))

    def row(self, status, label, text, line=None):
        if status in self.counts:
            self.counts[status] += 1
        self.sections[-1][1].append((status, label, text, line))

    def problems(self):
        return sum(self.counts.values())

    def print(self):
        for title, rows in self.sections:
            if not rows:
                continue
            print(title)
            for status, label, text, line in rows:
                print("  %-9s %-30s %s" % (status, label, text))
                if line:
                    print("  %-9s %-30s %s" % ("", "", line))
            print()


# Programs the shell is there instead of, by the word of a start line that names them: (the programs, the kind of row, what happens beside Lares).
# Only the first is in its way: a notification has one receiver, and the one that starts first keeps the name.
REPLACED = (
    ({"mako", "dunst", "swaync", "fnott", "wired", "deadd-notification-center"}, "CONFLICT",
     "it takes the notifications, and Lares, which shows them itself, gets none"),
    ({"waybar", "eww", "ironbar", "hyprpanel", "ags", "ashell", "nwg-panel", "polybar"}, "note", "a second bar beside Lares's"),
    ({"hyprpolkitagent", "hyprpolkitagent.service", "polkit-gnome-authentication-agent-1", "polkit-kde-authentication-agent-1",
      "polkit-mate-authentication-agent-1", "lxqt-policykit-agent"}, "note", "its window asks for your password then, not Lares's card"),
    ({"swayosd-server", "avizo-service", "wob"}, "note", "a second display of the volume and the brightness"),
)


def stale_reasons(cmd, ctx):
    """Why an exec command is stale: a `lares` command that is gone, a snapshot path the snapshot does not have."""
    out = []
    w = words(cmd)
    for i, t in enumerate(w):
        if os.path.basename(t) == "lares" and i + 1 < len(w):
            sub = w[i + 1]
            if sub in ctx["removed_commands"]:
                out.append("runs `lares %s`, which is gone (%s)" % (sub, ctx["removed_commands"][sub]))
            elif sub == "binds" and i + 2 < len(w) and w[i + 2] in ("apply", "check"):
                out.append("runs `lares binds %s`, which is gone" % w[i + 2])
    for t in w:
        for link, real in ctx["snapshots"].items():
            if t.startswith(link + "/") and real and not os.path.lexists(real + t[len(link):]):
                out.append("names %s, which the deployed snapshot does not have" % t)
    old = ctx.get("old") or {}
    for t in w:
        new = old.get("names", {}).get(os.path.basename(t))
        if new:
            out.append("runs `%s`, the OLD name (now `%s`)" % (os.path.basename(t), new))
        for root in old.get("roots", []):
            if t == root or t.startswith(root + "/") or ("=" in t and t.split("=", 1)[1].startswith(root)):
                out.append("names %s, the OLD snapshot path (now under %s)" % (t, old["new_state"]))
                break
    return out


def lua_quote(t):
    return '"%s"' % t.replace("\\", "\\\\").replace('"', '\\"')


def bind_line(action, keys):
    """The line of a config of one's own that puts an action of lares.lua on a key."""
    opt = {"locked": ", { locked = true }", "nonconsuming": ", { non_consuming = true }"}.get(action.get("opt"), "")
    disp = 'hl.dsp.exec_cmd(%s)' % lua_quote(action["run"]) if action.get("run") else 'hl.dsp.global("lares:%s")' % action["name"]
    return 'hl.bind("%s", %s%s)' % (keys, disp, opt)


def load_line(shell):
    """The one line that loads lares.lua: by $HOME when the snapshots are in it, so that a config shared by two machines keeps it."""
    home = os.path.expanduser("~")
    path = 'os.getenv("HOME") .. %s' % lua_quote(shell[len(home):] + LOADED) if shell.startswith(home + "/") else lua_quote(shell + LOADED)
    return "pcall(dofile, %s)" % path


def no_config(ctx):
    """"" where hyprland.lua is there, else what to do first. Never "make one with this line in it": Hyprland writes a whole one, with keys to begin
    with, only while there is none. (Since 0.57 it reads Lua alone.)"""
    lua, conf = (os.path.join(ctx["hypr_dir"], n) for n in ("hyprland.lua", "hyprland.conf"))
    if os.path.exists(lua):
        return ""
    if os.path.exists(conf):
        return "Hyprland no longer reads %s: start it once, it writes a %s, and move what you had into that" % (tilde(conf), os.path.basename(lua))
    return "there is no %s yet: Hyprland writes one the first time it starts" % tilde(lua)


def describe(disp):
    kind, v = disp
    return {"global": "lares:%s" % v, "oldglobal": "quickshell:%s" % v, "exec": "exec_cmd(%s)" % v}.get(kind, v)


def same_exec(a, b):
    """The same command (`themectl apply` is what the autostart line was before it had --login)."""
    return [w for w in words(a) if w != "--login"] == [w for w in words(b) if w != "--login"]


# The same two lines tools/panorama/panorama-import.py replaces and writes (keep them in step).
PANO_REQ_MONITORS = re.compile(r'^\s*(?:pcall\(\s*require\s*,\s*|require\s*\(?\s*)["\']config/monitors["\']\s*\)?\s*(?:--.*)?$')
PANO_REQ_PANORAMA = re.compile(r'^\s*pcall\(\s*require\s*,\s*["\']config/panorama["\']\s*\)')
PANO_MONITOR_CALL = re.compile(r'^\s*hl\.monitor\s*\(')


def panorama_rows(rep, hypr_dir):
    """The displays are Panorama's (docs/panorama.md): one line requires its generated file, and no other file sets a monitor
    (a rule there beats or fights the engine's). Before `lares panorama-import` the displays are the user's own, which is fine."""
    rep.section("displays -- Panorama (the generated config/panorama.lua)")
    gen = os.path.join(hypr_dir, "config", "panorama.lua")
    req, old, others = [], [], []
    for d, _, names in os.walk(hypr_dir):
        for n in sorted(names):
            if not n.endswith(".lua"):
                continue
            path = os.path.join(d, n)
            if os.path.realpath(path) == os.path.realpath(gen):
                continue
            try:
                lines = open(path, encoding="utf-8", errors="replace").read().split("\n")
            except OSError:
                continue
            for i, line in enumerate(lines, 1):
                at = "%s:%d" % (tilde(path), i)
                if PANO_REQ_PANORAMA.match(line):
                    req.append(at)
                elif PANO_REQ_MONITORS.match(line):
                    old.append(at)
                elif PANO_MONITOR_CALL.match(line):
                    others.append(at)
    line = 'pcall(require, "config/panorama")'
    if not req and not old:
        rep.row("-", "panorama", "your own monitor lines are in force; `lares panorama-import` gives the displays to Lares (once, a diff and a typed yes)")
    elif not req:
        rep.row("-", "panorama", "%s requires config/monitors; `lares panorama-import` gives the displays to Lares instead (once, a diff and a typed yes)" % old[0])
    elif not os.path.isfile(gen):
        rep.row("DIFFERS", "panorama", "%s requires it, but %s is not there (it is generated, so a clone of your config never has it): the shell writes it at its next start"
                % (req[0], tilde(gen)))
    else:
        rep.row("ok", "panorama", req[0])
    for at in old if req else []:
        rep.row("STALE", "monitors", "%s requires config/monitors beside Panorama: the two fight over the displays" % at)
    for at in others if req else []:   # before the import they are the user's own
        rep.row("CONFLICT", "hl.monitor", "%s sets a monitor outside Panorama: its rule fights the engine's (arrange it in the popup instead)" % at)


def check(ctx, summary):
    cfg, lares = Config(ctx["hypr_dir"]), Lares(ctx["lua"], ctx["shell"], ctx["lock"])
    rep = Report()
    files = {k: tilde(v) for k, v in ctx["files"].items()}
    loaded = cfg.loads[0]["at"] if cfg.loads else ""

    # ---- the one line ----
    starts = [a for a in lares.starts if ctx["theme_login"] or a["label"] != "the theme"]
    own_rule = {r["name"]: next((x["at"] for x in cfg.rules if x["ns"] == r["ns"] and x["no_anim"]), "") for r in lares.rules}
    own_start = {a["label"]: [x for x in cfg.execs if same_exec(x["cmd"], a["cmd"])] for a in starts}
    own = any(own_rule.values()) or any(own_start.values()) or any(x["name"] == n for x in cfg.envs for n, _ in lares.env) or any(r["name"] in own_rule for r in cfg.rules)
    if loaded or not own:
        rep.section("Lares in your config -- %s" % tilde(os.path.join(ctx["hypr_dir"], "hyprland.lua")))
    if not loaded and not own:
        if no_config(ctx):
            rep.row("note", "hyprland.lua", no_config(ctx))
        rep.row("MISSING", "lares.lua", "add at the end: the layer rules, the environment and what starts at login", load_line(ctx["shell"]))
    for x in cfg.loads:
        missing = os.path.isdir(ctx["shell"]) and not os.path.isfile(x["path"])
        if missing:
            rep.row("DIFFERS", "lares.lua", "%s loads %s, which is not there: the line is" % (x["at"], tilde(x["path"])), load_line(ctx["shell"]))
        else:
            rep.row("ok", "lares.lua", x["at"])
    for t in cfg.tables:
        after = [x for x in cfg.loads if x["file"] == t["file"] and x["line"] < t["line"]]
        if t["local"]:
            rep.row("DIFFERS", "lares_keys", "%s makes it a `local`, which lares.lua cannot see: leave the word out" % t["at"])
        elif not loaded and own:
            rep.row("DIFFERS", "lares_keys", "%s is a table for lares.lua, and nothing loads that: add below it" % t["at"], load_line(ctx["shell"]))
        elif after:
            rep.row("DIFFERS", "lares_keys", "%s stands below the line that loads lares.lua (%s): move it above" % (t["at"], after[0]["at"]))
        for _, name, at in t["rows"]:
            if name not in lares.by_name:
                rep.row("STALE", "lares_keys", "%s: Lares has no action \"%s\" (`lares keys` lists them)" % (at, name))
    twice = "%s; lares.lua has it too, so this line can go"

    # ---- the keys: only those that are Lares's ----
    rep.section("keys -- any .lua file of %s counts; `lares keys` says what else can have one" % tilde(ctx["hypr_dir"]))
    told = set()
    for b in cfg.binds:
        name = lares.action_of(b["disp"])
        if not name or b["mk"] in told:
            continue
        a, hits = lares.by_name[name], [x for x in cfg.binds if x["mk"] == b["mk"]]
        if lock_key_unmodded(b["mk"]):
            continue                                                                                            # told below
        told.add(b["mk"])
        if len(hits) > 1:
            rep.row("CONFLICT", b["keys"], "bound %d times (%s): Hyprland runs every one" % (len(hits), ", ".join("%s: %s" % (x["at"], describe(x["disp"])) for x in hits)))
        elif a.get("opt") == "locked" and not b["locked"]:
            rep.row("DIFFERS", b["keys"], "%s binds it without { locked = true }: it does nothing while the screen is locked" % b["at"], bind_line(a, b["keys"]))
        elif a.get("opt") == "nonconsuming" and not b["nonconsuming"]:
            rep.row("DIFFERS", b["keys"], "%s binds it without { non_consuming = true }: the key no longer reaches the application" % b["at"], bind_line(a, b["keys"]))
        else:
            rep.row("ok", b["keys"], "%s (%s)" % (name, b["at"]))

    # ---- the layer rules ----
    rep.section("layer rules" + ("" if loaded else " -- %s" % files["layerrules"]))
    for r in lares.rules if loaded or own else []:
        line = 'hl.layer_rule({ name = "%s", match = { namespace = "%s" }, no_anim = true })' % (r["name"], r["ns"])
        named = [x for x in cfg.rules if x["name"] == r["name"]]
        if own_rule[r["name"]]:
            rep.row("note" if loaded else "ok", r["name"], twice % own_rule[r["name"]] if loaded else own_rule[r["name"]])
        elif loaded:
            rep.row("ok", r["name"], "lares.lua")
        elif named:
            rep.row("DIFFERS", r["name"], "%s names the rule, with another namespace or without no_anim = true:" % named[0]["at"], line)
        else:
            rep.row("MISSING", r["name"], "add to %s:" % files["layerrules"], line)

    # ---- the environment ----
    rep.section("environment" + ("" if loaded else " -- %s" % files["environment"]))
    for name, value in lares.env if loaded or own else []:
        line = 'hl.env("%s", %s)' % (name, lua_quote(value))
        hits = [x for x in cfg.envs if x["name"] == name]
        same = next((x["at"] for x in hits if x["value"] == value), "")
        if not hits and loaded:
            rep.row("ok", name, "lares.lua")
        elif not hits:
            rep.row("MISSING", name, "add to %s:" % files["environment"], line)
        elif same:
            rep.row("note" if loaded else "ok", name, twice % same if loaded else same)
        else:
            x = hits[0]
            why = stale_reasons(x["value"] or "", ctx)
            rep.row("STALE" if why else "DIFFERS", name, "%s sets it to %s%s:" % (x["at"], x["value"], "; " + "; ".join(why) if why else ""), line)

    # ---- the autostart lines ----
    rep.section("autostart" + ("" if loaded else " -- inside hl.on(\"hyprland.start\", ...) in %s" % files["autostart"]))
    used_execs = set()
    for a in starts if loaded or own else []:
        hits = own_start[a["label"]]
        used_execs.update(x["id"] for x in hits)
        if hits:
            rep.row("note" if loaded else "ok", a["label"], twice % hits[0]["at"] if loaded else hits[0]["at"])
        elif loaded:
            rep.row("ok", a["label"], "lares.lua")
        else:
            rep.row("MISSING", a["label"], "add (%s):" % a["why"], "hl.exec_cmd(%s)" % lua_quote(a["cmd"]))

    # ---- the displays (Panorama) ----
    panorama_rows(rep, ctx["hypr_dir"])

    # ---- the rest of the config that names the shell ----
    rep.section("other lines that name the shell")
    globals_ = {a["name"] for a in lares.actions if not a.get("run")} | set(ctx["own_globals"])
    for b in cfg.binds:
        kind, v = b["disp"]
        on = lambda name, keys=b["keys"]: bind_line(lares.by_name[name], keys) if name in lares.by_name else None      # noqa: E731
        if kind == "global" and v not in globals_:
            rep.row("STALE", b["keys"], "%s binds lares:%s, a global the shell does not have" % (b["at"], v))
        elif kind == "global" and lock_key_unmodded(b["mk"]):
            rep.row("STALE", b["keys"], "%s binds lares:%s on a bare lock key, which never fires on Hyprland 0.57 (the key is "
                    "matched WITH its own modifier); the line is" % (b["at"], v), on(v, ("CAPS + " if b["mk"][1] == "caps_lock" else "MOD2 + ") + b["keys"]))
        elif kind == "oldglobal":
            rep.row("STALE", b["keys"], "%s binds quickshell:%s, the OLD app id (the shell's is lares); the line is" % (b["at"], v), on(v))
        elif kind == "exec" and not lares.action_of(b["disp"]):
            why = stale_reasons(v, ctx)
            w = [os.path.basename(x) for x in words(v)]
            what = "restart" if {"fallback", "restart"} & set(w) else "screenshot" if "shot.sh" in w else ""
            if why:
                rep.row("STALE", b["keys"], "%s %s%s" % (b["at"], "; ".join(why), "; the line is" if what else ""), on(what))
    old_ns = (ctx.get("old") or {}).get("namespaces", {})
    for r in cfg.rules:
        if r["ns"] in old_ns:
            rep.row("STALE", "layer rule", "%s names the OLD namespace %s (now %s): the shell's rule is in the layer rules above" % (r["at"], r["ns"], old_ns[r["ns"]]))
    for x in cfg.execs:
        if x["id"] in used_execs:
            continue
        for why in stale_reasons(x["cmd"], ctx):
            rep.row("STALE", "exec_cmd", "%s %s" % (x["at"], why))
        cmd = words(x["cmd"]) or [""]
        for n in ctx.get("notes", []):
            if cmd[0] in n["programs"]:
                rep.row("note", "exec_cmd", "%s %s" % (x["at"], n["note"]))
        for programs, kind, why in REPLACED:
            for p in [os.path.basename(w) for w in cmd if os.path.basename(w) in programs][:1]:
                rep.row(kind, "exec_cmd", "%s starts %s: %s. The line can go" % (x["at"], p, why))

    counts = rep.counts
    if summary:
        n = rep.problems()
        if n == 0:
            print("your Hyprland config has every line the shell needs" + (" (%s loads lares.lua)" % loaded if loaded else ""))
        elif not loaded and not own and n == 1:
            print("%s. Add at the end of %s: %s" % (no_config(ctx) or "nothing in it loads Lares yet", tilde(os.path.join(ctx["hypr_dir"], "hyprland.lua")), load_line(ctx["shell"])))
        else:
            print("%d line(s) of your Hyprland config differ from what the shell needs (%s): lares binds shows them"
                  % (n, ", ".join("%d %s" % (counts[k], k) for k in Report.PROBLEMS if counts[k])))
        return 0 if n == 0 else 1
    rep.print()
    print("%s -- nothing was written" % ", ".join("%d %s" % (counts[k], k) for k in Report.PROBLEMS))
    return 0 if rep.problems() == 0 else 1


# ==================================================================================================
# keys
# ==================================================================================================
MODS = ((64, "SUPER"), (4, "CTRL"), (1, "SHIFT"), (8, "ALT"), (2, "CAPS"), (16, "MOD2"), (32, "MOD3"), (128, "MOD5"))
OTHER_MODS = ("SUPER + ALT", "SUPER + CTRL", "SUPER + CTRL + ALT", "SUPER + SHIFT + ALT", "SUPER + CTRL + SHIFT")


def live_binds(path):
    """Hyprland's own list; None when it did not answer. A bind of a keycode has no name to compare."""
    try:
        rows = json.load(open(path)) if path else None
        return [{"at": "", "mk": (b["modmask"], b["key"].lower()), "disp": ("live", b.get("description") or ""),
                 "keys": " + ".join([n for m, n in MODS if b["modmask"] & m] + [b["key"].upper() if len(b["key"]) == 1 else b["key"]])}
                for b in rows if b["key"] and not b.get("submap")] if isinstance(rows, list) else None
    except (OSError, ValueError, KeyError, TypeError):
        return None


def keys(ctx, live_path, count, table_only=False):
    """The list; with table_only the basic set alone, as the text of a lares_keys table ("" when there is none to propose)."""
    cfg, lares = Config(ctx["hypr_dir"]), Lares(ctx["lua"], ctx["shell"], ctx["lock"])
    live = live_binds(live_path)
    taken, has = {}, {}
    for b in cfg.binds + (live or []):
        name = b["disp"][1][len("lares:"):] if b["disp"][0] == "live" and b["disp"][1].startswith("lares:") else lares.action_of(b["disp"])
        if b["mk"] not in taken and name in lares.by_name:
            has.setdefault(name, []).append(b)
        taken.setdefault(b["mk"], b)
    off = {k for k, v in (ctx["modules"] or {}).items() if v is False}
    off |= ({"picker"} if "clipboard" in off else set()) | ({"audio"} if "volume" in off else set())
    off |= {a["name"] for a in lares.actions if a["name"].startswith("dictate")} if ctx["dictation"] is False else set()
    nothing = {a["name"]: why for a in lares.actions for start, why in ctx["nothing"].items() if a["name"].startswith(start) and a["name"] not in off and a["name"] not in has}

    if count:
        print(sum(len(v) for v in has.values()))
        return 0
    without = [a for a in lares.actions if a["name"] not in has and a["name"] not in off and a["name"] not in nothing]
    given = {modmask_key(a["key"]) for a in without}
    free, yours = [], []
    for a in without:
        mk = modmask_key(a["key"])
        if mk not in taken:
            free.append((a, a["key"]))
        elif a["key"].split(" + ")[-1].startswith("XF86"):     # a key made for this one thing: another key would be no proposal
            yours.append((a, taken[mk]))
        else:
            for mods in OTHER_MODS:
                k = "%s + %s" % (mods, a["key"].split(" + ")[-1])
                if modmask_key(k) not in taken and modmask_key(k) not in given:
                    given.add(modmask_key(k))
                    free.append((a, k))
                    break
            else:
                yours.append((a, taken[mk]))
    loaded = bool(cfg.loads) or any(b["disp"][1].startswith("lares:") for b in live or [])     # lares.lua signs its binds
    table = loaded or not has
    first = table and not loaded
    code = {a["name"]: '["%s"] = "%s",' % (k, a["name"]) if table else bind_line(a, k) for a, k in free}
    # a command's bind is long: it does not push the words of the others aside
    width = max([len(c) for n, c in code.items() if table or len(c) < 80] or [0])
    def line(a): return "    %-*s  -- %s" % (width, code[a["name"]], a["does"])      # noqa: E306
    basic = [a for a, _ in free if a.get("basic")]
    rest = [a for a, _ in free if not a.get("basic")]
    if table_only:
        return "\n".join(["lares_keys = {"] + [line(a) for a in basic] + ["}"]) + "\n" if basic and table else ""
    print("lares keys -- what can have a key, what has one, and a free key for the rest. Which keys you use is up to you.")
    if live is None:
        print("(Hyprland did not answer: a key is called free when no .lua file of %s binds it)" % tilde(ctx["hypr_dir"]))
    if has:
        print("\nHAVE A KEY")
        for a in lares.actions:
            for b in has.get(a["name"], []):
                print("  %-30s %-26s %s" % (b["keys"], a["name"], a["does"] + (" (%s)" % b["at"] if b["at"] else "")))
    if no_config(ctx):
        print("\n(%s)" % no_config(ctx))
    if first:
        print("\nTO BEGIN WITH -- at the end of %s; every key here is free" % tilde(os.path.join(ctx["hypr_dir"], "hyprland.lua")))
        print("\n".join(["    lares_keys = {"] + ["    " + line(a) for a in basic] + ["    }", "    " + load_line(ctx["shell"])]))
    elif basic:
        print("\nTHE BASIC SET, without a key -- %s; every key here is free" % ("for your lares_keys" if table else "lines for your config"))
        print("\n".join(line(a) for a in basic))
    if rest:
        print("\nCAN HAVE A KEY -- %s; every key here is free, and any other will do" % ("more lines for the table" if first else "for your lares_keys" if table else "lines for your config"))
        print("\n".join(line(a) for a in rest))
    if yours:
        print("\nYOUR OWN, and fine -- these keys run something of yours. Lares can take one over when that line goes")
        for a, b in yours:
            what = "" if b["disp"][0] == "live" else describe(b["disp"])
            print("  %-30s %-26s %s" % (a["key"], a["name"], "now: %s" % " ".join(x for x in (what, "(%s)" % b["at"] if b["at"] else "in Hyprland's list") if x)))
    if off:
        print("\n(switched off in lares.jsonc, so not listed: %s)" % ", ".join(a["name"] for a in lares.actions if a["name"] in off))
    for why in dict.fromkeys(nothing.values()):
        print("\n(not listed: %s. %s)" % (", ".join(n for n in nothing if nothing[n] == why), why[0].upper() + why[1:]))
    return 0


# ==================================================================================================
# add: lines in a file of yours, for `lares setup --run`, which shows them and asks
# ==================================================================================================
def with_hypridle(text, act):
    """The text of hypridle.conf whose general block runs the Lares lock; what stood there stays as a comment."""
    want = [("lock_cmd", act), ("before_sleep_cmd", act), ("inhibit_sleep", "3")]
    lines = text.split("\n")
    top = next((n for n, l in enumerate(lines) if re.match(r"\s*general\s*\{", l)), None)
    if top is None:
        return "general {\n%s}\n%s" % ("".join("    %s = %s\n" % w for w in want), "\n" + text if text.strip() else "")
    end = next((n for n in range(top + 1, len(lines)) if re.match(r"\s*\}", lines[n])), None)
    if end is None or "}" in lines[top]:
        raise Refused("its general block is written in a way this cannot follow: the three lines are yours to add")
    body = []
    for l in lines[top + 1:end]:
        m = re.match(r"(\s*)(\w+)\s*=", l)
        body.append(m.group(1) + "# " + l.strip() if m and m.group(2) in dict(want) else l)
    return "\n".join(lines[:top + 1] + ["    %s = %s" % w for w in want] + body + lines[end:])


def add(args):
    """The change as "<key> <file>" and a diff; with --write <key> it is written, if it is still the one that was shown."""
    if args.what == "hypridle":
        path = args.file
        old = read_text(path)[1] if os.path.exists(path) else ""
        new = with_hypridle(old, args.text)
    elif args.what == "path":
        path = args.file
        old = read_text(path)[1] if os.path.exists(path) else ""
        new = (old if old.endswith("\n") or not old else old + "\n") + args.text + "\n"
    else:
        ctx = json.load(open(args.ctx))
        cfg, path = Config(ctx["hypr_dir"]), os.path.join(ctx["hypr_dir"], "hyprland.lua")
        load = load_line(ctx["shell"])
        if args.what == "keys" and cfg.loads:
            path = os.path.join(ctx["hypr_dir"], cfg.loads[0]["file"])
        if no_config(ctx):
            raise Refused("%s. The line is %s" % (no_config(ctx), args.text or load))
        old = read_text(path)[1]
        end = old if old.endswith("\n") or not old else old + "\n"
        if args.what == "keys":
            table = keys(ctx, args.live, False, True)
            if cfg.tables or not table:
                raise Refused("`lares keys` lists what can have a key: which one is up to you")
            if cfg.loads:                   # lares.lua reads the table as it is loaded: it stands above that line
                lines = old.split("\n")
                n = cfg.loads[0]["line"] - 1
                new = "\n".join(lines[:n] + table.rstrip("\n").split("\n") + lines[n:])
            else:
                new = end + table + load + "\n"
        elif args.what == "load":
            if cfg.loads or cfg.tables:
                raise Refused("this one is yours: `lares binds` shows the lines that differ")
            new = end + load + "\n"
        else:
            new = end + args.text + "\n"
    key = sha((old + "\0" + new).encode("utf-8"))
    if not args.write:
        print(key, path)
        sys.stdout.write("".join(l if l.endswith("\n") else l + "\n" for l in difflib.unified_diff(
            old.splitlines(True), new.splitlines(True), tilde(path) + " (now)", tilde(path) + " (after)", n=1) if not l.startswith("@@")))
        return 0
    if key != args.write:
        raise Refused("%s changed while it was shown: nothing was written" % tilde(path))
    real = os.path.realpath(path)
    os.makedirs(os.path.dirname(real), exist_ok=True)
    write_whole(real, new.encode("utf-8"), os.stat(real).st_mode & 0o777 if os.path.exists(real) else 0o644)
    return 0


# ==================================================================================================
# cleanup-marks
# ==================================================================================================
def clean(text):
    """(new text, marks dropped, old lines dropped). Raises Refused on a block that is not closed properly."""
    nl = text.endswith("\n")
    lines = (text[:-1] if nl else text).split("\n") if text else []
    out, block, marks, old, dropped_since = [], None, 0, 0, False
    for n, line in enumerate(lines, 1):
        m = MARK_BEGIN.match(line)
        if m:
            if block is not None:
                raise Refused("line %d opens block %s inside block %s" % (n, m.group(1), block[0]))
            block = (m.group(1), n)
            marks += 1
            dropped_since = True
            continue
        m = MARK_END.match(line)
        if m:
            if block is None:
                raise Refused("line %d ends block %s, which never began" % (n, m.group(1)))
            if m.group(1) != block[0]:
                raise Refused("line %d ends block %s inside block %s" % (n, m.group(1), block[0]))
            block = None
            marks += 1
            dropped_since = True
            continue
        if MARK_OLD.match(line):
            old += 1
            dropped_since = True
            continue
        if line.strip() == "" and out and out[-1].strip() == "" and dropped_since:
            continue   # a blank run a dropped block leaves behind becomes one blank line
        if line.strip() != "":
            dropped_since = False
        out.append(line)
    if block is not None:
        raise Refused("block %s (line %d) never ends" % block)
    new = "\n".join(out) + ("\n" if nl and out else "")
    return new, marks, old


def has_marks(text):
    return any(MARK_BEGIN.match(l) or MARK_END.match(l) or MARK_OLD.match(l) for l in text.split("\n"))


def unified(path, old, new):
    lines = difflib.unified_diff(old.splitlines(True), new.splitlines(True), "%s (now)" % tilde(path), "%s (cleaned)" % tilde(path))
    return "".join(l if l.endswith("\n") else l + "\n\\ No newline at end of file\n" for l in lines)


def read_text(path):
    with open(path, "rb") as f:
        data = f.read()
    return data, data.decode("utf-8")


def write_whole(path, data, mode):
    d = os.path.dirname(path) or "."
    tmp = os.path.join(d, ".%s.lares-cleanup.%d" % (os.path.basename(path), os.getpid()))
    with open(tmp, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def plan_cleanup(args):
    files, seen = [], set()
    rec_path = os.path.join(args.state, "record.json")
    rec = {}
    if os.path.exists(rec_path):
        try:
            rec = json.load(open(rec_path)).get("files", {})
        except (OSError, ValueError):
            rec = {}
    for p in list(args.file or []) + sorted(rec):
        if p not in seen:
            seen.add(p)
            files.append(p)
    # chezmoi is not used: its source dir (the record lists hypridle.conf's template there) is left exactly as it is
    cz_dir = os.path.realpath(os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "chezmoi"))
    plan = []
    for path in files:
        if os.path.realpath(path).startswith(cz_dir + os.sep):
            plan.append({"path": path, "state": "left"})
            continue
        if not os.path.lexists(path):
            plan.append({"path": path, "state": "absent"})
            continue
        if os.path.islink(path):
            try:
                _, text = read_text(path)
            except (OSError, UnicodeDecodeError):
                text = ""
            if has_marks(text):
                raise Refused("%s is a symlink: the cleanup writes regular files only (clean its target by hand)" % tilde(path))
            plan.append({"path": path, "state": "clean"})
            continue
        if not os.path.isfile(path):
            plan.append({"path": path, "state": "absent"})
            continue
        data, text = read_text(path)
        item = {"path": path, "before": sha(data), "mode": os.stat(path).st_mode & 0o7777, "old_text": text}
        if has_marks(text):
            try:
                item["new_text"], item["marks"], item["old_lines"] = clean(text)
            except Refused as e:
                raise Refused("%s: %s" % (tilde(path), e))
            item["state"] = "clean-up"
        else:
            item["state"] = "clean"
        plan.append(item)
    return plan


def state_plan(args):
    items = []
    if os.path.isdir(args.state):
        items.append(("state", args.state))
    logs = os.path.join(args.persist, "last-trial")
    if os.path.isdir(logs):
        items.append(("logs", logs))
    marker = os.path.join(args.persist, "first-trial-done")
    if os.path.exists(marker):
        items.append(("drop", marker))
    return items


def archive_dir(persist):
    base = os.path.join(persist, "deploy-archive-" + datetime.date.today().isoformat())
    d, n = base, 2
    while os.path.exists(d):
        d, n = "%s-%d" % (base, n), n + 1
    return d


def cmd_cleanup(args):
    try:
        plan = plan_cleanup(args)
    except Refused as e:
        print("REFUSED: %s -- nothing was written" % e)
        return 1
    writes = [item for item in plan if item.get("state") == "clean-up"]
    st = state_plan(args)
    if not writes and not st:
        print("nothing to clean up: no file carries the marks of `lares deploy`, and no deploy record is kept")
        return 0
    print("lares cleanup-marks -- the lines an earlier `lares deploy` added stay as plain lines; its BEGIN / END marks and the")
    print("lines it had commented out (\"qs-shell deploy: <line>\") go. Nothing else in the files changes.\n")
    for item in plan:
        if item.get("state") == "clean-up":
            print("WILL CLEAN  %s: %d mark line(s) and %d commented-out line(s) out" % (tilde(item["path"]), item["marks"], item["old_lines"]))
        elif item.get("state") == "clean":
            print("clean       %s" % tilde(item["path"]))
        elif item.get("state") == "left":
            print("left alone  %s (chezmoi's source: chezmoi is not used)" % tilde(item["path"]))
        elif item.get("state") == "absent":
            print("not there   %s" % tilde(item["path"]))
    arch = archive_dir(args.persist)
    for kind, path in st:
        if kind == "state":
            print("WILL MOVE   %s (deploy's record, and originals/: your files as they were before the first deploy) to %s/"
                  % (tilde(path), tilde(arch)))
        elif kind == "logs":
            print("WILL MOVE   %s (an earlier trial's logs) to %s/" % (tilde(path), tilde(arch)))
        else:
            print("WILL REMOVE %s (an earlier trial's marker)" % tilde(path))
    for item in writes:
        print()
        sys.stdout.write(unified(item["path"], item["old_text"], item["new_text"]))
    if args.dry_run:
        print("\nnothing was changed")
        return 0
    sys.stdout.write("\nType yes to write the files above: ")
    sys.stdout.flush()
    answer = sys.stdin.readline().strip()
    if not sys.stdin.isatty():
        print()   # a terminal echoes the typed line's end; an answer from a pipe does not
    if answer != "yes":
        print("nothing was written")
        return 1
    for item in writes:   # the plan was made from these bytes: anything that moved since refuses the whole run
        if os.path.islink(item["path"]) or not os.path.isfile(item["path"]) or sha(open(item["path"], "rb").read()) != item["before"]:
            print("REFUSED: %s changed while the plan was shown -- nothing was written; run it again" % tilde(item["path"]))
            return 1
    done = []
    try:
        for item in writes:
            write_whole(item["path"], item["new_text"].encode("utf-8"), item["mode"])
            done.append(item)
            print("written     %s" % tilde(item["path"]))
    except OSError as e:
        print("FAILED writing %s: %s -- putting back what this run wrote" % (tilde(item["path"]), e))
        for d in done:
            try:
                write_whole(d["path"], d["old_text"].encode("utf-8"), d["mode"])
            except OSError as e2:
                print("FAILED to put back %s: %s" % (tilde(d["path"]), e2))
        return 1
    if st:
        os.makedirs(arch, exist_ok=True)
        for kind, path in st:
            if kind == "state":
                for name in sorted(os.listdir(path)):
                    shutil.move(os.path.join(path, name), os.path.join(arch, name))
                os.rmdir(path)
                print("moved       %s -> %s/" % (tilde(path), tilde(arch)))
            elif kind == "logs":
                shutil.move(path, os.path.join(arch, os.path.basename(path)))
                print("moved       %s -> %s/" % (tilde(path), tilde(arch)))
            else:
                os.unlink(path)
                print("removed     %s" % tilde(path))
    print("\ndone: the config files hold plain lines now; `lares binds` checks them against what the shell needs")
    return 0


def main():
    ap = argparse.ArgumentParser(prog="lares-config.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("--ctx", required=True)
    c.add_argument("--summary", action="store_true")
    k = sub.add_parser("keys")
    k.add_argument("--ctx", required=True)
    k.add_argument("--live", default="")
    k.add_argument("--count", action="store_true")
    a = sub.add_parser("add")
    a.add_argument("what", choices=["load", "keys", "line", "hypridle", "path"])
    for o in ("--ctx", "--live", "--text", "--file", "--write"):
        a.add_argument(o, default="")
    m = sub.add_parser("cleanup-marks")
    m.add_argument("--state", required=True)
    m.add_argument("--persist", required=True)
    m.add_argument("--file", action="append")
    m.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    if args.cmd == "check":
        return check(json.load(open(args.ctx)), args.summary)
    if args.cmd == "keys":
        return keys(json.load(open(args.ctx)), args.live, args.count)
    if args.cmd == "add":
        try:
            return add(args)
        except Refused as e:
            print(e, file=sys.stderr)
            return 1
    return cmd_cleanup(args)


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""lares-uninstall.py -- what `lares uninstall --run` does with files of your own (tools/shell/lares-uninstall.sh asks, this one works).

  lares-uninstall.py check FILE N...        "<sha> n n": which of those lines can become a comment and leave the file whole
  lares-uninstall.py diff FILE N...         that change as a diff
  lares-uninstall.py write FILE SHA N...    that change, written; refused when the file is no longer the one that was shown (exit 1)
  lares-uninstall.py displays               a Hyprland file with one plain hl.monitor for each display, as they are now

A line becomes a COMMENT, never nothing: you can read what was there, and take it back. Only a line that is a whole statement by itself is
taken: a call in Lua, `key = value` in a .conf, one command in a shell's start file. What is part of something bigger (an argument, the head of
an `if`, a variable another line may use) and every script stays for you: what should stand there instead is not to be guessed.
"""
import difflib
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lib"))
sys.dont_write_bytecode = True
import atomic  # noqa: E402

LUA_WORDS = {"and", "do", "else", "elseif", "end", "for", "function", "if", "in", "local", "not", "or", "repeat", "return", "then", "until", "while"}
SHELL_WORDS = {"if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac", "select", "function", "begin", "end", "switch", "{", "}"}
START_FILES = {".bashrc": "bash", ".bash_profile": "bash", ".profile": "bash", ".zshrc": "zsh", "config.fish": "fish"}


def lua_reader():
    """lares-config.py's reader of Lua text: no_comments, balanced."""
    spec = importlib.util.spec_from_file_location("lares_config", os.path.join(HERE, "lares-config.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def near(lines, n, step):
    """The nearest line above (-1) or below (1) that says something."""
    n += step
    while 0 <= n < len(lines):
        if lines[n].strip():
            return lines[n].strip()
        n += step
    return ""


def lua_whole(lines, n, reader):
    s = lines[n].strip().rstrip(";").rstrip()
    m = re.match(r"([A-Za-z_][\w.:]*)\s*\(", s)
    if not m or m.group(1) in LUA_WORDS or reader.balanced(s, m.end() - 1) != len(s):
        return False
    above, below = near(lines, n, -1), near(lines, n, 1)
    return not re.search(r"([,({\[=+\-*/<>&|~%^]|\.\.|\b(and|or|not|return|in))$", above) and not re.match(r"[,)}\]=+\-*/<>&|%^.:(\[]|(and|or)\b", below)


def conf_whole(lines, n):
    return bool(re.match(r"\s*[A-Za-z][\w:.-]*\s*=", lines[n])) and not lines[n].rstrip().endswith("\\") and not (n and lines[n - 1].rstrip().endswith("\\"))


def shell_whole(lines, n):
    s, above = lines[n].strip(), lines[n - 1].rstrip() if n else ""
    cont = r"(\\|&&|\||\(|\{)$"
    return s.split()[0] not in SHELL_WORDS and not re.search(cont, s) and not re.search(cont, above) and not re.search(r";\s*(then|do)\b", s)


def commented(lines, picked, mark):
    out = list(lines)
    for n in picked:
        body = out[n].lstrip()
        out[n] = out[n][:len(out[n]) - len(body)] + mark + " " + body
    return out


def parses(shell, text):
    """None: that shell is not here to ask."""
    if not shutil.which(shell):
        return None
    return subprocess.run([shell, "-n"], input=text.encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def plan(path, numbers):
    """(old bytes, new text, the line numbers that become comments)"""
    with open(path, "rb") as f:
        data = f.read()
    text = data.decode("utf-8", "surrogateescape")
    lines, name = text.split("\n"), os.path.basename(path)
    asked = [n - 1 for n in numbers if 0 < n <= len(lines)]
    if name in START_FILES:
        mark, picked = "#", []
        for n in asked:      # one at a time: a line that is the only one in an `if` takes the file down with it
            if not shell_whole(lines, n):
                continue
            ok = parses(START_FILES[name], "\n".join(commented(lines, picked + [n], mark)))
            if ok or (ok is None and lines[n][:1].strip()):
                picked.append(n)
    elif name.endswith(".lua"):
        reader = lua_reader()
        code = reader.no_comments(text).split("\n")
        mark = "--"
        picked = [n for n in asked if "[[" not in code[n] and lua_whole(code, n, reader)]
    elif name.endswith(".conf"):
        mark, picked = "#", [n for n in asked if conf_whole(lines, n)]
    else:
        mark, picked = "#", []
    return data, "\n".join(commented(lines, picked, mark)), [n + 1 for n in picked]


def displays():
    """What `hyprctl monitors` says is on, as lines of a Hyprland config that need nothing of Lares."""
    out = subprocess.run(["hyprctl", "monitors", "all", "-j"], capture_output=True, timeout=5)
    mons = [m for m in json.loads(out.stdout) if not re.match(r"(HEADLESS|WL|X11|lares|cast)", m["name"], re.I)]
    if not any(not m.get("disabled") for m in mons):
        raise ValueError("no display is on")
    # an external display is known by its description: a dock gives its connector another name every time
    text = lambda s: '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'  # noqa: E731
    ident = lambda m: m["name"] if re.match(r"(eDP|LVDS|DSI)", m["name"]) or not m.get("description") else "desc:" + m["description"]  # noqa: E731
    names = {str(m["id"]): m["name"] for m in mons}
    rows = ["-- The displays, as they were when Lares was removed (`lares uninstall --run`). An ordinary part of your Hyprland config now: change it as you like."]
    for m in sorted(mons, key=lambda m: m["id"]):
        row = ["output = " + text(ident(m))]
        if m.get("disabled"):       # a comment: Panorama turns the laptop's own panel on again when the other display goes, a plain line would keep it dark
            rows.append("-- off just now: hl.monitor({ %s, disabled = true })   -- %s" % (row[0], m["name"]))
            continue
        row += ['mode = "%dx%d@%.2f"' % (m["width"], m["height"], m["refreshRate"]), 'position = "%dx%d"' % (m["x"], m["y"]), "scale = %g" % m["scale"]]
        if m.get("transform"):
            row.append("transform = %d" % m["transform"])
        if "2101010" in m.get("currentFormat", ""):
            row.append("bitdepth = 10")
        if names.get(str(m.get("mirrorOf"))):
            row.append("mirror = " + text(names[str(m["mirrorOf"])]))
        rows.append("hl.monitor({ %s })   -- %s" % (", ".join(row), m["name"]))
    rows.append('hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })   -- any other display')
    return "\n".join(rows) + "\n"


def main(argv):
    if argv[:1] == ["displays"]:
        try:
            sys.stdout.write(displays())
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
            print("Hyprland does not say which displays are on: %s" % e, file=sys.stderr)
            return 1
        return 0
    what, path, rest = argv[0], argv[1], argv[2:]
    want = rest.pop(0) if what == "write" else None
    data, new, picked = plan(path, [int(n) for n in rest])
    sha = hashlib.sha256(data).hexdigest()
    if what == "check":
        print(sha, *picked)
    elif what == "diff":
        old = data.decode("utf-8", "surrogateescape")
        sys.stdout.reconfigure(errors="replace")
        sys.stdout.writelines(l for l in difflib.unified_diff(old.splitlines(True), new.splitlines(True), path + " (now)", path + " (after)", n=0) if not l.startswith("@@"))
    elif sha != want:
        print("%s changed while it was shown: nothing was written" % path, file=sys.stderr)
        return 1
    else:
        real = os.path.realpath(path)
        mode = os.stat(real).st_mode & 0o777
        atomic.write_bytes(real, new.encode("utf-8", "surrogateescape"))
        os.chmod(real, mode)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

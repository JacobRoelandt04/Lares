#!/usr/bin/env python3
"""dead_members.py -- the members of our QML and JS that nothing names: a property, function, signal, id or top-level JS function / var
declared once and written nowhere else in the repository.

    tools/dev/dead_members.py [--all] [--ids] [PATH ...]      default: modules lock
      --all    also the ones that only tools/dev or mockups name (a member kept for a probe is no fault; read before removing)

It counts WORDS over every tracked text file (a string counts: `"x" in item`, a shader's uniform, a config key), so a member reached
through a name built at run time ("on" + name, style["a" + b]) is reported although it lives: read each before removing it. A property's
own change handler is a use. Left out, since nothing ever names them: a Connections' `function onX`, an IpcHandler's functions, a property
that only holds a helper object (`property Timer _t: Timer {`). An unused id costs nothing and is listed with --ids alone.
Not a gate: a list to read. Prints one line each and `DEAD_MEMBERS <n>`.
"""
import collections
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TEXT = re.compile(r"\.(qml|js|py|sh|jsonc|json|rs|lua|c|bash|html|frag|vert|glsl|in|txt)$|qmldir$|/lares|themectl$|helper$")
WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
DECL = [
    ("property", re.compile(r"^\s*(?:default\s+|required\s+|readonly\s+)*property\s+(?:list<\w+>|[\w.<>]+)\s+(\w+)")),
    ("function", re.compile(r"^\s*function\s+(\w+)\s*\(")),
    ("signal", re.compile(r"^\s*signal\s+(\w+)")),
    ("id", re.compile(r"^\s*id:\s*(\w+)")),
]
JS = [("function", re.compile(r"^function\s+(\w+)\s*\(")), ("var", re.compile(r"^(?:var|const|let)\s+(\w+)\s*="))]


def strip(t):
    """comments out (a comment that names a member is no use of it); strings stay"""
    out, i, n = [], 0, len(t)
    while i < n:
        c = t[i]
        if c in "\"'`":
            j = i + 1
            while j < n and t[j] != c and (c == "`" or t[j] != "\n"):
                j += 2 if t[j] == "\\" else 1
            out.append(t[i:j + 1])
            i = j + 1
        elif t.startswith("//", i):
            j = t.find("\n", i)
            i = n if j < 0 else j
        elif t.startswith("/*", i):
            j = t.find("*/", i)
            j = n if j < 0 else j + 2
            out.append("\n" * t.count("\n", i, j))
            i = j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def main():
    show_all = "--all" in sys.argv
    paths = [a for a in sys.argv[1:] if not a.startswith("--")] or ["modules", "lock"]
    files = [f for f in subprocess.check_output(["git", "ls-files"], cwd=ROOT, text=True).split("\n") if f and TEXT.search(f)
             and not f.startswith("docs/")]
    total, prod, src = collections.Counter(), collections.Counter(), {}
    for f in files:
        try:
            t = open(os.path.join(ROOT, f), errors="ignore").read()
        except OSError:
            continue
        if f.endswith((".qml", ".js", ".frag", ".vert", ".glsl", ".jsonc")):
            t = strip(t)
        src[f] = t
        c = collections.Counter(WORD.findall(t))
        total.update(c)
        if not f.startswith(("tools/dev/", "mockups/")):
            prod.update(c)
    n = size = 0
    for f in sorted(src):
        if not f.endswith((".qml", ".js")) or not any(f == p or f.startswith(p.rstrip("/") + "/") for p in paths):
            continue
        lines, ipc, depth = src[f].split("\n"), set(), 0
        for ln, line in enumerate(lines, 1):        # the lines inside an IpcHandler
            if depth or re.search(r"\bIpcHandler\s*\{", line):
                ipc.add(ln)
                depth += line.count("{") - line.count("}")
        for ln, line in enumerate(lines, 1):
            for kind, rx in (DECL if f.endswith(".qml") else JS):
                m = rx.match(line)
                if not m:
                    continue
                w = m.group(1)
                if kind == "id" and "--ids" not in sys.argv or kind == "function" and (re.match(r"on_?[A-Z]", w) or ln in ipc) \
                        or kind == "property" and re.search(r":\s*[A-Z][\w.]*\s*\{\s*$", line):
                    continue
                cap = w[:1].upper() + w[1:]
                if w.startswith("_"):               # `_key` is heard by on_KeyChanged
                    cap = re.sub(r"^(_+)(\w)", lambda k: k.group(1) + k.group(2).upper(), w)
                handler = "on" + cap + ("Changed" if kind == "property" else "")
                uses = total[w] - 1 + total[handler]
                puses = prod[w] - 1 + prod[handler]
                if uses <= 0 or (show_all and puses <= 0):
                    print("%s:%d %s %s%s" % (f, ln, kind, w, "" if uses <= 0 else "   (a probe or a mockup names it)"))
                    n += 1
    print("DEAD_MEMBERS %d" % n)


main()

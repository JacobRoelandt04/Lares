#!/usr/bin/env python3
"""agents_check.py -- the instruction file stays small, true and the only one (AGENTS.md, "Changing this file"), static.

    python3 -B tools/dev/agents_check.py             AGENTS_CHECK RESULT PASS | FAIL
    ARM=<name> python3 -B tools/dev/agents_check.py  one fault, which must be found; ARM=all: every one

WHY. The file it replaced grew to 3200 lines, one true law at a time, until no agent and no person could hold it. Budgets are the only thing that
stops that, so they are a gate: a new law past the budget has to replace an old one. The rest keeps the text true when files move.
In a public copy (no AGENTS.md there, tools/publish/exclude.txt) there is nothing to check.
"""
import os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MAX_LINES, MAX_BYTES = 200, 16384        # AGENTS.md; Antigravity cuts a rule file at 24000 bytes, Claude Code advises under 200 lines
MAX_LAWS, MAX_LAW_BYTES = 25, 8192       # one file of docs/laws/
PAGES = ["AGENTS.md", "docs/parts.md", "docs/design.md", "docs/new_module.md"]
LAW = re.compile(r"^- \*\*(.+?)\.\*\* ", re.M)
QT = {"ListModel", "TextMetrics", "FontMetrics", "ColumnLayout", "ShaderEffectSource", "ScreencopyView", "OpacityMask", "MultiEffect", "SplitParser", "StdioCollector", "ShellRoot",
      "PanelWindow", "FrameAnimation", "MouseArea", "LazyLoader", "FileView", "ShaderEffect"}


class Tree:
    """The repository as text, with one file changed for an ARM."""
    def __init__(self, change=None):
        self.change = change or {}
        self.files = [f for f in subprocess.run(["git", "ls-files", "-co", "--exclude-standard"], cwd=ROOT, capture_output=True, text=True).stdout.split("\n") if f]
        self.set = set(self.files) | set(self.change)
        self.dirs = {os.path.dirname(f) for f in self.set}
        self.dirs |= {d[:i] for d in list(self.dirs) for i in range(len(d)) if d[i] == "/"}

    def read(self, path):
        if path in self.change:
            return self.change[path]
        with open(os.path.join(ROOT, path), encoding="utf-8") as f:
            return f.read()

    def has(self, path):
        path = path.rstrip("/")
        return path in self.set or path in self.dirs


def findings(t):
    bad = []
    agents = t.read("AGENTS.md")
    n, b = agents.count("\n"), len(agents.encode())
    if n > MAX_LINES or b > MAX_BYTES:
        bad.append("AGENTS.md is %d lines, %d bytes; the limit is %d and %d: take something out, or move it to a page it points at" % (n, b, MAX_LINES, MAX_BYTES))
    if t.read("CLAUDE.md").strip() != "@AGENTS.md":
        bad.append("CLAUDE.md must be the one line `@AGENTS.md`: two instruction files are two truths")
    for f in ("GEMINI.md", ".agents/rules", ".cursorrules"):
        if t.has(f):
            bad.append("%s: a second instruction file; Antigravity reads AGENTS.md itself" % f)

    laws = sorted(f for f in t.set if f.startswith("docs/laws/") and f.endswith(".md"))
    for f in laws:
        text = t.read(f)
        titles = LAW.findall(text)
        bullets = len(re.findall(r"^- ", text, re.M))
        if len(titles) > MAX_LAWS or len(text.encode()) > MAX_LAW_BYTES:
            bad.append("%s holds %d laws, %d bytes; the limit is %d and %d: merge or replace one" % (f, len(titles), len(text.encode()), MAX_LAWS, MAX_LAW_BYTES))
        if bullets != len(titles):
            bad.append("%s: every law starts `- **Title.** `; %d of %d do" % (f, len(titles), bullets))
        for d in sorted({x for x in titles if titles.count(x) > 1}):
            bad.append("%s: two laws are called \"%s\"" % (f, d))
        for d in re.findall(r"\b20\d\d-\d\d(?:-\d\d)?\b", text):
            bad.append("%s: a date (%s): a law is the trap and the rule, never the story" % (f, d))
        if "(%s)" % f not in agents:
            bad.append("%s is not in AGENTS.md's table \"Where to read\": nobody will open it" % f)

    stems = {os.path.splitext(os.path.basename(f))[0] for f in t.set}
    for p in PAGES + laws:
        if not t.has(p):
            bad.append("%s is missing" % p)
            continue
        text, here = t.read(p), os.path.dirname(p)
        for link in re.findall(r"\]\(([^)#\s]+)(?:#[^)]*)?\)", text):
            if "://" not in link and not t.has(os.path.normpath(os.path.join(here, link))):
                bad.append("%s links to %s, which is not there" % (p, link))
        for path in re.findall(r"`((?:tools|docs|modules|mockups|themes|\.examples|helpers|lock)/[^`\s]*)`?", text):
            path = path.rstrip(".,;:")
            if not re.search(r"[<>*{]", path) and not t.has(path):
                bad.append("%s names `%s`, which is not there" % (p, path))
        for name in set(re.findall(r"`([A-Z][a-z]+[A-Z][A-Za-z]*)(?:\.js|\.qml)?`", text)) - QT:
            if name not in stems:
                bad.append("%s names the part `%s`, and no file is called that" % (p, name))

    # what goes public (tools/publish/exclude.txt) links to nothing that stays here
    kept = tuple(l.strip() for l in t.read("tools/publish/exclude.txt").splitlines() if l.strip() and l[0] != "#")
    for f in sorted(f for f in t.set if f.endswith(".md") and not f.startswith(kept)):
        for link in re.findall(r"\]\(([^)#\s]+)(?:#[^)]*)?\)", t.read(f)):
            to = os.path.normpath(os.path.join(os.path.dirname(f), link))
            if "://" not in link and (not t.has(to) or (to + "/").startswith(kept) or to in kept):
                bad.append("%s links to %s, which the public copy does not have" % (f, link))

    known = {f: set(LAW.findall(t.read(f))) for f in laws}
    code = [f for f in t.files + [c for c in t.change if c not in t.files] if re.search(r"\.(qml|js|py|sh|bash|frag|vert|glsl|in|rs|c|cpp|lua|jsonc|md)$", f)
            and not f.startswith(("feedback/", "docs/agent_added_files_and_folders/")) and f != "tools/dev/agents_check.py"]
    for f in code:
        try:
            text = t.read(f)
        except (OSError, UnicodeDecodeError):
            continue
        for m in re.finditer(r"(docs/laws/\w+\.md), ([^)\n]+?)\)", text):
            if m.group(2) not in known.get(m.group(1), ()):
                bad.append("%s cites \"%s, %s\", and there is no such law" % (f, m.group(1), m.group(2)))
        if f not in ("AGENTS.md", "CLAUDE.md") and re.search(r"CLAUDE\.md[,:]? [\"A-Za-z]|\(CLAUDE\.md\)", text) and not f.startswith("docs/"):
            bad.append("%s cites CLAUDE.md: say the reason itself, or `(docs/laws/<file>.md, <Title>)`" % f)
    return bad


def arms():
    t = Tree()
    a, q = t.read("AGENTS.md"), t.read("docs/laws/qml.md")
    return {
        "long": ({"AGENTS.md": a + "x\n" * 200}, "the limit is"),
        "second": ({"CLAUDE.md": "@AGENTS.md\n- one more rule\n"}, "two truths"),
        "gemini": ({"GEMINI.md": "rules\n"}, "a second instruction file"),
        "append": ({"docs/laws/qml.md": q + "".join("- **Extra %d.** One more.\n" % i for i in range(20))}, "merge or replace"),
        "story": ({"docs/laws/qml.md": q + "- **Late.** It broke on 2026-11-14.\n"}, "never the story"),
        "orphan": ({"docs/laws/extra.md": "# Laws\n\n- **One.** Text.\n"}, "nobody will open it"),
        "deadlink": ({"AGENTS.md": a.replace("(docs/design.md)", "(docs/gone.md)")}, "links to docs/gone.md"),
        "private": ({"docs/idle.md": t.read("docs/idle.md") + "[the notes](../feedback/general.md)\n"}, "the public copy does not have"),
        "deadpath": ({"AGENTS.md": a + "`tools/dev/gone.sh`\n"}, "names `tools/dev/gone.sh`"),
        "deadpart": ({"docs/parts.md": t.read("docs/parts.md") + "| x | `GoneThing` | y |\n"}, "no file is called that"),
        "deadcite": ({"modules/armed.js": "// why (docs/laws/qml.md, No such law)\n"}, "no such law"),
        "oldcite": ({"modules/armed.js": "// why (CLAUDE.md, the old law)\n"}, "cites CLAUDE.md"),
    }


def main():
    os.chdir(ROOT)
    if not os.path.exists("AGENTS.md"):
        print("AGENTS_CHECK RESULT PASS (no AGENTS.md: a public copy)")
        return 0
    arm = os.environ.get("ARM", "")
    if arm:
        table = arms()
        names = list(table) if arm == "all" else [arm]
        if any(x not in table for x in names):
            print("AGENTS_CHECK RESULT FAIL (unknown ARM=%s; there is: %s)" % (arm, " ".join(table)))
            return 2
        toothless = []
        for x in names:
            change, want = table[x]
            hit = [b for b in findings(Tree(change)) if want in b]
            print("ARM %-9s %s" % (x, "found: " + hit[0][:150] if hit else "NOT FOUND (\"%s\")" % want))
            toothless += [] if hit else [x]
        print("AGENTS_CHECK RESULT %s (%d arms%s)" % ("FAIL" if toothless else "PASS", len(names), ", not found: " + " ".join(toothless) if toothless else ""))
        return 1 if toothless else 0
    bad = findings(Tree())
    for b in bad:
        print("BAD", b)
    a = open("AGENTS.md", encoding="utf-8").read()
    print("AGENTS_CHECK RESULT %s (AGENTS.md %d lines, %d bytes; %d bad)" % ("FAIL" if bad else "PASS", a.count("\n"), len(a.encode()), len(bad)))
    return 1 if bad else 0


sys.exit(main())

#!/usr/bin/env python3
"""lares_open_cases.py -- tools/shell/lares-open: which terminal and which file manager, on desktops made of stub programs.

    python3 -B tools/dev/lares_open_cases.py          must end LARES_OPEN RESULT PASS
    ARM=all python3 -B tools/dev/lares_open_cases.py  every ARM must turn its own check red -> LARES_OPEN ARMS PASS
      ownlast     lares.jsonc is not asked
      nofallback  a desktop where nothing opens a folder is left at that
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ARMS = {"ownlast": ("    return v if isinstance(v, list)", "    return None if isinstance(v, list)", "the file's own"),
        "nofallback": ("    if not folder_default():", "    if False:", "nothing opens folders")}


def run(arm=""):
    fails, n = [], 0
    W = tempfile.mkdtemp(prefix="lares-open.")
    try:
        for rel in ("tools/lib", "tools/shell/lares-open"):
            src, dst = os.path.join(ROOT, rel), os.path.join(W, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copytree(src, dst, ignore=shutil.ignore_patterns("__pycache__")) if os.path.isdir(src) else shutil.copy2(src, dst)
        if arm:
            p = os.path.join(W, "tools/lib/programs.py")
            s = open(p).read()
            assert s.count(ARMS[arm][0]) == 1, "the anchor is gone"
            open(p, "w").write(s.replace(ARMS[arm][0], ARMS[arm][1]))

        def go(progs, *args, conf=None, env=None, folder=""):
            """On a desktop with PROGS, each a stub that prints its argv: what `lares-open ARGS` started."""
            d = tempfile.mkdtemp(dir=W)
            os.makedirs(d + "/bin")
            for prog in list(progs) + ["xdg-mime", "xdg-open"]:
                body = 'echo "%s"' % folder if prog == "xdg-mime" else 'echo "%s $*"' % prog
                with open(d + "/bin/" + prog, "w") as f:
                    f.write("#!/bin/sh\n%s\n" % body)
                os.chmod(d + "/bin/" + prog, 0o755)
            os.symlink(sys.executable, d + "/bin/python3")
            os.makedirs(d + "/cfg/quickshell/config")
            if conf is not None:
                with open(d + "/cfg/quickshell/config/lares.jsonc", "w") as f:
                    f.write("// mine\n" + json.dumps(conf))
            r = subprocess.run([sys.executable, "-B", os.path.join(W, "tools/shell/lares-open")] + list(args), capture_output=True, text=True, timeout=20,
                               env=dict({"PATH": d + "/bin", "HOME": d, "XDG_CONFIG_HOME": d + "/cfg"}, **(env or {})))
            return (r.stdout.strip() or "rc %d %s" % (r.returncode, r.stderr.strip()))

        def check(name, got, want):
            nonlocal n
            n += 1
            if got != want:
                fails.append(name)
                print("FAIL %s  [%s] instead of [%s]" % (name, got[:200], want))
        t = ("terminal", "htop", "-d", "5")
        check("kitty alone", go(["kitty"], *t), "kitty -e htop -d 5")
        check("foot takes the command as it is", go(["foot"], *t), "foot htop -d 5")
        check("wezterm", go(["wezterm"], *t), "wezterm start -- htop -d 5")
        check("no command: a terminal", go(["alacritty"], "terminal"), "alacritty")
        check("$TERMINAL goes before what is installed", go(["kitty", "foot"], *t, env={"TERMINAL": "foot"}), "foot htop -d 5")
        check("a $TERMINAL that is not there is passed over", go(["kitty"], *t, env={"TERMINAL": "foot"}), "kitty -e htop -d 5")
        check("the desktop's own choice goes before both", go(["kitty", "foot", "xdg-terminal-exec"], *t, env={"TERMINAL": "foot"}), "xdg-terminal-exec htop -d 5")
        check("the file's own goes before all", go(["kitty", "xdg-terminal-exec"], *t, conf={"terminal": ["kitty", "--hold"]}), "kitty --hold htop -d 5")
        check("a value that is no command is passed over", go(["kitty"], *t, conf={"terminal": "foot"}), "kitty -e htop -d 5")
        check("no terminal at all is said", "no terminal was found" in go([], *t) and "said", "said")
        check("a folder: the system's", go(["kitty", "yazi"], "files", "/a b", folder="x.desktop"), "xdg-open /a b")
        check("a folder: the file's own", go(["kitty"], "files", "/m", conf={"files": ["kitty", "yazi", "{path}"]}, folder="x.desktop"), "kitty yazi /m")
        check("a folder: the file's own, no {path}", go(["kitty"], "files", "/m", conf={"files": ["kitty", "lf"]}), "kitty lf /m")
        check("nothing opens folders: one in the terminal", go(["foot", "ranger"], "files", "/m"), "foot ranger /m")
        check("nothing at all: still asked", go([], "files", "/m"), "xdg-open /m")
        check("which", go(["foot"], "which", folder="thunar.desktop"), "terminal: foot\nfiles: thunar.desktop")
    finally:
        shutil.rmtree(W, ignore_errors=True)
    return fails, n


if __name__ == "__main__":
    if os.environ.get("ARM") == "all":
        bad = 0
        for a, (_, _, needle) in ARMS.items():
            out, sys.stdout = sys.stdout, open(os.devnull, "w")
            f, _ = run(a)
            sys.stdout = out
            ok = any(needle in x for x in f)
            bad += not ok
            print("ARM %s: %s" % (a, "fails as it must" if ok else "DID NOT FAIL (%s)" % f))
        print("LARES_OPEN ARMS %s" % ("FAIL" if bad else "PASS"))
        sys.exit(1 if bad else 0)
    f, n = run(os.environ.get("ARM", ""))
    print("LARES_OPEN RESULT %s (%d of %d)" % ("FAIL" if f else "PASS", n - len(f), n))
    sys.exit(1 if f else 0)

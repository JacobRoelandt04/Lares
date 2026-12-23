#!/usr/bin/env python3
"""lares_config_migrate_cases.py -- `lares config migrate` (tools/shell/lares-config-migrate.py) in fake homes: shell.jsonc becomes lares.jsonc
and its "theme" theme.jsonc, every comment kept, the values the same as every reader reads them (tools/lib/jsonc.py), and every refusal.

    python3 tools/dev/lares_config_migrate_cases.py          LARES_MIGRATE RESULT PASS | FAIL
    ARM=<arm> ...                                           the tool's fault (LARES_MIGRATE_ARM) must FAIL its check
        dropcomments   the comments inside "theme" are lost              "every comment is kept"
        overwrite      a theme.jsonc made meanwhile is written over      "a theme.jsonc made while the plan was shown is not overwritten"
        noverify       a text the move cannot rewrite is written anyway  "a text the move cannot rewrite cleanly is refused"
    ARM=all runs them all (LARES_MIGRATE ARMS PASS | FAIL).

Nothing here touches the real home: every run has its own HOME / XDG_CONFIG_HOME / XDG_STATE_HOME under a temporary directory.
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
TOOL = os.path.join(ROOT, "tools", "shell", "lares-config-migrate.py")
LARES = os.path.join(ROOT, "tools", "shell", "lares")
sys.path.insert(0, os.path.join(ROOT, "tools", "lib"))
import jsonc  # noqa: E402

ARMS = {"dropcomments": "every comment is kept", "overwrite": "a theme.jsonc made while the plan was shown is not overwritten",
        "noverify": "a text the move cannot rewrite cleanly is refused"}
ARM = os.environ.get("ARM", "")
if ARM == "all":
    bad = []
    for a, needle in ARMS.items():
        r = subprocess.run([sys.executable, __file__], env=dict(os.environ, ARM=a), capture_output=True, text=True)
        bit = r.returncode != 0 and ("FAIL " + needle) in r.stdout
        print("ARM %s: %s" % (a, "fails as it must" if bit else "DID NOT BITE"))
        if not bit:
            bad.append(a)
            print(r.stdout[-1500:])
    print("LARES_MIGRATE ARMS " + ("FAIL (%s)" % ", ".join(bad) if bad else "PASS"))
    sys.exit(1 if bad else 0)

W = tempfile.mkdtemp(prefix="lares-migrate.")
fails, n = [], 0


def check(name, cond, detail=""):
    global n
    n += 1
    if cond:
        print("ok   " + name)
    else:
        fails.append(name)
        print("FAIL " + name + "  -- " + str(detail)[:600])


def home(files):
    """A fake home with config/<name> = text (a value None: a symlink to a file elsewhere)."""
    d = tempfile.mkdtemp(dir=W)
    conf = os.path.join(d, ".config", "quickshell", "config")
    os.makedirs(conf)
    for name, text in files.items():
        p = os.path.join(conf, name)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        if text is None:
            real = os.path.join(d, "dotfiles-shell.jsonc")
            open(real, "w").write('{ "theme": { "apply": "shell" } }\n')
            os.symlink(real, p)
        else:
            open(p, "w").write(text)
    return d, conf


def env_of(d):
    return {"PATH": "/usr/bin:/bin", "HOME": d, "XDG_CONFIG_HOME": os.path.join(d, ".config"), "XDG_STATE_HOME": os.path.join(d, ".local", "state"),
            "LARES_MIGRATE_ARM": ARM}


def run(d, answer="yes", args=(), via_lares=False, before_answer=None):
    cmd = ["bash", LARES, "config", "migrate"] if via_lares else [sys.executable, "-B", TOOL]
    p = subprocess.Popen(cmd + list(args), env=env_of(d), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    seen = ""
    if before_answer:                       # after the plan is shown: wait for the prompt (it has no newline), then act
        while "Type yes" not in seen:
            c = p.stdout.read(1)
            if not c:
                break
            seen += c
        before_answer()
    out, _ = p.communicate(answer + "\n", timeout=60)
    return p.returncode, seen + out


def snapshot(conf):
    out = {}
    for f in sorted(os.listdir(conf)):
        p = os.path.join(conf, f)
        out[f] = ("link", os.readlink(p)) if os.path.islink(p) else open(p).read()
    return out


def comments(text):
    return [l.strip() for l in text.splitlines() if l.strip().startswith("//")]


EXAMPLE_SHELL = None


def example_shell():
    """.examples/lares.jsonc with .examples/theme.jsonc put back as its "theme" object: a shell.jsonc as the user's looked before."""
    lares = open(os.path.join(ROOT, ".examples", "lares.jsonc")).read()
    theme = open(os.path.join(ROOT, ".examples", "theme.jsonc")).read()
    body = theme[theme.index("\n{\n") + 3:theme.rindex("}")]
    inner = "".join("    " + l + "\n" if l.strip() else "\n" for l in body.rstrip("\n").split("\n"))
    note = [l for l in lares.split("\n") if "THE THEME's settings" in l][0]
    i = lares.index(note)
    j = lares.index("\n", lares.index("\n", i) + 1) + 1          # the note and its second line
    return lares[:i] + '    // THE THEME BUTTON and the curtain.\n    "theme": {\n' + inner + "    },\n" + lares[j:]


try:
    # 1. the whole example, as a user's shell.jsonc
    src = example_shell()
    whole = jsonc.loads(src)
    check("the fixture: a shell.jsonc with a theme parses", isinstance(whole.get("theme"), dict) and "wallpapers" in whole["theme"], list(whole))
    d, conf = home({"shell.jsonc": src})
    before_main = jsonc.load(jsonc.main_path(os.path.dirname(conf)))
    before_theme = jsonc.theme_settings(os.path.dirname(conf))
    rc, out = run(d)
    after = snapshot(conf)
    check("it moves: lares.jsonc and theme.jsonc, no shell.jsonc", rc == 0 and sorted(after) == ["lares.jsonc", "theme.jsonc"], (rc, sorted(after), out[-400:]))
    if rc == 0 and "lares.jsonc" in after:
        lares_v, theme_v = jsonc.loads(after["lares.jsonc"]), jsonc.loads(after["theme.jsonc"])
        check("lares.jsonc holds every key but theme, unchanged", lares_v == {k: v for k, v in whole.items() if k != "theme"})
        check("theme.jsonc holds the theme, unchanged", theme_v == whole["theme"])
        check("every comment is kept", sorted(set(comments(src)) - set(comments(after["lares.jsonc"]) + comments(after["theme.jsonc"]))) == [],
              sorted(set(comments(src)) - set(comments(after["lares.jsonc"]) + comments(after["theme.jsonc"])))[:5])
        main2 = jsonc.load(jsonc.main_path(os.path.dirname(conf)))
        th2 = jsonc.theme_settings(os.path.dirname(conf))
        check("the readers read the same settings before and after (jsonc.main_path, theme_settings)",
              {k: v for k, v in main2.items() if k != "theme"} == {k: v for k, v in before_main.items() if k != "theme"} and th2[0] == before_theme[0]
              and th2[2] is False and before_theme[2] is True, (th2[1:], before_theme[1:]))
        backups = os.listdir(os.path.join(d, ".local", "state", "lares", "config-backup"))
        check("the old file is kept in the state dir", len(backups) == 1 and open(os.path.join(d, ".local", "state", "lares", "config-backup", backups[0])).read() == src, backups)
        rc2, out2 = run(d)
        check("a second run has nothing to do", rc2 == 0 and "nothing to do" in out2 and snapshot(conf) == after, (rc2, out2[-300:]))

    # 2. through `lares config migrate` (the dispatch), a small file with the theme as its LAST member (no comma after it)
    small = '// mine\n{\n    "scale": { "global": 1.5 },\n    // the look\n    "theme": {\n        // my curtain\n        "curtain": true\n    }\n}\n'
    d, conf = home({"shell.jsonc": small})
    rc, out = run(d, via_lares=True)
    after = snapshot(conf)
    ok = rc == 0 and sorted(after) == ["lares.jsonc", "theme.jsonc"]
    check("`lares config migrate`, the theme the last member", ok and jsonc.loads(after["lares.jsonc"]) == {"scale": {"global": 1.5}}
          and jsonc.loads(after["theme.jsonc"]) == {"curtain": True} and "// my curtain" in after["theme.jsonc"] and "// the look" in after["theme.jsonc"]
          and after["lares.jsonc"].startswith("// mine"), (rc, after, out[-400:]))

    # 3. no, and --dry-run: nothing written
    d, conf = home({"shell.jsonc": small})
    before = snapshot(conf)
    rc, out = run(d, answer="no")
    check("an answer that is not yes writes nothing", rc == 1 and snapshot(conf) == before and "nothing was written" in out, (rc, out[-200:]))
    rc, out = run(d, answer="", args=["--dry-run"])
    check("--dry-run writes nothing and shows the diff", rc == 0 and snapshot(conf) == before and "+++" in out and "theme.jsonc" in out, (rc, out[-200:]))

    # 4. the refusals: nothing written, the reason said
    for name, files, needle in (
            ("lares.jsonc and shell.jsonc both", {"shell.jsonc": small, "lares.jsonc": '{ "font": "Inter" }\n'}, "both exist"),
            ("a theme.jsonc and a theme in the shell's own file", {"shell.jsonc": small, "theme.jsonc": '{ "curtain": false }\n'}, "by hand"),
            ("a link", {"shell.jsonc": None}, "is a link"),
            ("a file that does not parse", {"shell.jsonc": '{ "scale": { "global": 1.5 }, \n'}, "does not parse"),
            ("a theme that is not an object", {"shell.jsonc": '{ "theme": "dark" }\n'}, "not an object")):
        d, conf = home(files)
        before = snapshot(conf)
        rc, out = run(d)
        check("refused: " + name, rc == 1 and needle in out and snapshot(conf) == before, (rc, out[-300:]))

    # 5. a text the move cannot rewrite cleanly (a comma after a block comment) is refused, never written broken
    odd = '{\n    "theme": { "curtain": true } /* why */ ,\n    "font": "Inter"\n}\n'
    d, conf = home({"shell.jsonc": odd})
    before = snapshot(conf)
    rc, out = run(d)
    now = snapshot(conf)
    try:
        readable = all(isinstance(jsonc.loads(t), dict) for t in now.values() if isinstance(t, str))
    except ValueError:
        readable = False
    check(ARMS["noverify"], (rc == 1 and now == before) or (rc == 0 and readable), (rc, now, out[-300:]))

    # 6. a theme.jsonc made while the plan was shown is not overwritten
    d, conf = home({"shell.jsonc": small})
    made = '{ "apply": "themectl" }\n'
    rc, out = run(d, before_answer=lambda: open(os.path.join(conf, "theme.jsonc"), "w").write(made))
    check(ARMS["overwrite"], "Type yes" in out and open(os.path.join(conf, "theme.jsonc")).read() == made and os.path.exists(os.path.join(conf, "shell.jsonc"))
          and not os.path.exists(os.path.join(conf, "lares.jsonc")), (rc, out[-300:]))

    # 7. a file with no theme: renamed only; a lares.jsonc with a theme: the theme moves, lares.jsonc rewritten in place
    d, conf = home({"shell.jsonc": '// x\n{ "font": "Inter" }\n'})
    rc, out = run(d)
    check("no theme: renamed only", rc == 0 and snapshot(conf) == {"lares.jsonc": '// x\n{ "font": "Inter" }\n'}, (rc, snapshot(conf), out[-200:]))
    d, conf = home({"lares.jsonc": small})
    rc, out = run(d)
    after = snapshot(conf)
    check("a lares.jsonc with a theme: the theme moves out", rc == 0 and sorted(after) == ["lares.jsonc", "theme.jsonc"]
          and jsonc.loads(after["lares.jsonc"]) == {"scale": {"global": 1.5}}, (rc, after, out[-200:]))
    d, conf = home({})
    rc, out = run(d)
    check("no file at all: nothing to do", rc == 0 and "nothing to do" in out and snapshot(conf) == {}, (rc, out))
finally:
    shutil.rmtree(W, ignore_errors=True)

print("LARES_MIGRATE RESULT " + ("PASS (%d of %d)" % (n, n) if not fails else "FAIL (%d of %d: %s)" % (len(fails), n, ", ".join(fails))))
sys.exit(1 if fails else 0)

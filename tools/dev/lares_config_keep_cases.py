#!/usr/bin/env python3
"""lares_config_keep_cases.py -- `lares config keep` (tools/shell/lares-config-keep.py) on made-up schemas and configs in fake homes: which changed
defaults are asked about, where a line goes in a file, what an answer does, and what a deploy leaves on record.

    python3 tools/dev/lares_config_keep_cases.py             LARES_KEEP RESULT PASS | FAIL
    ARM=<arm> ...                                           the tool's fault (LARES_KEEP_ARM) must FAIL its check
        ignoreset      a key you set is asked about all the same         "a key you set is not asked about"
        noverify       a text that does not parse is written             "every shape of file: the line is in, the rest is as it was"
        forget         an answer is not remembered                       "after an answer nothing waits"
    ARM=all runs them all (LARES_KEEP ARMS PASS | FAIL).
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
TOOL = os.path.join(ROOT, "tools", "shell", "lares-config-keep.py")
sys.path.insert(0, os.path.join(ROOT, "tools", "lib"))
import jsonc  # noqa: E402

ARMS = {"ignoreset": "a key you set is not asked about", "noverify": "every shape of file: the line is in, the rest is as it was",
        "forget": "after an answer nothing waits"}
ARM = os.environ.get("ARM", "")
if ARM == "all":
    bad = []
    for a, needle in ARMS.items():
        r = subprocess.run([sys.executable, "-B", __file__], env=dict(os.environ, ARM=a), capture_output=True, text=True)
        bit = r.returncode != 0 and ("FAIL " + needle) in r.stdout
        print("ARM %s: %s" % (a, "fails as it must" if bit else "DID NOT BITE"))
        if not bit:
            bad.append(a)
            print(r.stdout[-1500:])
    print("LARES_KEEP ARMS " + ("FAIL (%s)" % ", ".join(bad) if bad else "PASS"))
    sys.exit(1 if bad else 0)

W = tempfile.mkdtemp(prefix="lares-keep.")
fails, n = [], 0


def check(name, cond, detail=""):
    global n
    n += 1
    if cond:
        print("ok   " + name)
    else:
        fails.append(name)
        print("FAIL " + name + "  -- " + str(detail)[:900])


def obj(**props):
    return {"type": "object", "additionalProperties": False, "properties": props}


def num(d):
    return {"type": "number", "minimum": 0, "maximum": 10, "default": d, "x-wants": "a number 0 .. 10"}


def text(d):
    return {"type": "string", "default": d, "x-wants": "a text"}


def lares(glob, face="A", sil=1.35, extra=None):
    pop = {"type": "object", "additionalProperties": num(1), "default": {"silicon": sil, "llm": 1.1}}
    return obj(font=text(face), scale=obj(**{"global": num(glob), "popups": pop}), theme=obj(apply=text("shell")), **(extra or {}))


OLD = {"lares": lares(1.25), "theme": obj(apply=text("shell")), "weather": obj(place=text("Here"), days=num(5)), "gone": obj(a=num(1))}
NEW = {"lares": lares(2), "theme": obj(apply=text("shell")), "weather": obj(place=text("Here"), days=num(5), fresh=num(3))}


def world(old, new, files, deployed=True):
    d = tempfile.mkdtemp(dir=W)
    conf = os.path.join(d, ".config", "quickshell", "config")
    os.makedirs(conf)
    for name, t in files.items():
        with open(os.path.join(conf, name), "w", encoding="utf-8") as f:
            f.write(t)
    for which, s in (("had", old), ("new", new)):
        if which == "had" and not deployed:
            continue
        os.makedirs(os.path.join(d, which))
        for name, schema in s.items():
            with open(os.path.join(d, which, name + ".schema.json"), "w", encoding="utf-8") as f:
                json.dump(schema, f)
    return d, conf


def run(d, *args, answer=""):
    r = subprocess.run([sys.executable, "-B", TOOL, "--new", os.path.join(d, "new"), "--deployed", os.path.join(d, "had"), "--state", os.path.join(d, "state")] + list(args),
                       env={"PATH": "/usr/bin:/bin", "HOME": d, "LARES_KEEP_ARM": ARM}, input=answer + "\n", capture_output=True, text=True, timeout=60)
    return r.returncode, r.stdout + r.stderr


def read(conf, name):
    with open(os.path.join(conf, name), encoding="utf-8") as f:
        return f.read()


def holds(conf, name):
    """The parsed file, or the words why not (a fault's text need not parse)."""
    try:
        return jsonc.loads(read(conf, name))
    except (OSError, ValueError) as e:
        return str(e)


def tree(conf):
    return {f: read(conf, f) for f in sorted(os.listdir(conf))}


# ---- what is asked about ------------------------------------------------------------------------------------------------------------
d, c = world(OLD, NEW, {"lares.jsonc": '{\n    "font": "B"\n}\n'})
rc, out = run(d, "--dry-run")
check("a changed default is shown with both values", rc == 0 and "scale.global: you have 1.25, the new default is 2" in out and '+        "global"' not in out, out)
check("a new key, a file that is gone and an equal default are not asked about", "fresh" not in out and "gone" not in out and "days" not in out and " 2  " not in out, out)
check("--dry-run writes nothing", tree(c) == {"lares.jsonc": '{\n    "font": "B"\n}\n'} and not os.path.exists(os.path.join(d, "state")), out)

d, c = world(OLD, NEW, {"lares.jsonc": '{ "scale": { "global": 3 } }\n'})
rc, out = run(d, answer="yes")
check("a key you set is not asked about", rc == 0 and "nothing to keep" in out and read(c, "lares.jsonc") == '{ "scale": { "global": 3 } }\n', out)

d, c = world(OLD, dict(NEW, lares=lares(1.25, sil=1.5)), {"lares.jsonc": '{ "scale": { "popups": { "llm": 1.2 } } }\n'})
rc, out = run(d, answer="yes")
check("a map's default is kept entry by entry", rc == 0 and holds(c, "lares.jsonc") == {"scale": {"popups": {"llm": 1.2, "silicon": 1.35}}}, out)

d, c = world(dict(OLD, lares=lares(1.25, face="A")), dict(NEW, lares=obj(font={"enum": ["B", "C"], "default": "B", "x-wants": "B or C"}, scale=lares(1.25)["properties"]["scale"])), {})
rc, out = run(d, answer="yes")
check("a value that is not taken any more is said, not written", rc == 0 and "is not taken any more" in out and tree(c) == {}, out)

d, c = world(OLD, dict(NEW, lares=lares(1.25), theme=obj(apply=text("themectl"))), {"lares.jsonc": '{\n    "theme": {\n        "mode": "x"\n    }\n}\n'})
rc, out = run(d, answer="yes")
check("the theme's line goes where the theme's settings stand", rc == 0 and holds(c, "lares.jsonc") == {"theme": {"mode": "x", "apply": "shell"}} and len(tree(c)) == 1, out)

sw = {"type": "boolean", "x-wants": "true or false"}
before = {"type": "object", "additionalProperties": False, "properties": {"kitty": sw, "btop": sw}, "default": {}}
after = {"type": "object", "additionalProperties": sw, "properties": {"kitty": sw, "btop": sw}, "default": {}, "x-unset": False}
d, c = world(dict(OLD, theme=obj(targets=before)), dict(OLD, theme=obj(targets=after)), {"theme.jsonc": '{\n    "targets": { "btop": false }\n}\n'})
rc, out = run(d, answer="yes")
check("what an unwritten entry of a map meant is kept, entry by entry", rc == 0 and holds(c, "theme.jsonc") == {"targets": {"btop": False, "kitty": True}}, out)

d, c = world(OLD, NEW, {"lares.jsonc": '{ "font": }\n'})
rc, out = run(d, answer="yes")
check("a file that does not parse is left alone and named", rc == 1 and "cannot be read" in out and not os.path.exists(os.path.join(d, "state")) and read(c, "lares.jsonc") == '{ "font": }\n', out)

# ---- where the line goes ------------------------------------------------------------------------------------------------------------
SHAPES = {
    "no file": None,
    "empty": "",
    "only a comment": "// nothing yet\n",
    "empty object": "{}\n",
    "empty object, a comment": "{\n    // nothing yet\n}\n",
    "one line": '{ "font": "B" }\n',
    "a comment after the last value": '// mine\n{\n    "font": "B" // the face\n}\n',
    "a commented key at the end": '{\n  "font": "B"\n  // "scale": { "global": 1 },\n}\n',
    "the object is there": '{\n    "scale": {\n        "bar": 1 /* thin */\n    },\n    "font": "B, {not} // this"\n}\n',
    "the object is there, on one line": '{\n    "scale": { "bar": 1 },\n    "font": "\\"}"\n}\n',
    "the object is there, empty": '{\n    "scale": {},\n    "font": "B"\n}\n',
    "lists": '{\n    "zones": [ { "a": [1, 2] }, [] ],\n    "x": [\n        { "scale": 1 }\n    ]\n}\n',
    "no line end": '{\n    "font": "B"\n}',
}
wrong = []
for name, t in SHAPES.items():
    d, c = world(OLD, NEW, {} if t is None else {"lares.jsonc": t})
    rc, out = run(d, answer="yes")
    got = read(c, "lares.jsonc") if os.path.exists(os.path.join(c, "lares.jsonc")) else ""
    want = jsonc.loads(t) if jsonc.strip(t or "").strip() else {}
    want.setdefault("scale", {})["global"] = 1.25
    try:
        same = jsonc.loads(got) == want
    except ValueError:
        same = False
    kept = [w for w in (t or "").replace(",", "").split() if w not in got.replace(",", "").split()]
    if rc != 0 or not same or (kept and name not in ("empty object", "the object is there, empty")):
        wrong.append((name, rc, kept, got, out[-300:]))
check("every shape of file: the line is in, the rest is as it was", not wrong, wrong)
d, c = world(OLD, NEW, {"lares.jsonc": SHAPES["the object is there"]})
run(d, answer="yes")
check("the line stands in its object, with the indent of its neighbours",
      '        "bar": 1, /* thin */\n        // kept: the default is 2 since ' in read(c, "lares.jsonc") and '\n        "global": 1.25\n    },\n' in read(c, "lares.jsonc"), read(c, "lares.jsonc"))

# ---- the answer -----------------------------------------------------------------------------------------------------------------------
two = dict(NEW, lares=lares(2, face="Z"))
d, c = world(OLD, two, {"lares.jsonc": "{\n}\n"})
os.chmod(os.path.join(c, "lares.jsonc"), 0o600)
rc, out = run(d, answer="2")
check("a number writes only that line", rc == 0 and holds(c, "lares.jsonc") == {"scale": {"global": 1.25}}, out + read(c, "lares.jsonc"))
check("the file keeps its mode and a copy of the old one is kept", os.stat(os.path.join(c, "lares.jsonc")).st_mode & 0o777 == 0o600
      and len(os.listdir(os.path.join(d, ".local/state/lares/config-backup"))) == 1, out)
rc, out = run(d, answer="yes")
check("after an answer nothing waits", rc == 0 and "nothing to keep" in out and holds(c, "lares.jsonc") == {"scale": {"global": 1.25}}, out)
d, c = world(OLD, two, {})
for answer in ("", "3", "maybe"):
    rc, out = run(d, answer=answer)
    if rc != 1 or tree(c) or os.path.exists(os.path.join(d, "state")):
        break
check("no answer, a wrong number, another word: nothing is written and it is asked again", rc == 1 and not tree(c), out)
rc, out = run(d, answer="no")
rc2, out2 = run(d)
check("no: the new defaults are yours, for good", rc == 0 and not tree(c) and "nothing to keep" in out2, out + out2)
d, c = world(OLD, NEW, {})
real = os.path.join(d, "dotfiles.jsonc")
with open(real, "w", encoding="utf-8") as f:
    f.write("{}\n")
os.symlink(real, os.path.join(c, "lares.jsonc"))
run(d, answer="yes")
with open(real, encoding="utf-8") as f:
    check("a link stays a link: the file it points at gets the line", os.path.islink(os.path.join(c, "lares.jsonc")) and "1.25" in f.read())

# ---- a deploy --------------------------------------------------------------------------------------------------------------------------
d, c = world(OLD, NEW, {})
rc, out = run(d, "--settle")
check("a deploy says in one line that a default waits", rc == 0 and out.count("\n") == 1 and "1 changed default your config says nothing about" in out, out)
shutil.rmtree(os.path.join(d, "had"))
shutil.copytree(os.path.join(d, "new"), os.path.join(d, "had"))
rc, out = run(d, answer="yes")
check("after that deploy the old value can still be kept", rc == 0 and holds(c, "lares.jsonc") == {"scale": {"global": 1.25}}, out)
rc, out = run(d, "--settle")
check("and the next deploy says nothing", rc == 0 and out == "", out)
d, c = world(OLD, NEW, {}, deployed=False)
rc, out = run(d, "--settle")
check("the first deploy of a machine asks nothing and starts the record", rc == 0 and out == "" and os.path.isdir(os.path.join(d, "state")), out)

shutil.rmtree(W, ignore_errors=True)
print("LARES_KEEP RESULT %s (%d checks%s)" % ("FAIL" if fails else "PASS", n, ", failed: " + "; ".join(fails) if fails else ""))
sys.exit(1 if fails else 0)

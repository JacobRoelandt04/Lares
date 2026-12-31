#!/usr/bin/env python3
"""phone_decor_cases.py -- tools/bridge/phone_decor.py, the painter of a drawn phone's pictures, over its own protocol and in private folders.

    python3 -B tools/dev/phone_decor_cases.py       last line: PHONE-DECOR RESULT PASS|FAIL
    ARM=<name> ...    a fault in a copy of the tool; the named case must go red (`ARM <name>: red as it should`). ARM=all: each of them
      nohash   the pictures' name does not hold the table            -> "another table, other pictures"
      nostop   an older bake of the same design goes on to its end   -> "a newer request stops the one before it"
      lingers  the end of the input waits for what is being painted  -> "the end of the input stops what is being painted"
      orphan   the child does not notice that its parent is gone     -> "a painter that is killed leaves nobody painting"
      latin    of a name only its Latin letters count                -> "two names in another script are two phones"
      colour   `plain` ignores what a design's bump is made of       -> "the pictures are painted from the design's words"
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
KINDS = ("albedo", "relief", "grain", "surface", "film", "frame", "frameRelief")
ARMS = {
    "nohash": ("phone_decor.py", "    h.update(json.dumps(sk, sort_keys=True).encode())\n", "", "another table, other pictures"),
    "nostop": ("phone_decor.py", "            self.stop(key)\n        if done", "            self.jobs[key + str(time_ns())] = self.jobs.pop(key)\n        if done", "a newer request stops the one before it"),
    "lingers": ("phone_decor.py", "        while open_:  ", "        while open_ or baker.jobs:  ", "the end of the input stops what is being painted"),
    "orphan": ("phone_decor.py", "ctypes.CDLL(None).prctl(1, int(signal.SIGTERM))", "pass", "a painter that is killed leaves nobody painting"),
    "latin": ("phone_decor.py", 'return "".join(names.words(name))[:40]', 'return re.sub(r"[^a-z0-9]", "", name.lower())[:40]', "two names in another script are two phones"),
    "colour": ("make_decor.py", '    P = B.get("bump") or ', '    P = ', "the pictures are painted from the design's words"),
}
TABLES = """
const D = new Function(require("fs").readFileSync("modules/bridge/body/PhoneDesign.js", "utf8").replace(/^\\.(pragma|import).*$/mg, "") + "; return { FIELDS, table };")();
const G = new Function(require("fs").readFileSync("modules/bridge/body/BodyGeometry.js", "utf8").replace(/^\\.pragma.*$/m, "") + "; return SKINS;")();
const C = require("./tools/dev/config_node.js").Check, t = o => D.table(C.read(D.FIELDS, o).settings);
const plain = t({}), g = G.generic;
plain.frame = g.frame; plain.backBase = g.backBase; plain.back.bump.rgb = g.backBase.map(v => v * 0.8);
console.log(JSON.stringify({ plain, bar: t({ layout: "bar", lenses: 3, bumpLook: "black" }), nolamp: t({ lamp: false, layout: "lenses", finish: "metal" }), wide: t({ width: 80 }) }));
"""


class Tool:
    def __init__(self, tool, cache, run, python=("python3", "-B")):
        env = dict(os.environ, XDG_RUNTIME_DIR=run)
        self.p = subprocess.Popen([*python, tool, "--cache", cache], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env)
        self.id = 0

    def ask(self, name, sk, rough):
        self.id += 1
        self.p.stdin.write(json.dumps({"name": name, "id": self.id, "sk": sk, "rough": rough}) + "\n")
        self.p.stdin.flush()
        return self.id

    def hear(self):
        return json.loads(self.p.stdout.readline() or "{}")

    def end(self):
        self.p.stdin.close()
        rest = self.p.stdout.read()
        self.p.wait(60)
        return rest


def cmdline(pid):
    try:
        return open("/proc/%s/cmdline" % pid, "rb").read()
    except OSError:
        return b""


def run(arm):
    out = []

    def check(name, ok, why=""):
        out.append((name, bool(ok), why))
    top = tempfile.mkdtemp(prefix="phone-decor-cases-")
    try:
        os.makedirs(top + "/tools/bridge")
        os.symlink(ROOT + "/tools/lib", top + "/tools/lib")
        for f in ("phone_decor.py", "make_decor.py"):
            text = open(os.path.join(ROOT, "tools/bridge", f), encoding="utf-8").read()
            if arm and ARMS[arm][0] == f:
                if text.count(ARMS[arm][1]) != 1:
                    return [("the anchor of ARM " + arm, False, "it is gone")]
                text = text.replace(ARMS[arm][1], ARMS[arm][2])
                if arm == "nostop":
                    text = text.replace("import tempfile\n", "import tempfile\nfrom time import time_ns\n", 1)
            open(top + "/tools/bridge/" + f, "w", encoding="utf-8").write(text)
        tool, cache, rt = top + "/tools/bridge/phone_decor.py", top + "/cache", top + "/run"
        os.makedirs(rt + "/lares-phone-999999999-x")                 # what a killed one left
        sk = json.loads(subprocess.check_output(["node", "-e", TABLES], cwd=ROOT, text=True))
        t = Tool(tool, cache, rt)

        def files(base):
            return [base + "_%s.png" % k for k in KINDS]
        i = t.ask("Mine", sk["bar"], True)
        a = t.hear()
        check("a rough set is answered with seven pictures", a.get("id") == i and a.get("rough") is True and all(map(os.path.exists, files(a["base"]))), str(a))
        bump = np.asarray(Image.open(files(a["base"])[0]))[int((154 / 2 - 64.5) * 6), 6 * 6].tolist()
        check("the pictures are painted from the design's words", max(bump) < 14, "the black bar is %s" % bump)
        check("what a killed one left is taken away", os.listdir(rt) == [os.path.basename(os.path.dirname(a["base"]))], str(os.listdir(rt)))
        t.ask("Mine", sk["nolamp"], True)
        check("a phone without a lamp and without a bump is painted", "base" in t.hear())
        t.p.stdin.write("".join(json.dumps({"name": n, "id": n, "sk": sk["bar"], "rough": True}) + "\n" for n in ("Телефон", "Планшет", "Last")))
        t.p.stdin.flush()
        got = [t.hear().get("id")]
        while got[-1] not in ("Last", None):
            got.append(t.hear().get("id"))
        check("two names in another script are two phones", got == ["Телефон", "Планшет", "Last"], str(got))
        t.p.stdin.write("this is no request\n[1]\n")
        t.p.stdin.flush()
        check("a line that is no request is said and the next one is answered", "error" in t.hear() and "error" in t.hear())
        # two designs at once, and one of them asked again before it is done
        t.ask("Mine", sk["bar"], False)
        time.sleep(1.2)
        last = t.ask("Mine", sk["wide"], False)
        plain = t.ask("The plain one", sk["plain"], False)
        t0 = time.time()
        t.ask("Mine", sk["bar"], True)
        a = t.hear()
        check("a rough set does not wait for the fine ones", a.get("rough") is True and time.time() - t0 < 3, "%.1f s %s" % (time.time() - t0, a))
        got = {}
        for _ in range(2):
            a = t.hear()
            got[a.get("id")] = a.get("base", "")
        check("a newer request stops the one before it", set(got) == {last, plain} and len([f for f in os.listdir(cache) if f.startswith("mine-")]) == 7, "%s %s" % (sorted(got), sorted(os.listdir(cache))))
        rest = t.end()
        check("nothing else is said, and its rough folder goes with it", rest == "" and os.listdir(rt) == [], "%r %s" % (rest, os.listdir(rt)))
        if plain in got:
            same = [k for k, f in zip(KINDS, files(got[plain]))
                    if np.array_equal(np.asarray(Image.open(f)), np.asarray(Image.open(os.path.join(ROOT, "modules/bridge/assets/generic_%s.png" % k)).convert("RGB")))]
            check("the default design's fine pictures are the plain phone's own", len(same) == 7, "the same: %s" % same)
        # painted before: answered by a Python that has no numpy
        t = Tool(tool, cache, rt, ("python3", "-S", "-B"))
        t.ask("Mine", sk["wide"], False)
        a = t.hear()
        check("a set in the cache is answered without numpy", a.get("base") == got.get(last), str(a))
        t.ask("Mine", sk["bar"], False)
        a = t.hear()
        check("another table, other pictures", "base" not in a, str(a))
        check("and what is missing is named", a.get("need") == ["numpy", "scipy", "pillow"], str(a))
        t.end()
        # it goes when the one who asked goes: closed politely, or killed (as Quickshell does)
        def painting():
            return [p for p in os.listdir("/proc") if p.isdigit() and (cache + "2").encode() in cmdline(p)]
        for how, name in ((Tool.end, "the end of the input stops what is being painted"), (lambda t: (t.p.kill(), t.p.wait()), "a painter that is killed leaves nobody painting")):
            t = Tool(tool, cache + "2", rt)
            t.ask("Late", sk["bar"], False)
            until = time.time() + 5
            while len(painting()) < 2 and time.time() < until:
                time.sleep(0.02)
            two, t0 = len(painting()), time.time()
            how(t)
            while painting() and time.time() < t0 + 1:
                time.sleep(0.02)
            left = painting()
            check(name, two == 2 and not left and time.time() - t0 < 1.5, "%d were painting, %.1f s later: %s" % (two, time.time() - t0, left))
            for p in left:
                os.kill(int(p), 15)
        # the newest three sets of a design stay
        subprocess.run(["python3", "-B", "-c", """
import os, sys
sys.path.insert(0, sys.argv[1]); import phone_decor as p
d = sys.argv[2]; os.makedirs(d)
for i in range(5):
    for k in ("albedo", "frameRelief"):
        f = "%s/mine-%x_%s.png" % (d, 10 + i, k); open(f, "w").close(); os.utime(f, (i, i))
open(d + "/mineral-a_albedo.png", "w").close()
p.forget(d, "mine", 3)
""", top + "/tools/bridge", top + "/sets"], check=True)
        left = sorted({f.split("_")[0] for f in os.listdir(top + "/sets")})
        check("the newest sets of a design are kept, and another's", left == ["mine-c", "mine-d", "mine-e", "mineral-a"], str(left))
    finally:
        shutil.rmtree(top, ignore_errors=True)
    return out


def arm_all(names):
    with_ = [(n, subprocess.Popen([sys.executable, "-B", os.path.abspath(__file__)], env=dict(os.environ, ARM=n), stdout=subprocess.PIPE, text=True)) for n in names]
    bad = 0
    for n, p in with_:
        text = p.communicate()[0]
        print(text.strip().split("\n")[-1])
        bad += p.returncode != 0
    print("PHONE-DECOR ARMS RESULT %s" % ("FAIL" if bad else "PASS"))
    return bad


def main():
    arm = os.environ.get("ARM", "")
    if arm == "all":
        return 1 if arm_all(ARMS) else 0
    out = run(arm)
    if arm:
        red = [n for n, ok, _ in out if not ok]
        ok = ARMS[arm][3] in red
        print("ARM %s: %s (%s)" % (arm, "red as it should" if ok else "NOT caught", "; ".join(red) or "nothing red"))
        return 0 if ok else 1
    for name, ok, why in out:
        print("%s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok or not why else "\n        " + why))
    bad = sum(not ok for _, ok, _ in out)
    print("PHONE-DECOR RESULT %s" % ("FAIL (%d)" % bad if bad else "PASS"))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

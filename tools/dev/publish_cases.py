#!/usr/bin/env python3
"""publish_cases.py -- `lares publish` (tools/publish/lares-publish) builds the public copy it promises, and nothing else.

    python3 -B tools/dev/publish_cases.py             PUBLISH_CASES RESULT PASS | FAIL
    ARM=<arm> python3 -B tools/dev/publish_cases.py   the tool is weakened (PUBLISH_ARM): the aimed case goes red
    ARM=all ...                                       each arm in its own run: PUBLISH_CASES ARMS RESULT PASS when each bites
        keepall   nothing is left out of the export      -> case "first"
        localtz   the commit carries the local zone      -> case "utc" (the run pins TZ=Europe/Brussels)
        noremote  a clone does not look at what is online -> case "clone"
        nostart   the shell is not started                -> case "nostart"

A throwaway repository with a private folder, an invented private list and identity; nothing of the real repository is used
but the tool itself and its leak check; its shell is a stand-in that says whether it starts.
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
TOOL = os.path.join(ROOT, "tools", "publish", "lares-publish")
ARM = os.environ.get("ARM", "")
AIM = {"keepall": "first", "localtz": "utc", "noremote": "clone", "nostart": "nostart"}

if ARM == "all":
    missed = []
    for a, case in AIM.items():
        r = subprocess.run([sys.executable, "-B", os.path.abspath(__file__)], env=dict(os.environ, ARM=a), capture_output=True, text=True)
        bit = r.returncode != 0 and ("PUBLISH_CASES FAIL %s:" % case) in r.stdout
        print("PUBLISH_CASES ARM %-8s %s" % (a, "failed as it must" if bit else "DID NOT FAIL"))
        if not bit:
            missed.append(a)
    print("PUBLISH_CASES ARMS RESULT " + ("PASS" if not missed else "FAIL (%s did not bite)" % ", ".join(missed)))
    sys.exit(1 if missed else 0)

WORK = tempfile.mkdtemp(prefix="publish-cases-")
REPO = os.path.join(WORK, "repo")
LIST = os.path.join(WORK, "privacy.jsonc")
NOID = os.path.join(WORK, "noid.jsonc")
with open(LIST, "w") as f:
    f.write('{ "replace": { "Zorblax-Home": "HomeNet" }, "forbid": [], "publish": { "name": "Some One", "email": "1+someone@users.noreply.github.com" } }\n')
with open(NOID, "w") as f:
    f.write('{ "replace": { "Zorblax-Home": "HomeNet" } }\n')
results = []
STARTS = "echo 'does the shell start'; echo '  starts       %s'; exit 1\n"         # (1: something could still be set)


def git(*a, env=None):
    return subprocess.run(["git", "-C", REPO] + list(a), capture_output=True, text=True, env=env).stdout.strip()


def put(path, body):
    full = os.path.join(REPO, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(body)


def commit(msg):
    git("add", "-A")
    git("-c", "user.name=Dev", "-c", "user.email=dev@example.com", "commit", "-q", "-m", msg)


def tool(*a, lst=LIST, path=""):
    env = dict(os.environ, LARES_PRIVACY_FILE=lst, LARES_QUICKSHELL="true", PATH=path + os.environ["PATH"])
    env.pop("PUBLISH_ARM", None)
    if ARM:
        env["PUBLISH_ARM"] = ARM
    if ARM == "localtz":
        env["TZ"] = "Europe/Brussels"
    r = subprocess.run([sys.executable, "-B", TOOL] + list(a) + ["--repo", REPO], capture_output=True, text=True, env=env)
    return r.returncode, r.stdout + r.stderr


def expect(name, ok, out=""):
    results.append(ok)
    print("PUBLISH_CASES %s %s%s" % ("ok  " if ok else "FAIL", name, "" if ok else ":\n" + "\n".join("    " + l for l in out.splitlines()[-8:])))


try:
    os.makedirs(REPO)
    git("init", "-q", "-b", "main")
    put("README.md", "A shell.\n")
    put("src/a.qml", "Item {}\n")
    put("private/notes.md", "the Zorblax-Home network\n")          # private: must never reach `public`
    put("tools/publish/exclude.txt", "private/\n")
    put("tools/shell/lares", STARTS % "yes, in 1.0 s. Loaded unseen: this folder")
    commit("one")
    secret_blob = git("rev-parse", "HEAD:private/notes.md")
    put("src/staged.qml", "Item { }\n")
    git("add", "src/staged.qml")                                   # someone's staged change: the export must not touch the index
    index_before = git("diff", "--cached", "--name-only")

    code, out = tool("check")
    expect("check", code == 0 and "the leak check passed" in out, out)
    code, out = tool("build", lst=NOID)
    expect("noidentity", code != 0 and "no `publish` name" in out and not git("rev-parse", "--verify", "-q", "refs/heads/public"), out)

    code, out = tool("build")
    pub = git("rev-parse", "--verify", "-q", "refs/heads/public")
    files = git("ls-tree", "-r", "--name-only", "public").splitlines() if pub else []
    expect("first", code == 0 and pub != "" and "private/notes.md" not in files and "src/a.qml" in files
           and git("rev-list", "--count", "public") == "1", out)
    objs = git("rev-list", "--objects", "public") if pub else ""
    expect("unreachable", pub != "" and secret_blob not in objs, "the private blob is reachable from public" if pub else out)
    who = git("log", "-1", "--format=%an <%ae>|%cn <%ce>", "public") if pub else ""
    expect("identity", who == "Some One <1+someone@users.noreply.github.com>|Some One <1+someone@users.noreply.github.com>", who)
    dates = git("log", "-1", "--format=%ai|%ci", "public") if pub else ""
    expect("utc", dates.count("+0000") == 2, dates)
    expect("index", git("diff", "--cached", "--name-only") == index_before, git("status", "--short"))

    code, out = tool("build")
    expect("nothingnew", code == 0 and "nothing new" in out and git("rev-parse", "public") == pub, out)

    git("reset", "-q")
    put("src/b.qml", "Item { id: b }\n")
    commit("two")
    code, out = tool("build")
    pub2 = git("rev-parse", "public")
    expect("second", code == 0 and pub2 != pub and git("rev-parse", "public^") == pub and "src/b.qml" in git("ls-tree", "-r", "--name-only", "public"), out)

    # a fresh clone has no `public` branch, only what `git fetch public` brought: the next export stands on that one
    git("update-ref", "refs/remotes/public/main", pub2)
    git("update-ref", "-d", "refs/heads/public")
    put("src/c.qml", "Item { id: c }\n")
    commit("clone")
    code, out = tool("build")
    expect("clone", code == 0 and git("rev-parse", "public^") == pub2, out)
    pub2 = git("rev-parse", "public")

    for name, body in (("nostart", STARTS % "no: modules/a.qml: No such file"), ("complains", STARTS % "yes, in 1.0 s, and it complains"), ("notool", None)):
        if body is None:
            git("rm", "-q", "tools/shell/lares")
        else:
            put("tools/shell/lares", body)
        commit(name)
        code, out = tool("build")
        code2, out2 = tool("check")
        expect(name, (code, code2) == (1, 1) and "does NOT start" in out and "may be published" not in out2 and git("rev-parse", "public") == pub2, out + out2)

    # the check is killed half-way (here by its own exiftool): nothing is built, and it is not called a leak
    put("src/a.png", "x\n")
    commit("broke")
    stub = os.path.join(WORK, "stub")
    os.makedirs(stub)
    with open(os.path.join(stub, "exiftool"), "w") as f:
        f.write("#!/usr/bin/env bash\nkill -9 $PPID\n")
    os.chmod(os.path.join(stub, "exiftool"), 0o755)
    code, out = tool("build", path=stub + ":")
    expect("broke", code == 1 and "broke off (exit -9)" in out and git("rev-parse", "public") == pub2, out)

    put("src/leak.js", "// near the zorblax home\n")
    commit("three")
    code, out = tool("build")
    expect("leak", code == 1 and "FAILED" in out and git("rev-parse", "public") == pub2, out)
    code, out = tool("check")
    expect("checkleak", code == 1 and "PRIVACY term" in out, out)
finally:
    shutil.rmtree(WORK, ignore_errors=True)

n, bad = len(results), results.count(False)
print("PUBLISH_CASES RESULT " + ("PASS (%d cases)" % n if not bad else "FAIL (%d of %d cases)" % (bad, n)))
sys.exit(1 if bad else 0)

#!/usr/bin/env python3
"""phone_decor.py -- the pictures of a phone somebody drew (mockups/phone.qml), painted by make_decor.py from its table.

    phone_decor.py --cache <dir>        reads requests on stdin until it closes, one JSON object a line

A request is {"name": "<design>", "sk": <the table PhoneDesign.table() made>, "rough": true|false}. An answer, also a line:

    {"name", "id", "rough", "base": "<path>"}    the seven pictures are <base>_<kind>.png (make_decor.py KINDS)
    {"name", "id", "error": "<words>"}           they could not be painted
    {"need": ["numpy", ...]}                     nothing can be painted here: these Python packages are not installed

`id` is the request's own, handed back.

A FULL set is painted once and kept in the cache: its name ends in a hash of the table and of make_decor.py itself, so what changed is
painted again and what did not is answered at once (without loading numpy). It takes about ten seconds, so a child of low priority paints it
and the next request does not wait for it. A newer full request for the same design stops the child, and so does the end of stdin or of this
process. Of one design the newest few sets are kept (the shell you run and the folder you edit may each have their own). A ROUGH set
(`rough`) is what a slider under your hand gets: fewer texels, a few tenths of a second, in a folder that goes with this process. Of several
requests waiting only the last is painted.
"""
import ctypes
import glob
import hashlib
import importlib.util
import json
import os
import re
import select
import shutil
import signal
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lib"))
import names  # noqa: E402

PAINTER = os.path.join(HERE, "make_decor.py")
NEEDS = (("numpy", "numpy"), ("scipy", "scipy"), ("PIL", "pillow"))
KEEP = 3                # full sets kept of one design
ROUGH_KEEP = 3          # rough sets kept (the picture on screen is loaded from the last but one while the next arrives)
ROUGH_PX, ROUGH_HI = 6, 1


def say(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def slug(name):
    return "".join(names.words(name))[:40] or "phone"


def stamp(sk):
    with open(PAINTER, "rb") as f:
        h = hashlib.sha256(f.read())
    h.update(json.dumps(sk, sort_keys=True).encode())
    return h.hexdigest()[:16]


def painter():
    sys.path.insert(0, HERE)
    sys.dont_write_bytecode = True
    import make_decor
    return make_decor


def paint(sk, base, rough):
    """The seven pictures, each whole before it has its name; the last one named is the one `done()` looks for."""
    md = painter()
    full = md.PX, md.HI
    if rough:
        md.PX, md.HI = ROUGH_PX, ROUGH_HI
    try:
        images = md.build("", sk)
    finally:
        md.PX, md.HI = full
    for kind in md.KINDS:
        tmp = "%s_%s.tmp" % (base, kind)
        images[kind].save(tmp, format="PNG", compress_level=1)
        os.replace(tmp, "%s_%s.png" % (base, kind))


def done(base):
    return os.path.exists(base + "_frameRelief.png")


def forget(folder, prefix, keep):
    """Of the sets whose name begins with `prefix` only the newest `keep`."""
    sets = {}
    for f in os.listdir(folder):
        m = re.match(re.escape(prefix) + r"-([0-9a-f]+)_\w+\.(?:png|tmp)$", f)
        if m:
            path = os.path.join(folder, f)
            sets.setdefault(m.group(1), []).append((os.path.getmtime(path), path))
    for old in sorted(sets.values(), key=max, reverse=True)[keep:]:
        for _, path in old:
            os.unlink(path)


class Baker:
    def __init__(self, cache):
        self.cache = cache
        self.rough_dir = None
        self.rough_n = 0
        self.jobs = {}              # slug -> (pid, pipe's end, request, base)

    def rough(self, req):
        if not self.rough_dir:
            top = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
            for old in glob.glob(os.path.join(glob.escape(top), "lares-phone-*")):       # (one that was killed left its own)
                if not os.path.exists("/proc/" + old.split("-")[-2]):
                    shutil.rmtree(old, ignore_errors=True)
            self.rough_dir = tempfile.mkdtemp(prefix="lares-phone-%d-" % os.getpid(), dir=top)
        self.rough_n += 1
        base = os.path.join(self.rough_dir, "r-%x" % self.rough_n)
        paint(req["sk"], base, True)
        for f in os.listdir(self.rough_dir):
            if int(f.split("_")[0][2:], 16) <= self.rough_n - ROUGH_KEEP:
                os.unlink(os.path.join(self.rough_dir, f))
        self.answer(req, base)

    def full(self, req):
        key = slug(req["name"])
        base = os.path.join(self.cache, "%s-%s" % (key, stamp(req["sk"])))
        if key in self.jobs:
            if self.jobs[key][3] == base:
                self.jobs[key] = self.jobs[key][:2] + (req, base)
                return
            self.stop(key)
        if done(base):
            os.utime(base + "_albedo.png")
            self.answer(req, base)
            return
        os.makedirs(self.cache, exist_ok=True)
        r, w = os.pipe()
        parent = os.getpid()
        pid = os.fork()
        if pid == 0:
            code = 1
            try:
                os.close(r)
                signal.signal(signal.SIGTERM, signal.SIG_DFL)
                ctypes.CDLL(None).prctl(1, int(signal.SIGTERM))     # (Quickshell kills the parent outright: its painter goes with it)
                if os.getppid() != parent:
                    os._exit(1)
                os.nice(15)
                paint(req["sk"], base, False)
                code = 0
            except Exception as e:  # noqa: BLE001 (the parent says it)
                os.write(w, str(e).encode()[:300])
            finally:
                os._exit(code)
        os.close(w)
        self.jobs[key] = (pid, r, req, base)

    def stop(self, key):
        pid, r, _, base = self.jobs.pop(key)
        os.kill(pid, signal.SIGTERM)
        os.waitpid(pid, 0)
        os.close(r)
        for path in glob.glob(glob.escape(base) + "_*"):         # half a set is no set
            os.unlink(path)

    def landed(self, key):
        pid, r, req, base = self.jobs.pop(key)
        why = os.read(r, 400).decode("utf-8", "replace")
        os.close(r)
        _, status = os.waitpid(pid, 0)
        if status == 0:
            forget(self.cache, key, KEEP)
            self.answer(req, base)
        else:
            say({"name": req["name"], "id": req.get("id"), "error": why or "the painter stopped (%d)" % status})

    def answer(self, req, base):
        say({"name": req["name"], "id": req.get("id"), "rough": bool(req.get("rough")), "base": base})

    def take(self, req):
        if not isinstance(req, dict) or not isinstance(req.get("sk"), dict):
            raise ValueError("not a request")
        req.setdefault("name", "")
        if not (not req.get("rough") and done(os.path.join(self.cache, "%s-%s" % (slug(req["name"]), stamp(req["sk"]))))):
            missing = [pkg for mod, pkg in NEEDS if importlib.util.find_spec(mod) is None]
            if missing:
                say({"need": missing, "name": req["name"], "id": req.get("id")})
                return
        (self.rough if req.get("rough") else self.full)(req)

    def close(self):
        for key in list(self.jobs):
            self.stop(key)
        if self.rough_dir:
            shutil.rmtree(self.rough_dir, ignore_errors=True)


def main():
    argv = sys.argv[1:]
    if len(argv) != 2 or argv[0] != "--cache":
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    baker = Baker(argv[1])
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    buf = b""
    open_ = True
    try:
        while open_:                # (nobody is left to look at what is still being painted)
            fds = {baker.jobs[k][1]: k for k in baker.jobs}
            ready, _, _ = select.select([0, *fds], [], [])
            for fd in ready:
                if fd in fds:
                    baker.landed(fds[fd])
            if 0 not in ready:
                continue
            data = os.read(0, 1 << 16)
            open_ = bool(data)
            buf += data
            lines = buf.split(b"\n")
            buf = lines.pop()
            last = {}               # of what waits, the last of each kind for each design
            for line in lines:
                if not line.strip():
                    continue
                try:
                    req = json.loads(line)
                    last[(slug(req.get("name", "")), bool(req.get("rough")))] = req
                except (ValueError, AttributeError) as e:
                    say({"error": "not a request: %s" % e})
            for req in last.values():
                try:
                    baker.take(req)
                except Exception as e:  # noqa: BLE001 (one bad request is not the end of the painter)
                    say({"name": req.get("name", ""), "id": req.get("id"), "error": "%s: %s" % (type(e).__name__, e)})
    finally:
        baker.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

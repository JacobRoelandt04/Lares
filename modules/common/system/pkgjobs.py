#!/usr/bin/env python3
"""pkgjobs.py -- what package jobs run right now, as raw records (PackageJobWatch reads them; PackageJobRules.js judges them).

One long-lived child of the shell. It reads /proc IN PROCESS, so it forks nothing, whatever the interval: a shell that polls does it by
forking, and this one does not (docs/laws/performance.md, Forks). It prints ONE JSON line when the picture changes (and one at
start), nothing while it stands still:

  { "lock": <db.lck exists>, "others": <a GUI package manager's daemon runs>, "procs": [
      { "pid", "comm", "argv": [...], "chain": [ppid, grandparent, ...], "cwd": "<path or null>", "db": <holds a package database> } ] }

procs are the processes whose comm is pacman, yay, paru or makepkg (any user: /proc/<pid>/cmdline of a root process is world-readable), and
whoever has a write lock on dpkg's or rpm's database (`db`): apt, dnf, zypper's rpm, a nightly upgrade. Their file is always there and the lock on
it is the transaction, so that one needs no list of programs; where there is no such file (Arch) nothing more is read.
A LOOK READS THE NAMES OF THE PROCESSES THAT ARE NEW, not of all six hundred: a tenth of the work of reading every `comm`, which was the
dearest child the shell had at rest. A process can take another name in place (a fork before its exec, a pkexec that waited for a password and
then became pacman), so a name is believed once three looks have read the same, and all are read again every FULL_S and when the lock file
comes or goes.

Judging them (which command lines are a transaction, whose job it is) is PackageJobRules.js's, so the rule lives in one place per language,
held to one table of cases (tools/dev/pm_transact_cases.txt).

  --proc DIR       /proc (a probe builds a fake tree: <pid>/comm, cmdline, stat, a cwd link)
  --lock FILE      /var/lib/pacman/db.lck
  --db A:B         dpkg's and rpm's lock files (a list with colons); --locks FILE  /proc/locks
  --interval S     seconds between two looks (default 5)
"""
import json
import os
import sys
import time

WATCH = ("pacman", "yay", "paru", "makepkg")
OTHERS = ("pamac-daemon", "packagekitd")
DB_LOCKS = "/var/lib/dpkg/lock-frontend:/var/lib/dpkg/lock:/usr/lib/sysimage/rpm/.rpm.lock:/var/lib/rpm/.rpm.lock"     # PM_LOCKS of tools/shell/lares
CHAIN_MAX = 24
SETTLED = 3        # looks that read the same name before it is believed
FULL_S = 60.0      # every name is read again this often


def _read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return None


def _ppid(proc, pid):
    raw = _read("%s/%d/stat" % (proc, pid))
    if raw is None:
        return 0
    # "pid (comm) S ppid ...": the comm may hold spaces and parentheses, so cut at the LAST ')'
    rest = raw.decode("utf-8", "replace").rsplit(")", 1)
    if len(rest) < 2:
        return 0
    fields = rest[1].split()
    try:
        return int(fields[1])
    except (IndexError, ValueError):
        return 0


def names_now(proc, known):
    """{pid: comm} of every process; `known` ({pid: [comm, looks]}, kept between two looks) says which are not read again."""
    try:
        pids = [n for n in os.listdir(proc) if n.isdigit()]
    except OSError:
        pids = []
    out = {}
    for n in pids:
        k = known.get(n)
        if k is None or k[1] < SETTLED:
            raw = _read("%s/%s/comm" % (proc, n))
            if raw is None:
                continue
            comm = raw.decode("utf-8", "replace").strip()
            k = [comm, k[1] + 1 if k is not None and k[0] == comm else 1]
            known[n] = k
        out[n] = k[0]
    for n in known.keys() - out.keys():
        del known[n]
    return out


def db_holders(files, table):
    """The pids (as text) with a write lock on one of `files`, of the kernel's own list."""
    inodes = set()
    for f in files:
        try:
            inodes.add(str(os.stat(f).st_ino))
        except OSError:
            pass
    held = set()
    if inodes:
        for line in (_read(table) or b"").decode("ascii", "replace").splitlines():
            w = line.split()        # "1: POSIX  ADVISORY  WRITE 4242 00:1b:3037011 0 EOF"; one that waits has "->" before POSIX
            if len(w) > 5 and w[3] == "WRITE" and w[5].rsplit(":", 1)[-1] in inodes:
                held.add(w[4])
    return held


def scan(proc, lock, known, files=(), table="/proc/locks"):
    procs = []
    others = False
    holders = db_holders(files, table)
    for n, comm in names_now(proc, known).items():
        if comm in OTHERS and n not in holders:
            others = True
            continue
        if comm not in WATCH and n not in holders:
            continue
        pid = int(n)
        cmd = _read("%s/%s/cmdline" % (proc, n))
        if cmd is None:
            continue
        argv = [a.decode("utf-8", "replace").replace("\n", " ") for a in cmd.split(b"\0") if a != b""][:60]
        chain = []
        p = _ppid(proc, pid)
        while p > 1 and len(chain) < CHAIN_MAX:
            chain.append(p)
            p = _ppid(proc, p)
        try:
            cwd = os.readlink("%s/%s/cwd" % (proc, n))
        except OSError:
            cwd = None
        procs.append({"pid": pid, "comm": comm, "argv": argv, "chain": chain, "cwd": cwd, "db": n in holders})
    procs.sort(key=lambda e: e["pid"])
    return {"lock": os.path.exists(lock), "others": others, "procs": procs}


def main(argv):
    proc, lock, interval, files, table = "/proc", "/var/lib/pacman/db.lck", 5.0, DB_LOCKS, "/proc/locks"
    i = 0
    while i < len(argv):
        if argv[i] == "--proc" and i + 1 < len(argv):
            proc = argv[i + 1]
            i += 1
        elif argv[i] == "--lock" and i + 1 < len(argv):
            lock = argv[i + 1]
            i += 1
        elif argv[i] == "--db" and i + 1 < len(argv):
            files = argv[i + 1]
            i += 1
        elif argv[i] == "--locks" and i + 1 < len(argv):
            table = argv[i + 1]
            i += 1
        elif argv[i] == "--interval" and i + 1 < len(argv):
            interval = float(argv[i + 1])
            i += 1
        i += 1
    last = None
    known = {}
    locked = None
    full_at = 0.0
    while True:
        now, held = time.monotonic(), os.path.exists(lock)
        if held != locked or now - full_at >= FULL_S:
            known.clear()
            locked, full_at = held, now
        snap = json.dumps(scan(proc, lock, known, files.split(":"), table), sort_keys=True)
        if snap != last:
            sys.stdout.write(snap + "\n")
            sys.stdout.flush()
            last = snap
        time.sleep(interval)


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (KeyboardInterrupt, BrokenPipeError):
        pass

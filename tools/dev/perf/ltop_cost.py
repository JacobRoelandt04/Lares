#!/usr/bin/env python3
"""What ltopd costs the machine: its own CPU time, in milliseconds a second and in % of one core.

The RELEASE build runs on the real /proc and /sys as the calling user, one daemon a case, each with a client that says what the shell says
and reads what it gets, ALL AT THE SAME TIME: whatever else the machine does, it does to all of them. (No root: the Intel PMU, RAPL,
other users' files and the kernel's own look at the processes are not there. As root it reads those too, and an open ltop costs it less.)

  closed   ltop is closed: what runs all day
  open     ltop is open on everything, a tick a second
  open250  the same at its fastest interval

  tools/dev/perf/ltop_cost.py [SECONDS=40] [--profile] [--against LTOPD]

--profile: what each part of a beat takes. --against: another build beside it (one of the first protocol is spoken to as its shell did).
Prints LTOP_COST closed=<%> open=<%> open250=<%> and LTOP_COST RESULT PASS|FAIL (FAIL: closed at 0.1 % of a core or more).
"""
import argparse, json, os, signal, socket, subprocess, sys, tempfile, threading, time

HERE = os.path.dirname(os.path.realpath(__file__))
CRATE = os.path.join(HERE, "../../../helpers/ltopd")
EVERYTHING = [{"cmd": "watch", "procs": True, "sensors": True}, {"cmd": "open", "on": True}]
CASES = {
    "closed": [{"cmd": "rate", "ms": 300000}],
    "open": [{"cmd": "rate", "ms": 1000}, *EVERYTHING],
    "open250": [{"cmd": "rate", "ms": 250}, *EVERYTHING],
}


class Daemon:
    def __init__(self, name, binary, says, tmp, env):
        self.name, self.heard, self.said = name, 0, []
        path = os.path.join(tmp, name)
        self.p = subprocess.Popen([binary, "--socket", path, "--allow-uid", str(os.getuid())], env=env, stderr=subprocess.PIPE, text=True)
        while not os.path.exists(path):
            time.sleep(0.01)
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(path)
        self.f = self.s.makefile("rb")
        hello = json.loads(self.f.readline())
        first = [{"cmd": "quiet", "draws": []}] if hello["v"] >= 2 else [{"cmd": "history"}]
        self.s.sendall(b"".join(json.dumps(c).encode() + b"\n" for c in first + says))
        threading.Thread(target=self.listen, daemon=True).start()

    def listen(self):
        for line in self.f:
            self.heard += len(line)

    def ns(self):
        with open(f"/proc/{self.p.pid}/schedstat") as f:
            return time.monotonic(), int(f.read().split()[0]), self.heard

    def rss(self):
        with open(f"/proc/{self.p.pid}/status") as f:
            return next(int(l.split()[1]) / 1024 for l in f if l.startswith("VmRSS"))

    def stop(self):
        self.p.send_signal(signal.SIGTERM)
        return self.p.communicate(timeout=5)[1]


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("seconds", nargs="?", type=float, default=40)
    a.add_argument("--profile", action="store_true")
    a.add_argument("--against")
    a.add_argument("--daemon", help="this build, instead of building one")
    a = a.parse_args()
    binary = a.daemon
    if not binary:
        subprocess.run(["cargo", "build", "--release", "--offline", "-q"], cwd=CRATE, check=True)
        binary = os.path.join(os.environ.get("CARGO_TARGET_DIR", os.path.join(CRATE, "target")), "release/ltopd")
    env = {**os.environ, **({"LTOPD_PROFILE": "1"} if a.profile else {})}
    builds = {"": binary, **({"against-": a.against} if a.against else {})}
    pct = {}
    with tempfile.TemporaryDirectory() as tmp:
        ds = [Daemon(tag + case, b, says, tmp, env) for case, says in CASES.items() for tag, b in builds.items()]
        time.sleep(3)  # its start and the first look are not what runs all day
        was = [d.ns() for d in ds]
        time.sleep(a.seconds)
        for d, (t0, ns0, b0) in zip(ds, was):
            t, ns, b = d.ns()
            pct[d.name] = (ns - ns0) / 1e7 / (t - t0)
            print(f"{d.name:16} {pct[d.name] * 10:7.3f} ms/s  {pct[d.name]:.4f} % of a core  {(b - b0) / 1024 / (t - t0):6.1f} KiB/s told  {d.rss():.1f} MiB")
        for d in ds:
            for line in d.stop().splitlines():
                if line.startswith("LTOPD_PROFILE"):
                    print(f"  {d.name:16}", *line.split()[1:], "us")
    print("LTOP_COST", *(f"{c}={pct[c]:.4f}" for c in CASES))
    ok = pct["closed"] < 0.1
    print("LTOP_COST RESULT", "PASS" if ok else f"FAIL (closed {pct['closed']:.3f} % of a core)")
    return 0 if ok else 1


sys.exit(main())

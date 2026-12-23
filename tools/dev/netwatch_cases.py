#!/usr/bin/env python3
"""The network watch's verdict against its case table (tools/dev/netwatch_cases.json). Ends in NETWATCH_CASES RESULT PASS|FAIL.

    python3 tools/dev/netwatch_cases.py             the table
    python3 tools/dev/netwatch_cases.py --arms      each ARM: a fault in the judge that must fail the table on its own case
        nothresh    a weak signal (< -75) no longer makes it Wi-Fi          -> "weak signal during a DNS fault is the Wi-Fi"
        noslack     an incident is one episode (no merging)                  -> "gateway loss drags DNS and net with it: one incident, the router"
        gwfirst     the gateway beats a link fault                            -> "link fault wins over everything"
        noverdict   a run with faults says clean                              -> "router DNS alone"
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "aerial"))
import netwatch_verdict as V  # noqa: E402


def run(cases, verbose=True):
    fails = []
    for c in cases:
        got = V.verdict(c["stats"])
        why = []
        if got["verdict"] != c["verdict"]:
            why.append("verdict %s, wanted %s" % (got["verdict"], c["verdict"]))
        for w in c.get("words", []):
            if w.lower() not in got["words"].lower():
                why.append("words lack %r: %r" % (w, got["words"]))
        if got["evidence"]["incidents"] != c["incidents"]:
            why.append("incidents %s, wanted %s" % (got["evidence"]["incidents"], c["incidents"]))
        if why:
            fails.append(c["name"])
            print("  FAIL %s: %s" % (c["name"], "; ".join(why)))
        elif verbose:
            print("  ok %s" % c["name"])
    return fails


def arm(name):
    if name == "nothresh":
        V.WEAK_DBM = -1000
    elif name == "noslack":
        V.incidents = lambda eps: [{"start": e["startMs"], "end": e["endMs"], "eps": [e]} for e in sorted(eps, key=lambda e: e["startMs"])]
    elif name == "gwfirst":
        orig = V.cause_of

        def c(inc):
            if any(e["l"] == "gateway" and e["kind"] == "fail" for e in inc["eps"]):
                return "router"
            return orig(inc)
        V.cause_of = c
    elif name == "noverdict":
        orig_v = V.verdict

        def v(stats):
            r = orig_v(stats)
            return dict(r, verdict="clean", words="No fault.", evidence=dict(r["evidence"], incidents=0)) if stats["episodes"] else r
        V.verdict = v
    else:
        sys.exit("no such ARM: " + name)


NEEDLES = {"nothresh": "weak signal during a DNS fault is the Wi-Fi", "noslack": "gateway loss drags DNS and net with it",
           "gwfirst": "link fault wins over everything", "noverdict": "router DNS alone"}


def main():
    cases = json.load(open(os.path.join(HERE, "netwatch_cases.json")))
    if "--arms" in sys.argv:
        import subprocess
        bad = 0
        for a, needle in NEEDLES.items():
            p = subprocess.run([sys.executable, __file__, "--arm", a], capture_output=True, text=True)
            if p.returncode == 0 or needle not in p.stdout:
                print("NETWATCH_CASES ARM %s BAD (%s)" % (a, "it PASSED" if p.returncode == 0 else "failed, but not on %r" % needle))
                bad = 1
            else:
                print("NETWATCH_CASES ARM %s FAILED AS IT MUST ('%s')" % (a, needle))
        print("NETWATCH_CASES ARMS RESULT %s" % ("FAIL" if bad else "PASS"))
        return bad
    if "--arm" in sys.argv:
        arm(sys.argv[sys.argv.index("--arm") + 1])
    fails = run(cases, verbose="--arm" not in sys.argv)
    print("NETWATCH_CASES RESULT %s" % ("PASS" if not fails else "FAIL (%d: %s)" % (len(fails), "; ".join(fails[:3]))))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())

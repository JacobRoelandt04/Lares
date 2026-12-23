#!/usr/bin/env python3
"""cast_pair_lab.py -- the Wi-Fi lab of the cast: pair with a REAL TV and part again, no picture. ON THE REAL CARD: only when the user has said so, the
TV on; a pairing that crashes the card's firmware drops the Wi-Fi for some seconds.

  tools/dev/cast_pair_lab.py --live <mac> <n>     n pairings, one after the other
  tools/dev/cast_pair_lab.py --history            no TV: every pairing the journal knows, with the station connections since the driver was attached

A line a pairing: what link.clean() foretold (the law of the card: CAST.md), how it went, the firmware crashes the kernel logged in it."""
import datetime
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "../panorama"))
sys.dont_write_bytecode = True
from wfd.link import Link, groups                       # noqa: E402
from wfd.loop import Loop                               # noqa: E402


def journal(*args):
    return subprocess.run(["journalctl", "--no-pager", "-q", *args], capture_output=True, text=True, errors="replace").stdout


def history():
    lines = []
    for l in journal("-o", "short-unix", "_TRANSPORT=kernel", "+", "SYSLOG_IDENTIFIER=wpa_supplicant").splitlines():
        m = re.match(r"([\d.]+) \S+ (\S+?)(?:\[\d+\])?: (.*)", l)
        if m and re.search(r"Detected Intel|SYSASSERT|P2P-GO-NEG-SUCCESS.*role=client|P2P-GROUP-STARTED|: associated$", m[3]):
            lines.append((float(m[1]), m[3]))
    connects, count = None, {}
    for i, (t, x) in enumerate(lines):
        if "Detected Intel" in x:
            connects = 0
        elif x.endswith(": associated") and not x.startswith("p2p-") and connects is not None:
            connects += 1
        elif "GO-NEG-SUCCESS" in x and connects is not None:
            after = [y for u, y in lines[i:i + 200] if u - t < 9]
            end = "crashed" if any("SYSASSERT" in y for y in after) else "paired" if any("GROUP-STARTED" in y for y in after) else "neither"
            key = ("connected once" if connects <= 1 else "connected again", end)
            count[key] = count.get(key, 0) + 1
            print("%s  connects %3d  %s" % (datetime.datetime.fromtimestamp(t).strftime("%m-%d %H:%M:%S"), connects, end))
    for (what, end), n in sorted(count.items()):
        print("%-16s %-8s %d" % (what, end, n))


def live(mac, n):
    loop = Loop()
    link = Link(loop, lambda t: print("      " + t, flush=True))
    try:
        for i in range(1, n + 1):
            loop.wait(link.ready, 40)
            told, why = link.clean(), link.lock()
            t0, wall = time.monotonic(), int(time.time())
            peer = link.find(mac, 15)
            found = time.monotonic() - t0
            iface, err = link.pair(peer, 7236, 20) if peer else (None, "not found")
            took = time.monotonic() - t0 - found
            loop.rest(2)
            print("%2d clean:%s lock:%s found %.1f s, %s in %.1f s, crashes %d" % (i, told, why or "ok", found, "PAIRED" if iface else "FAILED (%s)" % err, took,
                                                                                 journal("-o", "cat", "_TRANSPORT=kernel", "--since", "@%d" % wall).count("ADVANCED_SYSASSERT")), flush=True)
            link.unpair()
            loop.wait(lambda: not groups(), 5)
            loop.rest(1)
    finally:
        loop.shut()
        link.unpair()
        link.unlock()


if sys.argv[1:] == ["--history"]:
    history()
elif len(sys.argv) == 4 and sys.argv[1] == "--live" and sys.argv[3].isdigit():
    live(sys.argv[2], int(sys.argv[3]))
else:
    sys.exit(__doc__)

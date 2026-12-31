#!/usr/bin/env python3
"""judge.py <outdir> <distro>... -- the verdict of tools/dev/distros.sh: every row of every distribution, the pictures looked at (a picture of
one colour is a shell that drew nothing, a popup's that is the bare desktop one that did not open), the warnings a distribution prints and the others do not, and one sheet of all pictures."""
import collections
import glob
import os
import re
import sys

from PIL import Image, ImageChops, ImageDraw

OTHER = ("rest", "toasts", "osd", "hidden", "continuous", "volume")      # the states that open no popup
out, distros = sys.argv[1], sys.argv[2:]
bad = 0
shots = collections.OrderedDict()
warns = {}


def plain(line):
    """A warning without what differs from run to run: times, addresses, paths of the copy, line numbers."""
    line = re.sub(r"0x[0-9a-f]+", "0x", line.strip())
    line = re.sub(r"\S*/(sbx|w)/", "", line)
    return re.sub(r"\d+", "N", line)


for d in distros:
    print("\n== " + d)
    with open(os.path.join(out, d, "rows"), encoding="utf-8", errors="replace") as f:
        rows = [line.rstrip("\n").split("\t") for line in f if line.strip()]
    if not rows:       # (a full disk: neither the rows nor the word of it could be written)
        rows = [["FAIL", "run", "nothing came back"]]
    for r in rows:
        r += [""] * (3 - len(r)) if len(r) > 1 else []
        ok = r[0].startswith("ok")
        png = os.path.join(out, d, r[1] + ".png") if len(r) > 1 else ""
        if ok and png and "@" in r[1] and not os.path.exists(png):
            ok, r[2] = False, "no picture came back"
        elif ok and os.path.exists(png):
            im = Image.open(png).convert("RGB")
            colours = im.resize((160, 90)).getcolors(20000) or []
            if len(colours) < 60:       # the bars alone are 150 and more; a desktop without them is 7
                ok, r[2] = False, "the picture is all but empty (%d colours)" % len(colours)
            size, state = r[1].rsplit("-", 1)
            rest = shots.get(size + "-rest", {}).get(d)
            if ok and rest and state not in OTHER:
                diff = ImageChops.difference(im, rest).convert("L").point(lambda v: 255 if v > 8 else 0)
                if diff.histogram()[255] < im.width * im.height // 100:
                    ok, r[2] = False, "no popup: the picture is the bare desktop's"
            shots.setdefault(r[1], {})[d] = im
        bad += not ok
        print("  %-5s %-24s %s" % ("ok" if ok else "FAIL", r[1] if len(r) > 1 else "", r[2][:400] if len(r) > 2 else " ".join(r)))
    seen = set()
    for log in glob.glob(os.path.join(out, d, "*@*.log")):
        with open(log, encoding="utf-8", errors="replace") as f:
            seen |= {plain(line) for line in f if " WARN" in line}
    warns[d] = seen

by_warning = collections.defaultdict(list)
for d in distros:
    for line in warns[d]:
        by_warning[line].append(d)
if by_warning:
    print("\nwarnings in the shell's log")
for line, where in sorted(by_warning.items()):
    print("  %-12s %s" % ("everywhere" if len(where) == len(distros) else ",".join(where), line[:300]))

if shots:
    w = 640
    cells = [(n, d, im) for n, by in shots.items() for d, im in by.items()]
    cols = max(1, min(len(distros), 6))
    lines = [cells[i:i + cols] for i in range(0, len(cells), cols)]
    heights = [max(round(im.height * w / im.width) for _, _, im in line) + 22 for line in lines]
    sheet = Image.new("RGB", (cols * (w + 8), sum(heights)), (24, 24, 24))
    draw = ImageDraw.Draw(sheet)
    y = 0
    for line, h in zip(lines, heights):
        for i, (n, d, im) in enumerate(line):
            draw.text((i * (w + 8) + 4, y + 4), "%s  %s" % (d, n), fill=(230, 230, 230))
            sheet.paste(im.resize((w, round(im.height * w / im.width))), (i * (w + 8), y + 20))
        y += h
    sheet.save(os.path.join(out, "sheet.png"))

print("\nDISTROS RESULT %s (%d distributions, %d faults; %s)" % ("FAIL" if bad else "PASS", len(distros), bad, os.path.join(out, "sheet.png")))
sys.exit(1 if bad else 0)

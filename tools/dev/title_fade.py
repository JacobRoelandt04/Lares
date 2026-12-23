#!/usr/bin/env python3
"""Judge of tools/dev/qml/title_fade_probe.qml: no ink of a cut window title past its end fade's opaque end.

    title_fade.py <log> <png> [--origin X,Y]    one TF line per cell that leaks, then TITLE_FADE RESULT PASS | FAIL (<n> of <m> cells leak)

THE SEAL: each cell's band must end at least one device px past the clip (the CELL line's bandEnd), a cell that
fails it is a SEAL line. The title's ink is MAGENTA on a dark ground. Its right end in the window's device px is the CELL line's x1. The band ends opaque
there, so every pixel from the band's last device column on must be ground: a pixel whose magenta share (red and blue over
green, against the ground) is over 30 % is ink the clip let through. The last band column is judged too (the band is ground
there, whatever its alpha ramp). Columns are read over the title's own rows.
"""
import json
import math
import re
import sys

from PIL import Image


def main():
    log, png = sys.argv[1], sys.argv[2]
    ox = oy = 0
    if "--origin" in sys.argv:       # where the window's content starts in the shot (a nested screen's screenshot)
        ox, oy = (int(v) for v in sys.argv[sys.argv.index("--origin") + 1].split(","))
    cells = []
    for line in open(log, errors="replace"):
        m = re.search(r"CELL (\{.*\})", line)
        if m:
            cells.append(json.loads(m.group(1)))
    if not cells:
        print("TITLE_FADE RESULT FAIL (no CELL line: %s)" % log)
        return 1
    im = Image.open(png).convert("RGB")
    W, H = im.size
    px = im.load()
    g = px[ox + 1, oy + 12]          # the ground (the window's colour, outside every title and under the corner marker)
    bad = 0
    for c in cells:
        x1 = c["x1"] + ox
        y0, y1 = int(math.floor(c["y0"])) + oy, int(math.ceil(c["y1"])) + oy
        first = int(math.floor(x1 - 1e-6))       # the band's last device column (it covers part or all of it)
        worst, at = 0.0, None
        for x in range(first, min(W, first + 4)):
            for y in range(max(0, y0), min(H, y1)):
                r, gg, b = px[x, y]
                # how far the pixel went from the ground towards magenta (255, 0, 255)
                share = max(0.0, min((r - g[0]) / max(1, 255 - g[0]), (b - g[2]) / max(1, 255 - g[2])))
                if share > worst:
                    worst, at = share, (x, y)
        # THE SEAL (TextMorph._seal): the band's opaque end runs a whole device px past the clip, so whatever column the clip
        # keeps is under it (the user's fault: the clip's column one past the band's)
        if not c.get("bandOn") or c.get("bandEnd", -1) < c["x1"] - ox + 1 - 1e-3:
            bad += 1
            print("TF SEAL cell %d phase %.4f: the band ends at %.3f, the clip at %.3f (want at least one device px past it)"
                  % (c["i"], c["phase"], c.get("bandEnd", -1), c["x1"] - ox))
            continue
        if worst > 0.30:
            bad += 1
            print("TF LEAK cell %d phase %.4f: %.0f %% magenta at %s (title end x1 %.3f)" % (c["i"], c["phase"], worst * 100, at, x1))
    print("TITLE_FADE RESULT %s" % ("PASS (%d cells)" % len(cells) if bad == 0 else "FAIL (%d of %d cells leak)" % (bad, len(cells))))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

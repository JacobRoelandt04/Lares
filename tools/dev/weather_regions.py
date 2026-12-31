#!/usr/bin/env python3
"""Bakes MeteoAlarm's region shapes into tools/weather/meteoalarm_regions.json, which tools/weather/lares-weather-warnings reads.

    python3 tools/dev/weather_regions.py <MeteoAlarm_Geocodes_*.json> <MeteoAlarm_Geocodes-Aliases_*.csv>

Both files are MeteoAlarm's own, from https://gitlab.com/meteoalarm-pm-group/documents (a new edition comes out about twice a year). Most of
its members say WHERE a warning holds with a region's code and no shape, so the shapes have to be here. They are (c) MeteoAlarm.Org, under terms
equivalent to CC BY 4.0; simplified to TOLERANCE, which is far finer than the regions are.

The result: { "about", "regions": { "<EMMA code>": [ring, ...] }, "aliases": { "<NUTS code>": ["<EMMA code>", ...] } }. A ring is one flat list of
whole numbers, thousandths of a degree: lon, lat of the first point, then the step to each next one. Holes are rings like any other: a point
is inside when it is inside an odd number of them.
"""
import csv
import json
import os
import sys

TOLERANCE = 0.004       # degrees: about 400 m
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "weather", "meteoalarm_regions.json")


def simplify(points, tolerance):
    """Douglas-Peucker, without recursion: a coast has a hundred thousand points."""
    keep = [False] * len(points)
    keep[0] = keep[-1] = True
    todo = [(0, len(points) - 1)]
    while todo:
        a, b = todo.pop()
        (ax, ay), (bx, by) = points[a], points[b]
        dx, dy = bx - ax, by - ay
        length = dx * dx + dy * dy
        worst, at = tolerance * tolerance, -1
        for i in range(a + 1, b):
            px, py = points[i][0] - ax, points[i][1] - ay
            t = max(0.0, min(1.0, (px * dx + py * dy) / length)) if length else 0.0
            d = (px - t * dx) ** 2 + (py - t * dy) ** 2
            if d > worst:
                worst, at = d, i
        if at >= 0:
            keep[at] = True
            todo += [(a, at), (at, b)]
    return [p for p, k in zip(points, keep) if k]


def packed(ring):
    points = [(p[0], p[1]) for p in ring]
    # A closed ring starts and ends on one point: cut it at the point farthest from there, or its two halves would be measured to a dot.
    far = max(range(len(points)), key=lambda i: (points[i][0] - points[0][0]) ** 2 + (points[i][1] - points[0][1]) ** 2)
    line = simplify(points[:far + 1], TOLERANCE)[:-1] + simplify(points[far:], TOLERANCE)
    whole = []
    for x, y in line:
        p = (round(x * 1000), round(y * 1000))
        if not whole or whole[-1] != p:
            whole.append(p)
    if len(whole) < 4:
        return None     # smaller than the tolerance: a rock
    flat = list(whole[0])
    for (ax, ay), (bx, by) in zip(whole, whole[1:]):
        flat += [bx - ax, by - ay]
    return flat


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], encoding="utf-8") as f:
        features = json.load(f)["features"]
    regions = {}
    for f in features:
        g = f["geometry"]
        shapes = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
        rings = [r for r in (packed(ring) for shape in shapes for ring in shape) if r]
        regions.setdefault(f["properties"]["code"], []).extend(rings)
    aliases = {}
    with open(sys.argv[2], encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            if row["CODE"] in regions:
                aliases.setdefault(row["ALIAS_CODE"], []).append(row["CODE"])
    out = {
        "about": "MeteoAlarm's region shapes, simplified by tools/dev/weather_regions.py. (c) MeteoAlarm.Org, terms equivalent to CC BY 4.0. "
                 "From " + ", ".join(os.path.basename(a) for a in sys.argv[1:]),
        "regions": dict(sorted(regions.items())), "aliases": {k: sorted(set(v)) for k, v in sorted(aliases.items())},
    }
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("{\n\"about\": %s,\n\"aliases\": %s,\n\"regions\": {\n" % (json.dumps(out["about"]), json.dumps(out["aliases"], separators=(",", ":"))))
        f.write(",\n".join("%s:%s" % (json.dumps(k), json.dumps(v, separators=(",", ":"))) for k, v in out["regions"].items()))
        f.write("\n}\n}\n")
    empty = [k for k, v in regions.items() if not v]
    print("%d regions, %d other codes, %d KB%s" % (len(regions), len(aliases), os.path.getsize(OUT) // 1024, ", without a shape: %s" % empty if empty else ""))


main()

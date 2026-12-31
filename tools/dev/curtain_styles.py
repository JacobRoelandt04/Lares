#!/usr/bin/env python3
"""curtain_styles.py -- the planner and the judge of tools/dev/curtain_styles_probe.sh (read that header first).

  curtain_styles.py plan  <workdir> [--sheet] [--old <dir>]    write jobs.json for tools/dev/qml/curtain_styles_probe.qml
  curtain_styles.py judge <workdir> <log> [--old <dir>]        read the pictures, print `CS ok|FAIL ...` lines, return the failure count
  curtain_styles.py sheet <workdir> <out.png>                  the filmstrip: every style at five progresses, origin in the middle

Pictures are RGBA PNGs of a transparent sheet, so the ALPHA is the shader's coverage. Every check names a style, an origin, a size.
"""
import json, os, random, re, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont

STYLES = ["radial", "peel", "louvres", "herringbone", "hexes", "argyle", "chevron", "truchet"]
NEW = STYLES[3:]
SIZES = [(640, 360), (960, 540)]
SOFT = 28
SEED = 0.37
STEPS = 24
SHEET_PS = [0.15, 0.35, 0.55, 0.75, 0.9]


def origins(w, h):
    return {"corner": (0, 0), "middle": (w // 2, h // 2), "edge": (w, h // 2)}


def rects_of(w, h, ox, oy, n, rng):
    out = []
    for _ in range(n):
        rw, rh = rng.randint(4, 230), rng.randint(4, 230)
        if rng.random() < 0.3:      # a quarter of them on the origin: the nearest rect corner is then the origin itself
            x0 = min(max(0, int(ox - rng.random() * rw)), w - rw)
            y0 = min(max(0, int(oy - rng.random() * rh)), h - rh)
        else:
            x0, y0 = rng.randint(0, w - rw), rng.randint(0, h - rh)
        out.append([x0, y0, x0 + rw, y0 + rh])
    return out


def plan(work, sheet, old):
    jobs = []
    def png(name):
        return os.path.join(work, name + ".png")
    if sheet:
        w, h = SIZES[0]
        jobs.append(dict(id="newpic", kind="pic", dark=True, out=png("newpic"), w=w, h=h, ox=0, oy=0, seed=SEED, soft=SOFT, style="radial"))
        for st in STYLES:
            jobs.append(dict(id="sheet_" + st, kind="grid", shader="standalone", out=png("sheet_" + st), style=st, w=w, h=h,
                             ox=w // 2, oy=h // 2, seed=SEED, soft=SOFT, ps=SHEET_PS))
        json.dump(jobs, open(os.path.join(work, "jobs.json"), "w"))
        return
    for (w, h) in SIZES:
        jobs.append(dict(id="pic_%d" % w, kind="pic", dark=False, out=png("pic_%d" % w), w=w, h=h, ox=0, oy=0, seed=SEED, soft=SOFT, style="radial"))
        for st in STYLES:
            for on, (ox, oy) in origins(w, h).items():
                base = dict(style=st, w=w, h=h, ox=ox, oy=oy, seed=SEED, soft=SOFT)
                key = "%s_%s_%d" % (st, on, w)
                ps = [i / STEPS for i in range(STEPS + 1)]
                jobs.append(dict(base, id="s_" + key, kind="grid", shader="standalone", out=png("s_" + key), ps=ps))
                jobs.append(dict(base, id="l_" + key, kind="grid", shader="live", out=png("l_" + key), ps=ps))
                if on == "middle":
                    jobs.append(dict(base, id="v_" + key, kind="grid", shader="variant", out=png("v_" + key), ps=ps))
                rng = random.Random(hash((st, on, w)) & 0xffff if False else (STYLES.index(st) * 1000 + len(on) * 10 + w))
                jobs.append(dict(base, id="r_" + key, kind="rects", shader="live", out=png("r_" + key), rects=rects_of(w, h, ox, oy, 34, rng)))
                if old and st in STYLES[:3] and w == SIZES[1][0]:
                    jobs.append(dict(base, id="o_" + key, kind="grid", shader="standalone", out=png("o_" + key), ps=ps,
                                     frag=os.path.join(old, "curtain_%s.frag.qsb" % st)))
    json.dump(jobs, open(os.path.join(work, "jobs.json"), "w"))


def load(path):
    return np.asarray(Image.open(path).convert("RGBA")).astype(np.int32)


def cell(a, k, w, h):
    x, y = (k % 5) * w, (k // 5) * h
    return a[y:y + h, x:x + w]


class Judge:
    def __init__(self):
        self.fails = 0
        self.n = 0
        self.shown = {}

    def check(self, name, ok, label, detail=""):
        self.n += 1
        if ok:
            return
        self.fails += 1
        self.shown[name] = self.shown.get(name, 0) + 1
        if self.shown[name] <= 4:
            print("CS FAIL %s %s [%s]" % (name, label, detail))


def judge(work, log, old):
    J = Judge()
    jobs = json.load(open(os.path.join(work, "jobs.json")))
    text = re.sub(r"\x1b\[[0-9;]*m", "", open(log, errors="replace").read())
    rmeta = {}
    for m in re.finditer(r"CSP RECTS (\S+) (\[.*\])", text):
        rmeta[m.group(1)] = json.loads(m.group(2))
    saved = set(re.findall(r"CSP SAVED (\S+) ", text))
    pics = {}
    for j in jobs:
        if j["kind"] == "pic":
            pics[j["w"]] = load(j["out"]) if j["id"] in saved else None
    for j in jobs:
        if j["id"] not in saved:
            J.check("saved", False, j["id"], "no picture")
    # which grids there are, not their pixels: all of them at once are 16 GB. A comparison loads its two again
    summary = {}

    def cells_of(j):
        a = load(j["out"])
        return [cell(a, k, j["w"], j["h"]) for k in range(len(j["ps"]))]
    for j in jobs:
        if j["id"] not in saved or j["kind"] == "pic":
            continue
        st, w, h = j["style"], j["w"], j["h"]
        on = next((k for k, v in origins(w, h).items() if v == (j["ox"], j["oy"])), "?")
        label = "%s origin=%s %dx%d" % (st, on, w, h)
        if j["id"].startswith("o_"):
            continue
        if j["kind"] == "grid":
            cells = cells_of(j)
            alpha = [c[:, :, 3] for c in cells]
            which = j["shader"]
            # (5) the shader drew ink: the middle of the run is part covered, part open
            mid = alpha[12]
            cov = float(mid.mean()) / 255
            J.check("ink", 0.03 < cov < 0.97 and int(mid.min()) < 255 and int(mid.max()) > 0, label + " " + which, "coverage at p=0.5 is %.3f" % cov)
            # (1) p=0 is the picture exactly, p=1 is nothing
            ref = pics.get(w)
            if ref is not None:
                d0 = int(np.abs(cells[0] - ref).max())
                J.check("p=0 is the picture", d0 <= 1, label + " " + which, "max level difference %d" % d0)
            J.check("p=0 covers", int(alpha[0].min()) == 255, label + " " + which, "min alpha %d" % int(alpha[0].min()))
            J.check("p=1 is empty", int(alpha[-1].max()) == 0, label + " " + which, "max alpha %d" % int(alpha[-1].max()))
            # (2) coverage never rises as progress grows (radial / peel draw a shadow in their stand-alone form, which rises by design)
            if which == "live" or st not in ("radial", "peel"):
                worst = 0
                for k in range(len(alpha) - 1):
                    worst = max(worst, int((alpha[k + 1] - alpha[k]).max()))
                J.check("monotone", worst <= 1, label + " " + which, "coverage rose by %d levels" % worst)
            summary.setdefault(st, {})[(on, w, which)] = j
        elif j["kind"] == "rects":
            a = load(j["out"])
            meta = rmeta.get(j["id"], [])
            J.check("localFade", len(meta) == len(j["rects"]), label, "no bounds in the log")
            for k, r in enumerate(j["rects"]):
                if k >= len(meta):
                    break
                rw, rh = r[2] - r[0], r[3] - r[1]
                for s in range(2):
                    n = 2 * k + s
                    if not (meta[k]["lowOk"] if s == 0 else meta[k]["highOk"]):
                        continue
                    x, y = (n % 8) * 260, (n // 8) * 260
                    al = a[y:y + rh, x:x + rw, 3]
                    if s == 0:
                        J.check("localFade", int(al.min()) >= 254, label + " rect%s" % r, "p = a - eps = %.3f: part of the rect already open (min alpha %d)" % (meta[k]["a"] - 0.004, int(al.min())))
                    else:
                        J.check("localFade", int(al.max()) <= 1, label + " rect%s" % r, "p = b + eps = %.3f: part of the rect still covered (max alpha %d)" % (meta[k]["b"] + 0.004, int(al.max())))
    # (4) the stand-alone shell and the live include agree (not radial / peel: the stand-alone draws their shadow, the live include leaves it to curtain_over)
    for st in STYLES[2:]:
        for key, cs in summary.get(st, {}).items():
            on, w, which = key
            if which != "standalone" or (on, w, "live") not in summary[st]:
                continue
            worst = 0
            for c1, c2 in zip(cells_of(cs), cells_of(summary[st][(on, w, "live")])):
                p1 = c1[:, :, :3] * c1[:, :, 3:4] // 255
                p2 = c2[:, :, :3] * c2[:, :, 3:4] // 255
                worst = max(worst, int(np.abs(p1 - p2).max()), int(np.abs(c1[:, :, 3] - c2[:, :, 3]).max()))
            J.check("agree", worst <= 2, "%s origin=%s %dx%d" % (st, on, w, w * 9 // 16), "stand-alone and live differ by %d levels" % worst)
    # (4b) the one-style pack the shell loads draws what the all-styles pack draws, to the pixel
    for st in STYLES:
        for key, cs in summary.get(st, {}).items():
            on, w, which = key
            if which != "variant" or (on, w, "live") not in summary[st]:
                continue
            # premultiplied (a grab's rgb of a nearly clear pixel is noise), and one level for the arithmetic of two compiles
            worst = 0
            for c1, c2 in zip(cells_of(cs), cells_of(summary[st][(on, w, "live")])):
                p1 = c1[:, :, :3] * c1[:, :, 3:4] // 255
                p2 = c2[:, :, :3] * c2[:, :, 3:4] // 255
                worst = max(worst, int(np.abs(p1 - p2).max()), int(np.abs(c1[:, :, 3] - c2[:, :, 3]).max()))
            J.check("variant", worst <= 2, "%s origin=%s %dx%d" % (st, on, w, w * 9 // 16), "the one-style pack differs from the all-styles pack by %d levels" % worst)
    # (6) the old packs against the thin shells: 0 differing pixels
    for j in jobs:
        if j["id"].startswith("o_") and j["id"] in saved:
            new = load(j["out"].replace("/o_", "/s_"))
            oldp = load(j["out"])
            nd = int((np.abs(new - oldp).max(axis=2) > 0).sum())
            J.check("thin form", nd == 0, j["id"][2:], "%d pixels differ from the old pack" % nd)
            print("CS thin-form %s: %d differing pixels" % (j["id"][2:], nd))
    print("CS %d checks, %d failed" % (J.n, J.fails))
    return J.fails


def sheet(work, outp):
    jobs = json.load(open(os.path.join(work, "jobs.json")))
    w, h = SIZES[0]
    new = Image.open(os.path.join(work, "newpic.png")).convert("RGBA")
    sc = 0.75
    cw, ch = int(w * sc), int(h * sc)
    pad = 6
    top = 22
    img = Image.new("RGB", (len(SHEET_PS) * (cw + pad) + 90, len(STYLES) * (ch + pad + top)), (24, 24, 28))
    dr = ImageDraw.Draw(img)
    try:
        font = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans.ttf", 15)
    except Exception:
        font = ImageFont.load_default()
    for r, st in enumerate(STYLES):
        a = Image.open(os.path.join(work, "sheet_%s.png" % st)).convert("RGBA")
        y0 = r * (ch + pad + top)
        dr.text((6, y0 + top + ch // 2 - 8), st, fill=(230, 230, 230), font=font)
        for k, p in enumerate(SHEET_PS):
            c = a.crop((k * w, 0, (k + 1) * w, h))
            comp = Image.alpha_composite(new, c).convert("RGB").resize((cw, ch), Image.LANCZOS)
            x0 = 90 + k * (cw + pad)
            img.paste(comp, (x0, y0 + top))
            dr.text((x0 + 2, y0 + 2), "%s  p=%.2f" % (st, p), fill=(230, 230, 230), font=font)
    img.save(outp)


if __name__ == "__main__":
    cmd = sys.argv[1]
    args = [a for a in sys.argv[2:] if not a.startswith("--")]
    old = sys.argv[sys.argv.index("--old") + 1] if "--old" in sys.argv else None
    if cmd == "plan":
        plan(args[0], "--sheet" in sys.argv, old)
    elif cmd == "judge":
        sys.exit(1 if judge(args[0], args[1], old) else 0)
    elif cmd == "sheet":
        sheet(args[0], args[1])

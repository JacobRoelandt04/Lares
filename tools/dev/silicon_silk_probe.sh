#!/usr/bin/env bash
# The names printed on silicon's board at run time (modules/silicon/scene/SilkPrint.qml): the mask it makes on the GPU against the one
# tools/silicon/make_silkscreen.py computes for the same lettering, a long name that must keep inside its place, and no name at all. On both boards
# (the small one's checks begin with "solo.").
#
#   tools/dev/silicon_silk_probe.sh           last line: SILICON-SILK RESULT PASS|FAIL
#   ARM=<name> | ARM=all                      a fault in the copy; the named check must go red
#     nofit      a long name is not set smaller                 -> long.inside
#     slashed    the zero is the face's own                      -> field.gpu
#     shift      the lettering stands a quarter of a mm lower    -> field.cpu
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
if [ "${ARM:-}" = all ]; then
    bad=0; T=$(mktemp -d "${SCRATCH:-/tmp}/ska.XXXXXX")
    for a in ${ONLY_ARMS:-nofit slashed shift}; do ARM=$a "$0" > "$T/$a" 2>&1 & done; wait
    for a in "$T"/*; do tail -1 "$a"; tail -1 "$a" | grep -q 'as it must' || bad=1; done
    rm -rf "$T"
    [ "$bad" = 0 ] && echo "SILICON-SILK ARMS PASS" || echo "SILICON-SILK ARMS FAIL"
    exit "$bad"
fi
W=$(mktemp -d "${SCRATCH:-/tmp}/skp.XXXXXX")
RT=$(mktemp -d /tmp/skrt.XXXXXX)
trap '[ -n "${KEEP:-}" ] || rm -rf "$W"; rm -rf "$RT"' EXIT
SB="$W/lares-sandbox"
SANDBOX="$SB" tools/dev/sandbox.sh true || exit 1
arm() { python3 - "$SB/modules/silicon/scene/SilkPrint.qml" "$1" "$2" <<'PY' || { echo "ARM $ARM: its anchor is not in SilkPrint.qml once: it proves nothing"; exit 1; }
import sys
p, a, b = sys.argv[1:]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1: sys.exit(1)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}
NEEDLE=""
case "${ARM:-}" in
    "") ;;
    nofit)   NEEDLE=long.inside; arm 'name._wide.width > name.limit ?' 'false ?' ;;
    slashed) NEEDLE=field.gpu;   arm 'plainZero: true' 'plainZero: false' ;;
    shift)   NEEDLE=field.cpu;   arm 'y: Math.round(name.cy - name._h / 2)' 'y: 6 + Math.round(name.cy - name._h / 2)' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
for b in "" 1; do mkdir -p "$W/b$b"; (cd "$SB" && env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE XDG_RUNTIME_DIR="$RT" SOLO="$b" SANDBOX="$SB" QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi OUT="$W/b$b" \
    NAMES='[{"cpu":"Ultra 9 185H","gpu":"RTX 4060","board":"BOARD-1"},{"cpu":"Ryzen Threadripper PRO 7995WX","gpu":"Radeon RX 7900M XTX","board":"LONG-BOARD-NAME-0001"},{"cpu":"","gpu":"","board":""}]' \
    timeout 30 quickshell -p tools/dev/qml/silicon_silk_probe.qml) > "$W/log$b" 2>&1 & done; wait
rl_has "$W/log" 'SILK RENDERED' && cp "$W/log1" "$W/log"     # (the first of the two that said nothing is what there is to tell)
if ! rl_has "$W/log" 'SILK RENDERED'; then
    KEEP=1
    [ -z "$NEEDLE" ] || { echo "ARM $ARM: the armed copy did not load -- it proves nothing"; exit 1; }
    rl_result SILICON-SILK "$W/log"; exit 1
fi
python3 - "$W" <<'PY' | tee "$W/judged" | grep -v RESULT
import sys
import numpy as np
from PIL import Image
sys.path.insert(0, "tools/silicon")
import make_silkscreen as ms

W, bad = sys.argv[1], 0
def check(name, ok, saw):
    global bad
    bad += 0 if ok else 1
    print("    %s %s: %s" % ("ok  " if ok else "FAIL", name, saw))

T = ms.PX_PER_MM
load = lambda p: np.asarray(Image.open(p).convert("RGB")).astype(int)
for G, D, on in ((ms.geometry(ms.GEOMS[0]), "b", ""), (ms.geometry(ms.GEOMS[1]), "b1", "solo.")):
    baked = load("%s/%s.png" % (ms.ASSETS, G["MASK"]))
    short, long_, none = (load("%s/%s/%d.png" % (W, D, i)) for i in range(3))
    check(on + "bare", (none == baked).all(), "no name leaves the baked mask as it is (%d texels differ)" % (none != baked).any(axis=2).sum())
    names = {"cpu": "ULTRA 9 185H", "gpu": "RTX 4060", "board": "BOARD-1"}
    rest = np.abs(short - baked).max(axis=2)
    over = np.abs(long_ - baked).max(axis=2)
    for p in G["PRINTS"]:
        m = 1.25
        x0, x1 = (int(round((p["x"] + s * (p["w"] / 2 + m) - G["BOARD"]["x0"]) * T)) for s in (-1, 1))
        z0, z1 = (int(round((p["z"] + s * (p["h"] / 2 + m) - G["BOARD"]["z0"]) * T)) for s in (-1, 1))
        worst = 0
        for c, (ch, (face, k, axes, _)) in enumerate(ms.FONTS.items()):
            if ch == "r" and p.get("sheetOnly"):
                continue
            S = ms.Sheet(G["BOARD"])
            S.text(ms.font_file(face), axes, k, dict(p, text=names[p["key"]], face="figures", plain_zero=ch == "r"))
            want = np.maximum(S.field(), baked[:, :, c])
            worst = max(worst, int(np.abs(want - short[:, :, c])[z0:z1, x0:x1].max()))
        # (8 levels are 0.06 mm: a quarter of a pixel at the popup's 1x)
        check(on + "field." + p["key"], worst <= 8, "at most %d of 255 levels from the script's field" % worst)
        # the ink (more than the half level) of the long name keeps inside the place
        ink = (long_[:, :, :2] > 128) & (baked[:, :, :2] <= 128)
        r = slice(int((p["z"] - 1.6 - G["BOARD"]["z0"]) * T), int((p["z"] + 1.6 - G["BOARD"]["z0"]) * T))
        xs = np.nonzero(ink[r, max(0, x0 - 40):x1 + 40].any(axis=(0, 2)))[0] + max(0, x0 - 40)
        lo, hi = xs.min() / T + G["BOARD"]["x0"], (xs.max() + 1) / T + G["BOARD"]["x0"]
        if p["key"] != "board":
            check(on + "long.inside", lo >= p["x"] - p["w"] / 2 - 0.3 and hi <= p["x"] + p["w"] / 2 + 0.3 and hi - lo > p["w"] * 0.8,
                  "%s: %.1f of the %.1f mm" % (p["key"], hi - lo, p["w"]))
        rest[z0 - 1:z1 + 2, x0 - 1:x1 + 2] = 0
        over[z0 - 1:z1 + 2, x0 - 1:x1 + 2] = 0
    check(on + "elsewhere", rest.max() == 0 and over.max() == 0, "nothing else on the mask has changed")
print("SILICON-SILK RESULT " + ("PASS" if bad == 0 else "FAIL (%d)" % bad))
PY
if [ -n "$NEEDLE" ]; then
    if grep -q "FAIL $NEEDLE" "$W/judged"; then echo "ARM $ARM: failed as it must ($NEEDLE)"; exit 0; fi
    echo "ARM $ARM: did NOT fail on $NEEDLE"; exit 1
fi
tail -1 "$W/judged" | grep RESULT || echo "SILICON-SILK RESULT FAIL (not judged)"
grep -q "RESULT PASS" "$W/judged"

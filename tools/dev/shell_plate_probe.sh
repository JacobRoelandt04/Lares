#!/usr/bin/env bash
# shell_plate_probe.sh -- a plate that floats outside the bars' field (ShellPlate: the OSD's, the toasts' and the password's pill) has the edge
# of a popup: tools/dev/qml/shell_plate_probe.qml, offscreen (QT_QUICK_BACKEND=rhi), in a sandbox copy. A real floating popup and a plate of
# its size on one ground; the band round both boxes (7 px in, 14 px out: surface, corners, ring, shadow) must be the same pixels.
#
#   tools/dev/shell_plate_probe.sh [OUT_DIR]     SHELLPLATE RESULT PASS | FAIL    light at scale 1, dark at 1.25 with a popup ratio of 1.35
#   ARM=<fault>    exits 0 when the fault is caught
#   ARM=noratio    the plate's edge grows with the pill's ratio        -> the 1.25 run red
#   ARM=noring     a plate has no ring                                 -> both red
#   ARM=nospread   the plate's shadow falls from its own edge          -> both red
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
mkdir -p "${SCRATCH:-/tmp}"
D="$(mktemp -d "${SCRATCH:-/tmp}/shp.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
OUT="${1:-$D/out}"
mkdir -p "$OUT"
F=modules/common/components/ShellPlate.qml A="" B="" RED=k1:
case "${ARM:-}" in
    "") ;;
    noratio)  RED=k125: A='Math.max(0.01, root.ratio)' B='1' ;;
    noring)   A='property real ring: ShellEdge.ring / root._r' B='property real ring: 0' ;;
    nospread) A='Qt.vector4d(ShellEdge.spread / root._r,' B='Qt.vector4d(0,' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
export SANDBOX="${SANDBOX:-/tmp/lares-sandbox-shell-plate}"
one() {  # <name> <mode> <k> <ratio>
    local d="$D/$1"
    mkdir -p "$d/config/theme" "$d/state" "$d/cache" "$d/rt"; chmod 700 "$d/rt"
    printf '{"theme":"eva","mode":"%s"}\n' "$2" > "$d/config/theme/state.json"
    echo "env HOME=$d XDG_RUNTIME_DIR=$d/rt XDG_CONFIG_HOME=$d/config XDG_STATE_HOME=$d/state XDG_CACHE_HOME=$d/cache QT_QPA_PLATFORM=offscreen" \
         "QT_QUICK_BACKEND=rhi WAYLAND_DISPLAY= HYPRLAND_INSTANCE_SIGNATURE= LARES_SLEEP_MONITOR=off OUT=$OUT/$1.png K=$3 RATIO=$4" \
         "timeout 90 quickshell -p tools/dev/qml/shell_plate_probe.qml > $D/$1.log 2>&1 &"
}
{
    [ -z "$A" ] || printf 'python3 - <<"PY" || exit 3\np = %s\ns = open(p).read()\na = %s\nassert s.count(a) == 1, "ARMLOST"\nopen(p, "w").write(s.replace(a, %s))\nPY\n' "'$F'" "'$A'" "'$B'"
    one k1 light 1 1
    one k125 dark 1.25 1.35
    echo wait
} > "$D/run.sh"
tools/dev/sandbox.sh bash "$D/run.sh" > "$D/log" 2>&1
grep -q ARMLOST "$D/log" && { echo "SHELLPLATE RESULT FAIL (ARM $ARM: its anchor is gone)"; exit 2; }
for n in k1 k125; do
    rl_has "$D/$n.log" 'SHP done' || { [ -f "$D/$n.log" ] || cp "$D/log" "$D/$n.log"; KEEP=1
        [ -z "$A" ] || echo "ARM $ARM: the armed copy did not load -- it proves nothing"
        rl_noresult SHELLPLATE "$D/$n.log"; exit 1; }
    rl_clean "$D/$n.log" | grep -a -o 'SHP boxes .*' | tail -1 > "$D/$n.boxes"
done
python3 - "$OUT" "$D" > "$D/verdict" <<'PY'
import sys
from PIL import Image
out, d = sys.argv[1:]
bad = 0
for name, k in (("k1", 1), ("k125", 1.25)):
    x, y, w, h, y2 = (float(v) for v in open(f"{d}/{name}.boxes").read().split()[2:])
    im = Image.open(f"{out}/{name}.png").convert("RGB"); px = im.load()
    ground = px[5, im.height - 5]
    dy = round(y2 - y)
    o, i = round(14 * k), round(7 * k)
    x0, y0, x1, y1 = round(x), round(y), round(x + w), round(y + h)
    worst, at, seen, n = 0, None, 0, 0
    for Y in range(max(0, y0 - o), y1 + o):
        for X in range(x0 - o, x1 + o):
            if x0 + i <= X < x1 - i and y0 + i <= Y < y1 - i:
                continue
            a, b = px[X, Y], px[X, Y + dy]
            e = max(abs(p - q) for p, q in zip(a, b))
            n += 1
            seen += a != ground
            if e > worst:
                worst, at = e, (X, Y, a, b)
    ok = worst <= 2 and seen > n // 3 and abs(y2 - y - dy) < 1e-3
    bad += not ok
    print(f"SHP {'ok  ' if ok else 'FAIL'} {name}: the plate's edge is the popup's (worst difference {worst} of 255{'' if worst < 3 else ' at %s: popup %s, plate %s' % (at[:2], at[2], at[3])}; {n} px, {seen} of them drawn)")
print(f"SHELLPLATE RESULT {'FAIL' if bad else 'PASS'} ({2 - bad}/2)")
PY
cat "$D/verdict"
if [ -z "$A" ]; then grep -q 'SHELLPLATE RESULT PASS' "$D/verdict"; exit; fi
grep -q "SHP FAIL $RED" "$D/verdict" && { echo "ARM $ARM: failed as it must (SHP FAIL $RED)"; exit 0; }
echo "ARM $ARM: DID NOT FAIL -- 'SHP FAIL $RED' did not show"
exit 1

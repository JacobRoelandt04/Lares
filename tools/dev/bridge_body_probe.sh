#!/usr/bin/env bash
# bridge_body_probe.sh -- the bridge's phone body, held to its rules.
#
#   tools/dev/bridge_body_probe.sh [outdir]        offscreen (desktop GL, GLSL 120: the gates' context), scales 1, 1.25, 1.5625
#   SHIM=1 LOCK_ENV=<name> tools/dev/bridge_body_probe.sh   the NVIDIA path on this machine's Mesa: in the nested Hyprland with
#                                                  tools/dev/egl_nvidia_shim.c preloaded, so Qt takes OpenGL ES as in dGPU-only mode
#   ARM=<name|all>   hidden | nosnap | nogrid | nomatrix | nocache | leftclock   (offscreen)   novert (SHIM=1 only)
#   SCALES="1.25"    only these;   KEEP=1 keeps a SHIM run's nested Hyprland up
#   ends in BRIDGE_BODY RESULT PASS|FAIL
#
# WHAT IS JUDGED, per scale, on the real PhoneStage with a flat colour on each face (tools/dev/qml/bridge_body_probe.qml):
#   ink       the body itself draws (a comparison of two empty pictures passes anything)
#   same      the cached layer at rest and the body drawn live at the same pose are one picture, within 3 levels
#   edges     at rest the display's four straight edges are whole pixels: border, then face, nothing between -- with
#             the stage standing at OFFSET (default "10.3 7.7" design px: a corner between two device pixels, as a
#             popup's is), in the cached picture and in the live one
#   aligned   at every pose of a turn no pixel of a face touches the ground (a face that left its glass, or a body cut
#             off at the stage's edge with its face standing past the cut: the turning phone must stay inside the
#             stage) and the ground shows nowhere inside the body (a hole the face does not fill); never blank
#   back      after a real turn to the back the back's face is up and the front's is not drawn
#   still     at rest, with something else animating in the window, the body stays its cached picture and none of
#             its uniforms changes
# and the same again for a body that LIES (QUARTER=1: Android's rotation 1, a quarter anti-clockwise; the stage 664 x 342 at
# scales LYING="1.25" by default), plus:
#   roll      the body rolled upright on a slowed clock: at every picture of the roll its face is on its glass, no hole is
#             unfilled and the phone stays inside the stage's box of the moment (it shrinks to fit, never cut off)
#   landed    the roll landed: the upright picture is the picture of a body that never lay (the rest of the upright run), within
#             3 levels -- the face laid out again, untransformed
# and, for the body that stands for any phone (SKINS.generic, its height from the phone's own screen):
#   fit       drawn for a 16:9, a 20:9 and a 22:9 screen the body has that height, its cameras are round and stand where they stand
#             on the 20:9 one, counted from the head (the textures are read from each end, never stretched). ARM stretched.
# ARM noroll (the roll's turn left out of the body's axes: the faces turn, the body does not: roll), nofit (the phone not fitted
# to the box mid-roll: roll), nocable (the cable at opacity 0: cable).
# ARMS (each in a fresh sandbox copy; each must fail its own check): hidden (the body at opacity 0: ink), nosnap (the
# geometry not snapped to device pixels: edges), nogrid (the stage's content not moved onto the device grid: edges), nomatrix (the faces not carried by the turning body: aligned), nocache
# (the body never a layer: still), leftclock (a uniform left animating at rest: still), nocable (the cable at opacity 0: cable), novert (under SHIM: the body
# without its own vertex stage links at GLSL ES 1.00 and draws nothing: ink).
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=BRIDGE_BODY
ARMS="hidden nosnap nogrid nomatrix nocache leftclock noroll nofit stretched nocable"
if [ -e .git ] && [ -z "${BBP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-bridge-body}"
    mkdir -p "$SCRATCH"
    plat=offscreen
    [ -n "${SHIM:-}" ] && plat=wayland
    run_inner() {
        env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
            QT_QPA_PLATFORM=$plat BBP_INNER=1 BBP_OUTARG="${1:-}" bash tools/dev/bridge_body_probe.sh "$@"
    }
    if [ "${ARM:-}" = all ]; then
        bad=0
        for a in $ARMS; do
            out=$(ARM=$a SCALES="${SCALES:-1.25}" run_inner "$SCRATCH/arm-$a" 2>&1)
            last=$(printf '%s\n' "$out" | grep -a "^$NAME RESULT" | tail -1)
            want=$(printf '%s\n' "$out" | grep -a -c "^  FAIL ${a_check:-}" || true)
            case "$a" in hidden) need="ink" ;; nosnap | nogrid) need="edges" ;; nomatrix) need="aligned" ;; noroll | nofit) need="roll" ;; stretched) need="fit" ;; nocable) need="cable" ;; *) need="still" ;; esac
            if printf '%s\n' "$last" | grep -q "RESULT FAIL" && printf '%s\n' "$out" | grep -a -q "^  FAIL $need"; then
                echo "  arm $a: failed as it must ($need)"
            else
                echo "  arm $a: DID NOT BITE -- $last"
                printf '%s\n' "$out" | tail -12 | sed 's/^/      /'
                bad=1
            fi
        done
        [ "$bad" = 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
        echo "$NAME ARMS FAIL"; exit 1
    fi
    run_inner "$@"
    exit $?
fi
. tools/dev/result_lib.sh
ROOT=$(pwd)
OUT="${BBP_OUTARG:-${1:-${SCRATCH:-/tmp}/bridge-body-probe}}"
mkdir -p "$OUT"
mode=offscreen
[ -n "${SHIM:-}" ] && mode=shim

# ---- arms: the fault goes into this sandbox copy (a copy has no .git), never the tree
arm_patch() {  # <file> <anchor> <replacement>
    python3 - "$1" "$2" "$3" <<'PY' || { echo "$NAME RESULT FAIL (arm anchor: $1)"; exit 2; }
import sys
p, a, b = sys.argv[1:4]
s = open(p).read()
if s.count(a) != 1:
    sys.exit("anchor matches %d times: %r" % (s.count(a), a))
open(p, "w").write(s.replace(a, b))
PY
}
if [ -n "${ARM:-}" ]; then
    [ -e .git ] && { echo "$NAME RESULT FAIL (ARM in a git tree)"; exit 2; }
    case "$ARM" in
        hidden)    arm_patch modules/bridge/body/BodyLayer.qml $'    id: fx\n' $'    id: fx\n    opacity: 0\n' ;;
        nosnap)    arm_patch modules/bridge/body/BodyGeometry.js $'function _snap(v, rs) {\n    return Math.round(v * rs) / rs;' $'function _snap(v, rs) {\n    return v + 0.37 / rs;' ;;
        nogrid)    arm_patch modules/bridge/body/PhoneStage.qml $'        x: stage._gx\n        y: stage._gy\n' '' ;;
        nomatrix)  arm_patch modules/bridge/body/PhoneStage.qml 'matrix: stage._moving ? stage._matrix(frontHost, false) : stage._still' 'matrix: stage._still' ;;
        nocache)   arm_patch modules/bridge/body/PhoneStage.qml 'cached: !(stage._moving || stage._lit)' 'cached: false' ;;
        noroll)    arm_patch modules/bridge/body/PhoneStage.qml 'Geo.basis(stage._turn, stage._nodNow, stage._rollDeg) : stage._restAxes' 'Geo.basis(stage._turn, stage._nodNow, Geo.rollOf(stage.faceQuarter)) : stage._restAxes' ;;
        nofit)     arm_patch modules/bridge/body/PhoneStage.qml 'const k = Math.min(1, (W - mW)' 'const k = 1 || Math.min(1, (W - mW)' ;;
        stretched) arm_patch modules/bridge/body/BodyLayer.qml 'fx.filmValleyGain, fx.lay.fit)' 'fx.filmValleyGain, 0)' ;;
        nocable)   arm_patch modules/bridge/body/CableStub.qml 'opacity: Math.pow(Math.max(0, Math.min(1, stub.seat)), 1.25)' 'opacity: 0' ;;
        leftclock) arm_patch modules/bridge/body/BodyLayer.qml $'    id: fx\n' $'    id: fx\n    NumberAnimation on lightSlideX { from: 0; to: 0.2; duration: 500; loops: Animation.Infinite }\n' ;;
        novert)    [ -n "${SHIM:-}" ] || echo "(ARM=novert only bites under SHIM=1: a desktop context never links the ES 1.00 variant)"
                   arm_patch modules/bridge/body/BodyLayer.qml $'    vertexShader: Qt.resolvedUrl("../shaders/bridge_body.vert.qsb")\n' '' ;;
        *) echo "unknown ARM=$ARM ($ARMS novert)"; exit 2 ;;
    esac
fi

mkdir -p "$OUT/cfg/theme" "$OUT/state" "$OUT/cache"
printf '{"theme":"eva","mode":"%s"}\n' "${MODE:-light}" > "$OUT/cfg/theme/state.json"

shim=""
if [ "$mode" = shim ]; then
    cc -shared -fPIC -O2 -o "$OUT/egl_nvidia_shim.so" tools/dev/egl_nvidia_shim.c -ldl || { echo "$NAME RESULT FAIL (shim build)"; exit 1; }
    shim="LD_PRELOAD=$OUT/egl_nvidia_shim.so"
    : "${LOCK_ENV:?SHIM=1 needs LOCK_ENV=<name of at most 12 characters>}"
    started_env=0
    if ! tools/dev/lock_env.sh status | grep -q " up:"; then
        tools/dev/lock_env.sh up > "$OUT/lock_env_up.log" 2>&1 || { cat "$OUT/lock_env_up.log"; echo "$NAME RESULT FAIL (lock_env up)"; exit 1; }
        started_env=1
    fi
    cleanup() { [ "$started_env" = 1 ] && [ -z "${KEEP:-}" ] && tools/dev/lock_env.sh down > /dev/null 2>&1; }
    trap cleanup EXIT
fi
PROBE_QML="$ROOT/tools/dev/qml/bridge_body_probe.qml"

SCALES="${SCALES:-1 1.25 1.5625}"
[ "$mode" = shim ] && SCALES="${SCALES_SHIM:-1}"
LYING="${LYING-1.25}"
[ "$mode" = shim ] && LYING=""
# the lying leg needs the upright picture of its scale to judge the landing
legs=""
for sc in $SCALES; do legs="$legs s$sc"; done
for sc in $LYING; do
    case " $SCALES " in *" $sc "*) ;; *) legs="$legs s$sc" ;; esac
    legs="$legs q$sc"
done
for leg in $legs; do
    sc=${leg#?}
    q=""
    [ "${leg%"$sc"}" = q ] && q=1
    d="$OUT/$leg"
    rm -rf "$d"; mkdir -p "$d"
    case "$mode" in
        offscreen) env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QSG_INFO=1 XDG_CONFIG_HOME="$OUT/cfg" XDG_STATE_HOME="$OUT/state" \
                       XDG_CACHE_HOME="$OUT/cache" OUTDIR="$d" SCALE="$sc" POSES="${POSES:-}" SKIN="${SKIN:-}" OFFSET="${OFFSET:-10.3 7.7}" QUARTER="$q" \
                       timeout 240 quickshell -n -p tools/dev/qml/bridge_body_probe.qml > "$d/log" 2>&1 & ;;
        shim)      tools/dev/lock_env.sh run env $shim QSG_INFO=1 OUTDIR="$d" SCALE="$sc" POSES="${POSES:-}" SKIN="${SKIN:-}" OFFSET="${OFFSET:-10.3 7.7}" \
                       timeout 180 quickshell -n -p "$PROBE_QML" > "$d/log" 2>&1 & ;;
    esac
    pid=$!
    wait "$pid"
    if ! rl_clean "$d/log" | grep -a -q "BBP done"; then
        [ -n "${ARM:-}" ] && echo "ARM $ARM: the armed copy did not load -- it proves nothing ($d/log)"
        cp "$d/log" "${SCRATCH:-/tmp}/bridge-body-probe-noresult.log" 2> /dev/null
        echo "$NAME RESULT FAIL (no result: ${SCRATCH:-/tmp}/bridge-body-probe-noresult.log)"; exit 1
    fi
    rl_clean "$d/log" > "$d/clean.log"
done
if [ "$mode" = offscreen ] && { [ -z "${ARM:-}" ] || [ "$ARM" = stretched ]; }; then
    for a in 1.5 2.2222 2.4444; do
        BBS_INNER=1 BBS_OUTARG="$OUT/fit" NAME="fit-$a" POSES=0.5 SKIN=generic ASPECT=$a SCALE=1.25 MODE=light bash tools/dev/bridge_body_sheet.sh > "$OUT/fit-$a.txt" 2>&1
    done
fi
if [ "$mode" = offscreen ] && { [ -z "${ARM:-}" ] || [ "$ARM" = nocable ]; }; then
    BBS_INNER=1 BBS_OUTARG="$OUT/cable" NAME="cable" POSES="-1 0.14" SKIN=redmagic-10s-pro-moonlight SCALE=1.25 MODE=light bash tools/dev/bridge_body_sheet.sh > "$OUT/cable.txt" 2>&1
fi
first="$OUT/$(echo $legs | cut -d' ' -f1)/clean.log"
echo "  context: $(grep -a -o 'OpenGL VENDOR: .*' "$first" | head -1) [mode=$mode]"
warn=$(cat "$OUT"/s*/clean.log | grep -a -E "WARN|ERROR" | grep -a -i -E "bridge|ShaderEffect|shader|PhoneStage|BodyLayer|CableStub" | head -5)

python3 -B - "$OUT" "$legs" "${ARM:-}" "$warn" <<'PY'
import math, os, re, sys
import numpy as np
from PIL import Image
from scipy import ndimage
out, legs, arm, warn = sys.argv[1], sys.argv[2].split(), sys.argv[3], sys.argv[4]
scales = legs
bad = []
def say(ok, check, text):
    print("  %s %s  %s" % ("ok  " if ok else "FAIL", check, text))
    if not ok:
        bad.append(check)
def load(d, name):
    p = os.path.join(d, name + ".png")
    if not os.path.exists(p):
        return None
    im = Image.open(p).convert("RGBA")
    bg = Image.new("RGBA", im.size, (0, 255, 0, 255))
    return np.asarray(Image.alpha_composite(bg, im).convert("RGB")).astype(np.int16)
# A skin with a slim border round its display (the iPhone's 1.4 mm against the REDMAGIC's 2.2) has less body in the
# front's picture, and its far border closes under two pixels a little sooner in a turn.
SLIM = os.environ.get("SKIN", "") == "iphone-18-pro"
INK = 0.03 if SLIM else 0.05
EDGE_ON = 0.50 if SLIM else 0.42
def classes(a):
    r, g, b = a[:, :, 0], a[:, :, 1], a[:, :, 2]
    ground = (g > 200) & (r < 70) & (b < 70)
    front = (r > 170) & (b > 170) & (g < 150) & (np.abs(r - b) < 60)      # magenta, with the glass's glare over it
    back = (r > 200) & (g > 90) & (g < 175) & (b < 80)                    # orange
    return ground, front, back
for leg in legs:
    d = os.path.join(out, leg)
    lying = leg[0] == "q"
    sc = leg[1:] + (" lying" if lying else "")
    log = open(os.path.join(d, "clean.log"), errors="replace").read()
    rest, live = load(d, "rest"), load(d, "live0")
    if rest is None or live is None:
        say(False, "ink", "scale %s: no rest / live0 picture" % sc)
        continue
    ground, front, back = classes(rest)
    body = ~ground & ~front & ~back
    share = body.mean()
    ink = INK * (0.4 if lying else 1)       # the lying sheet is 664 x 664 with the phone in its top half
    say(share > ink, "ink", "scale %s: the body covers %.3f of the picture (needs > %.3f)" % (sc, share, ink))
    # ---- same: the cached layer and the live body
    diff = np.abs(rest - live).max(axis=2)
    over = int((diff > 3).sum())
    say(over == 0, "same", "scale %s: cached vs live at rest: %d px over 3 levels (worst %d)" % (sc, over, int(diff.max())))
    # ---- edges: border, then face, nothing between, on the four straight edges of the display
    h, w = rest.shape[:2]
    mixed = []
    def cross(line, what):
        r, g, b = line[:, 0], line[:, 1], line[:, 2]
        face = (r > 170) & (b > 170) & (g < 150)
        idx = np.nonzero(face)[0]
        if len(idx) == 0:
            mixed.append(what + ": no face on this line")
            return
        for edge, i, j in ((" start", idx[0] - 1, idx[0]), (" end", idx[-1] + 1, idx[-1])):
            px, fx = line[i], line[j]
            if int(px.max()) > 96:                    # the border is black glass: a brighter pixel is a half-covered one
                mixed.append("%s%s at %d: border rgb %s" % (what, edge, i, tuple(int(v) for v in px)))
            if int(min(fx[0], fx[2])) < 246:          # and the face's own first pixel is all face
                mixed.append("%s%s at %d: face rgb %s" % (what, edge, j, tuple(int(v) for v in fx)))
    fy, fx = np.nonzero(front)
    if len(fy) == 0:
        mixed.append("no face in the rest picture")
    else:
        # in the cached picture AND in the live one: a layer is shown at the nearest pixel, so content that is off the
        # glass's grid is still crisp in it (only shifted) and soft only when the body is traced into the window
        cross(rest[int(np.median(fy)), :, :], "row")
        cross(rest[:, int(np.median(fx)), :], "column")
        cross(live[int(np.median(fy)), :, :], "live row")
        cross(live[:, int(np.median(fx)), :], "live column")
    say(not mixed, "edges", "scale %s: %s" % (sc, "the display's edges are whole pixels" if not mixed else "; ".join(mixed)))
    # ---- aligned: every pose of the turn
    poses = sorted(f[:-4] for f in os.listdir(d) if re.match(r"pose_\d+\.png$", f))
    pins = {m.group(1): float(m.group(2)) for m in re.finditer(r"BBP grab (\S+) saved pin=(-?[0-9.]+)", log)}
    touching, holes, blank, worst, judged = 0, 0, [], "", 0
    near = ndimage.generate_binary_structure(2, 2)
    for name in poses + ["back"]:
        a = load(d, name)
        if a is None:
            blank.append(name + " (no picture)")
            continue
        ground, front, back = classes(a)
        body = ~ground & ~front & ~back
        if body.mean() < 0.012:
            blank.append("%s (%.4f)" % (name, body.mean()))
        # nearly edge-on a face is a sliver whose rim is thinner than a pixel: it lies AT the silhouette by geometry
        # (and the display has closed to a mirror there). Those poses are judged for blankness only.
        turn = pins.get(name, 0.5)
        if turn >= 0 and abs(math.cos(2 * math.pi * turn)) < EDGE_ON:
            continue
        judged += 1
        grown = ndimage.binary_dilation(ground, structure=near, iterations=2)
        t = int((grown & (front | back)).sum())
        lab, n = ndimage.label(ground)
        edge = set(np.unique(np.concatenate([lab[0, :], lab[-1, :], lab[:, 0], lab[:, -1]])))
        hole = sum(int((lab == i).sum()) for i in range(1, n + 1) if i not in edge)
        if t + hole > 0 and not worst:
            worst = "%s: %d face px at the ground, %d ground px inside the body" % (name, t, hole)
        touching += t
        holes += hole
    say(judged >= 6 and touching == 0 and holes == 0 and not blank, "aligned",
        "scale %s: %d poses, %d judged for place; %s%s" % (sc, len(poses), judged, worst or "each face on its glass, no hole unfilled",
                                      ("; blank: " + ", ".join(blank)) if blank else ""))
    # ---- roll / landed: the lying leg rolled upright
    if lying:
        f = float(leg[1:])
        frames = sorted(n[:-4] for n in os.listdir(d) if re.match(r"roll_\d+\.png$", n))
        boxes = {m.group(1): [float(v) for v in m.group(2).split(",")] for m in re.finditer(r"BBP grab (roll_\d+) saved pin=-1 box=([0-9.,-]+)", log)}
        offs = [float(v) for v in (os.environ.get("OFFSET") or "10.3 7.7").split()]
        rbad = []
        for name in frames:
            a = load(d, name)
            ground, front, back = classes(a)
            body = ~ground & ~front & ~back
            grown = ndimage.binary_dilation(ground, structure=near, iterations=2)
            t = int((grown & (front | back)).sum())
            lab, n = ndimage.label(ground)
            edge = set(np.unique(np.concatenate([lab[0, :], lab[-1, :], lab[:, 0], lab[:, -1]])))
            hole = sum(int((lab == i).sum()) for i in range(1, n + 1) if i not in edge)
            ys, xs = np.nonzero(~ground)
            bx = boxes.get(name)
            out_px = 0
            if bx is not None and len(xs):
                # the stage's box at the request, grown by 4 px (the grab lands a frame or two later, the box moves a little a frame)
                x0, y0 = (offs[0] + bx[2]) * f - 4 * f, (offs[1] + bx[3]) * f - 4 * f
                x1, y1 = x0 + (bx[0] + 8) * f, y0 + (bx[1] + 8) * f
                out_px = int(((xs < x0) | (xs >= x1) | (ys < y0) | (ys >= y1)).sum())
            if body.mean() < 0.01 or t or hole or out_px or bx is None:
                rbad.append("%s: %d face px at the ground, %d ground px inside, %d px outside the box%s" % (name, t, hole, out_px, "" if bx else " (no box)"))
        say(len(frames) >= 4 and not rbad, "roll", "scale %s: %d pictures of the roll; %s" % (sc, len(frames), "; ".join(rbad[:3]) or "each face on its glass, inside the box"))
        up = load(d, "upright")
        ref = load(os.path.join(out, "s" + leg[1:]), "rest")
        if up is None or ref is None:
            say(False, "landed", "scale %s: no upright picture (%s)" % (sc, "upright" if up is None else "the upright run's rest"))
        else:
            hh, ww = ref.shape[:2]
            crop = up[:hh, :ww]
            dd = np.abs(crop - ref).max(axis=2)
            rest_ok = up.shape[1] <= ww + 2 or int((up[:, ww + 2:] != np.array([0, 255, 0])).any(axis=2).sum()) == 0
            over = int((dd > 3).sum())
            say(over == 0 and rest_ok, "landed", "scale %s: landed upright vs never lying: %d px over 3 levels (worst %d)%s" % (sc, over, int(dd.max()), "" if rest_ok else "; ink right of the upright stage"))
    # ---- back
    a = load(d, "back")
    if a is None:
        say(False, "back", "scale %s: no picture after the turn" % sc)
    else:
        ground, front, back = classes(a)
        say(back.mean() > (0.06 if lying else 0.15) and front.sum() == 0 and "grab back saved" in log and "face=back" in log.split("grab back")[-1],
            "back", "scale %s: the back's face covers %.3f, the front's %d px" % (sc, back.mean(), int(front.sum())))
    # ---- still
    m = re.search(r"BBP still cached=(\w+) changes=(\d+) wentLive=(\d+) atRest=(\w+)", log)
    ok = bool(m) and m.group(1) == "true" and m.group(2) == "0" and m.group(3) == "0" and m.group(4) == "true"
    say(ok, "still", "scale %s: %s" % (sc, m.group(0)[4:] if m else "no reading (" + (re.search(r"BBP still FAIL.*", log) or re.search("", "")).group(0) + ")"))
# ---- fit: the body for any phone, at three screens' shapes. On the picture of its back: the outline's height over its width, and the
# two black panes (round; the first one's middle this far from the head, in body widths)
if arm in ("", "stretched") and os.path.isdir(os.path.join(out, "fit")):
    seen, fbad = {}, []
    for a in ("1.5", "2.2222", "2.4444"):
        p = os.path.join(out, "fit", "fit-%s.png" % a)
        if not os.path.exists(p):
            fbad.append("%s: no picture" % a)
            continue
        im = np.asarray(Image.open(p).convert("RGB")).astype(int)
        frame = np.abs(im - im[2, 2]).max(axis=2) > 40
        cols, rows = np.nonzero(frame.mean(axis=0) > 0.3)[0], np.nonzero(frame.mean(axis=1) > 0.3)[0]
        wide, tall = cols[-1] - cols[0] + 1, rows[-1] - rows[0] + 1
        lab, n = ndimage.label(im.max(axis=2) < 70)
        panes = []
        for sl in ndimage.find_objects(lab):
            ph, pw = sl[0].stop - sl[0].start, sl[1].stop - sl[1].start
            if ph * pw > 1500:
                panes.append((sl[0].start + ph / 2 - rows[0], pw / ph))
        if len(panes) != 2:
            fbad.append("%s: %d camera panes" % (a, len(panes)))
            continue
        seen[a] = (tall / wide, panes[0][0] / wide, panes[1][0] / wide)
        want = (67.5 * max(16 / 9, float(a)) + 4) / 71.5
        if abs(tall / wide - want) > 0.03:
            fbad.append("%s: %.3f times as long as wide, want %.3f" % (a, tall / wide, want))
        if any(abs(r - 1) > 0.05 for _, r in panes):
            fbad.append("%s: a camera is not round (%s)" % (a, " ".join("%.2f" % r for _, r in panes)))
    ref = seen.get("2.2222")
    for a, v in seen.items():
        if ref and max(abs(v[1] - ref[1]), abs(v[2] - ref[2])) > 0.012:
            fbad.append("%s: the cameras stand %.3f / %.3f widths from the head, at 20:9 %.3f / %.3f" % (a, v[1], v[2], ref[1], ref[2]))
    say(not fbad and len(seen) == 3, "fit", "; ".join(fbad) or "three screens' shapes: " + ", ".join("%s %.2f long" % (k, v[0]) for k, v in seen.items()) + "; round cameras, the same way from the head")
# ---- cable: 90-degree cable drawn at rest across elbow/barrel, cableguard and braided cord; fades before left edge; unplugged during a turn
if arm in ("", "nocable") and os.path.isdir(os.path.join(out, "cable")):
    cp = os.path.join(out, "cable", "cable.png")
    cbad = []
    if not os.path.exists(cp):
        cbad.append("no cable picture")
    else:
        im = np.asarray(Image.open(cp).convert("RGB")).astype(int)
        bg = im[2, 2]
        ink = np.abs(im - bg).max(axis=2) > 40
        # cell 0 (x 0..427, rest, cx ~213) and cell 1 (x 427..855, turning at 0.14, cx ~640) at scale 1.25 (h = 830)
        cw = im.shape[1] // 2
        cx0 = cw // 2
        house = ink[798:824, cx0 - 64:cx0 + 22].mean()
        guard = ink[802:821, cx0 - 101:cx0 - 67].mean()
        cord_ink = ink[803:819, cx0 - 134:cx0 - 105]
        cord = cord_ink.mean()
        cord_std = float(im[803:819, cx0 - 134:cx0 - 105][cord_ink].std()) if cord_ink.any() else 0.0
        edge_fade = ink[794:, :22].mean()
        turn_cable = ink[798:825, cw + 60:cw + 240].mean()
        if house < 0.55:
            cbad.append("elbow/barrel ink %.2f < 0.55" % house)
        if guard < 0.45:
            cbad.append("cableguard ink %.2f < 0.45" % guard)
        if cord < 0.45 or cord_std < 8.0:
            cbad.append("braided cord ink %.2f (std %.1f)" % (cord, cord_std))
        if edge_fade > 0.02:
            cbad.append("cable did not fade out before left edge (ink %.2f)" % edge_fade)
        if turn_cable > 0.02:
            cbad.append("cable did not unplug while turning (ink %.2f)" % turn_cable)
        say(not cbad, "cable", "; ".join(cbad) or "barrel %.2f, guard %.2f, braided cord %.2f (weave std %.1f), edge %.3f, turning %.3f" % (house, guard, cord, cord_std, edge_fade, turn_cable))
if warn:
    say(False, "log", "warnings: " + warn.replace("\n", " | ")[:300])
if bad:
    print("BRIDGE_BODY RESULT FAIL (%s%s)" % ("ARM " + arm + ": " if arm else "", " ".join(sorted(set(bad)))))
    sys.exit(1)
print("BRIDGE_BODY RESULT PASS (%s%d legs: %s)" % ("ARM " + arm + ": " if arm else "", len(legs), " ".join(legs)))
PY

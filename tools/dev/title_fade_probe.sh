#!/usr/bin/env bash
# title_fade_probe.sh -- a cut window title's end fade covers what its clip lets through, to the device pixel
# (feedback/window+tray.md "Truncation fadout can sometimes misalign": one device column of an `n`, at full ink, stood past the
# fade's opaque end on the user's laptop: Hyprland scale 1.25 under the frame's 1.25).
#
#   tools/dev/title_fade_probe.sh [outdir]      TITLE_FADE RESULT PASS | FAIL (<n> of <m> cells leak)
#   PHASES=<n>                                  the sweep: the title's right end at n device-pixel phases (default 64)
#   SCALE=<s>                                   the frame scale (1.25, the user's `scale.global`)
#   OFFSCREEN=1                                 offscreen with QT_SCALE_FACTOR=1.25 and a grab instead of the nested screen:
#                                               quick, and BLIND to the fault (the grab path rounds the clip the band's way)
#   ARM=noseal                                  the band's seal is 0 again (TextMorph, in the sandbox copy): every cell must go
#                                               red on its SEAL line; prints "ARM noseal: failed as it must" and exits 0, or DID NOT
#                                               FAIL, 1
#
# WHAT IT MEASURES (tools/dev/qml/title_fade_probe.qml, judged by tools/dev/title_fade.py): a TextMorph cut at the bar's 360
# with MAGENTA ink on a dark ground, in a cell per phase: the band's opaque end runs at least one device px past the clip (THE
# SEAL, TextMorph._seal), and every pixel from the band's last device column on is ground.
# NOT REPRODUCED HERE: the user's slit itself. TextMorph alone, offscreen and in a real nested window, at every phase (exact
# half-pixel ties included), never left a column past its band; the fault on the desktop comes from something around the
# title in the real bar that this harness does not have. The seal covers a clip up to a device px past the band whatever the
# cause; the pixel half of this gate is the regression check that the seal draws nothing visible.
# Default: a real window in a nested Hyprland (tools/dev/lock_env.sh, LOCK_ENV titlefade, LOCK-1 at scale 1.25), shot by grim.
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
. tools/dev/result_lib.sh
OUT="${1:-$(mktemp -d "${SCRATCH:-/tmp}/titlefade.XXXXXX")}"
mkdir -p "$OUT/cfg/theme" "$OUT/state" "$OUT/cache"
printf '{"theme":"eva","mode":"dark"}\n' > "$OUT/cfg/theme/state.json"
SCALE="${SCALE:-1.25}"
PHASES="${PHASES:-64}"
SB="${SANDBOX:-/tmp/lares-sbx-titlefade}"
ARMCMD=""
case "${ARM:-}" in
    "") ;;
    noseal) ARMCMD="sed -i 's|readonly property real _seal: 1 / Math.max(0.25, root.renderScale)|readonly property real _seal: 0|' modules/windowtray/TextMorph.qml && grep -q 'readonly property real _seal: 0\$' modules/windowtray/TextMorph.qml || { echo 'ARM noseal: the anchor is gone'; exit 3; }" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

(SANDBOX="$SB" tools/dev/sandbox.sh true) > /dev/null || { echo "TITLE_FADE RESULT FAIL (no sandbox)"; exit 1; }
if [ -n "$ARMCMD" ]; then (cd "$SB" && bash -c "$ARMCMD") || { echo "TITLE_FADE RESULT FAIL (the arm's anchor is gone)"; exit 1; }; fi
log="$OUT/title.log"; png="$OUT/title.png"; origin="0,0"
if [ -n "${OFFSCREEN:-}" ]; then
    (cd "$SB" && env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QT_SCALE_FACTOR=1.25 QT_QPA_PLATFORMTHEME= \
        XDG_CONFIG_HOME="$OUT/cfg" XDG_STATE_HOME="$OUT/state" XDG_CACHE_HOME="$OUT/cache" SCALE="$SCALE" PHASES="$PHASES" OUT="$png" \
        timeout 90 quickshell -p tools/dev/qml/title_fade_probe.qml) > "$log" 2>&1
else
    E="$ROOT/tools/dev/lock_env.sh"
    export LOCK_ENV="${LOCK_ENV:-titlefade}"
    up=0
    if ! "$E" status | grep -q " up:"; then "$E" up > "$OUT/env.log" 2>&1 || { cat "$OUT/env.log"; echo "TITLE_FADE RESULT FAIL (the nested env did not come up)"; exit 1; }; up=1; fi
    "$E" hyprctl eval 'hl.monitor({ output = "LOCK-1", mode = "2880x3240@60", position = "0x0", scale = 1.25 })' > /dev/null
    "$E" run env MODE=hold SCALE="$SCALE" PHASES="$PHASES" XDG_CONFIG_HOME="$OUT/cfg" XDG_STATE_HOME="$OUT/state" XDG_CACHE_HOME="$OUT/cache" \
        quickshell -p "$SB/tools/dev/qml/title_fade_probe.qml" > "$log" 2>&1 &
    pid=$!
    for _ in $(seq 1 300); do rl_has "$log" "READY" && break; kill -0 $pid 2> /dev/null || break; sleep 0.2; done
    if rl_has "$log" "READY"; then
        sleep 0.6      # the READY frame is presented
        "$E" shot "$png"
    fi
    kill $pid 2> /dev/null; wait $pid 2> /dev/null
    [ "$up" = 1 ] && [ -z "${KEEP:-}" ] && "$E" down > /dev/null 2>&1
    if [ -s "$png" ]; then
        # the window's origin: the corner marker (8 x 8 logical, green)
        origin=$(python3 - "$png" <<'PY'
import sys
from PIL import Image
import numpy as np
Image.MAX_IMAGE_PIXELS = None
a = np.array(Image.open(sys.argv[1]).convert("RGB").crop((0, 0, 600, 600))).astype(int)
g = np.argwhere((a[:, :, 1] > 200) & (a[:, :, 0] < 80) & (a[:, :, 2] < 80))
y1, x1 = g.max(axis=0)
print("%d,%d" % (x1 + 1 - 10, y1 + 1 - 10))
PY
) || origin=""
    fi
fi
if [ ! -s "$png" ] || [ -z "$origin" ]; then
    rl_noresult TITLE_FADE "$log"
    exit 1
fi
rl_clean "$log" > "$log.clean"
python3 tools/dev/title_fade.py "$log.clean" "$png" --origin "$origin" > "$OUT/judge" 2>&1; jrc=$?
grep -E "^TF " "$OUT/judge" | head -12
verdict=$(tail -1 "$OUT/judge")
if [ -n "${ARM:-}" ]; then
    if grep -qE "^TF (LEAK|SEAL)" "$OUT/judge"; then echo "ARM $ARM: failed as it must ($(grep -cE '^TF (LEAK|SEAL)' "$OUT/judge") cells red)"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- $verdict"; exit 1
fi
echo "$verdict"
[ "$jrc" -eq 0 ] && exit 0 || exit 1

#!/usr/bin/env bash
# ltop_style_grab.sh -- the two ltop STYLE stills (mockups/ltop_style_dense.qml, mockups/ltop_style_skeuo.qml), the stage
# alone (SHEET_GRAB, zoom 1), light and dark, plus one labelled sheet. A logs dir keeps each run's output.
#
#   tools/dev/ltop_style_grab.sh [outdir]        default ~/.cache/lares/ltop_style
#   ZOOM=1.25 tools/dev/ltop_style_grab.sh       the stage at a ratio (the user's 1.25)
#
# Offscreen in the sandbox copy with a private config / state / cache home (the theme mode is seeded per cell; the user's
# own state is never touched). Ends in one LTOP_STYLE RESULT line.
set -u
cd "$(dirname "$0")/../.." || exit 1
OUT="${1:-$HOME/.cache/lares/ltop_style}"
mkdir -p "$OUT/logs"
ZOOM="${ZOOM:-1}"
fail=0
for style in dense skeuo; do
    for mode in light dark; do
        png="$OUT/${style}_${mode}.png"; log="$OUT/logs/${style}_${mode}.log"
        rm -f "$png"
        tools/dev/sandbox.sh bash -c "P=\$(mktemp -d /tmp/ltsg.XXXXXX); mkdir -p \$P/config/theme \$P/state \$P/cache
            printf '{\"theme\":\"eva\",\"mode\":\"$mode\"}\n' > \$P/config/theme/state.json
            env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QML_DISABLE_DISTANCEFIELD=1 \
                XDG_CONFIG_HOME=\$P/config XDG_STATE_HOME=\$P/state XDG_CACHE_HOME=\$P/cache \
                ZOOM=$ZOOM SHEET_GRAB=$png GRAB_MS=\${GRAB_MS:-2500} timeout 60 quickshell -p mockups/ltop_style_${style}.qml > $log 2>&1
            rm -rf \$P; true" > /dev/null 2>&1
        if [ -s "$png" ]; then
            w=$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "^\s*(WARN|ERROR)|Unable to assign|Binding loop|non-existent property" | grep -v quickshell.tooling | head -3)
            [ -n "$w" ] && { echo "warnings in $style $mode:"; echo "$w"; fail=1; }
        else
            echo "no grab: $style $mode ($log)"; fail=1
        fi
    done
done
python3 - "$OUT" <<'PY'
import sys, os
from PIL import Image, ImageDraw
out = sys.argv[1]
cells = [(s, m) for s in ("dense", "skeuo") for m in ("light", "dark")]
ims = [(s, m, Image.open(f"{out}/{s}_{m}.png").convert("RGB")) for s, m in cells if os.path.exists(f"{out}/{s}_{m}.png")]
if ims:
    w = max(i.width for *_, i in ims); h = max(i.height for *_, i in ims)
    sheet = Image.new("RGB", (2 * w, 2 * (h + 18)), "white")
    d = ImageDraw.Draw(sheet)
    for n, (s, m, im) in enumerate(ims):
        x = (n % 2) * w; y = (n // 2) * (h + 18)
        d.text((x + 4, y + 3), f"{s} / {m}", fill="black")
        sheet.paste(im, (x, y + 18))
    sheet.save(f"{out}/sheet.png")
    print("sheet", f"{out}/sheet.png", sheet.size)
PY
[ "$fail" = 0 ] && echo "LTOP_STYLE RESULT PASS" || echo "LTOP_STYLE RESULT FAIL"
exit "$fail"

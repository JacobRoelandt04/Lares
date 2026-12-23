#!/usr/bin/env bash
# ltop_grab.sh -- states of the ltop popup (mockups/ltop.qml on the mock daemon), the stage alone (SHEET_GRAB, zoom 1), in
# light and dark, and one labelled sheet. Fails on a warning in any run's log (a missing grab is a FAIL too).
#
#   tools/dev/ltop_grab.sh [outdir] ["scene words" ...]     default ~/.cache/lares/ltop_grab; scenes as LTOP_SCENE takes them
#   MODES="light" tools/dev/ltop_grab.sh                    one mode only
#
# Offscreen in the sandbox copy with a private config / state / cache home (the theme mode is seeded per cell; the user's
# own state is never touched). Ends in one LTOP_GRAB RESULT line.
set -u
cd "$(dirname "$0")/../.." || exit 1
OUT="${1:-$HOME/.cache/lares/ltop_grab}"
shift || true
mkdir -p "$OUT/logs"
if [ "$#" -gt 0 ]; then SCENES=("$@"); else SCENES=("flat" "tree" "apps select" "detail" "confirm" "help" "dots gpuawake" "boxes"); fi
MODES="${MODES:-light dark}"
fail=0
cells=()
for scene in "${SCENES[@]}"; do
    for mode in $MODES; do
        tag="$(echo "$scene" | tr ' ' '_')_$mode"
        png="$OUT/$tag.png"; log="$OUT/logs/$tag.log"
        rm -f "$png"
        tools/dev/sandbox.sh bash -c "P=\$(mktemp -d /tmp/ltg.XXXXXX); mkdir -p \$P/config/theme \$P/state \$P/cache
            printf '{\"theme\":\"eva\",\"mode\":\"$mode\"}\n' > \$P/config/theme/state.json
            env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QML_DISABLE_DISTANCEFIELD=1 \
                XDG_CONFIG_HOME=\$P/config XDG_STATE_HOME=\$P/state XDG_CACHE_HOME=\$P/cache \
                LTOP_SCENE='$scene' SHEET_GRAB=$png GRAB_MS=\${GRAB_MS:-3500} timeout 60 quickshell -p mockups/ltop.qml > $log 2>&1
            rm -rf \$P; true" > /dev/null 2>&1
        if [ -s "$png" ]; then
            w=$(sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "^\s*(WARN|ERROR)|Unable to assign|Binding loop|non-existent property|TypeError|ReferenceError|is not a type" | grep -v quickshell.tooling | head -4)
            [ -n "$w" ] && { echo "warnings in $tag:"; echo "$w"; fail=1; }
            cells+=("$tag")
        else
            echo "no grab: $tag ($log)"; sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "WARN|ERROR|Error" | head -5; fail=1
        fi
    done
done
python3 - "$OUT" "${cells[@]}" <<'PY'
import sys
from PIL import Image, ImageDraw
out, cells = sys.argv[1], sys.argv[2:]
ims = [(c, Image.open(f"{out}/{c}.png").convert("RGB")) for c in cells]
if ims:
    cols = 2
    w = max(i.width for _, i in ims); h = max(i.height for _, i in ims)
    rows = (len(ims) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * w, rows * (h + 18)), "white")
    d = ImageDraw.Draw(sheet)
    for n, (c, im) in enumerate(ims):
        x = (n % cols) * w; y = (n // cols) * (h + 18)
        d.text((x + 4, y + 3), c.replace("_", " "), fill="black")
        sheet.paste(im, (x, y + 18))
    sheet.save(f"{out}/sheet.png")
    print("sheet", f"{out}/sheet.png", sheet.size)
PY
[ "$fail" = 0 ] && echo "LTOP_GRAB RESULT PASS" || echo "LTOP_GRAB RESULT FAIL"
exit "$fail"

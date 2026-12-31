#!/usr/bin/env bash
# Hold the real DesktopLayer and LockVeil on a synthetic desktop, offscreen.
# ARM=global restores the old screen-wide blur under the moving material.
# ARM=bare strips the blur out of the material, leaving the sharp copy behind it.
# ARM=ghost leaves the inpainted capture on screen as the popup retracts.
# ARM=stale accepts a capture whose popup moved during the copy.
# ARM=early uncovers the desktop before the compositor has answered.
# ARM=opaque forces the old solid material at boot.
# Usage: [MODE=light|dark] [ARM=global|bare|ghost|stale|early|opaque] veil_blur_probe.sh [outdir]
set -eu
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
OUT=$(realpath -m "${1:-${SCRATCH:-/tmp}/veil-blur}")
work=$(mktemp -d /tmp/lrvb.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'echo "VEIL_BLUR RESULT FAIL (line $LINENO)"' ERR
mkdir -p "$OUT/boot" "$work/config/theme" "$work/state/theme" "$work/cache"
printf '{"theme":"eva","mode":"%s"}\n' "${MODE:-dark}" > "$work/config/theme/state.json"

# A window boundary, flat fields and two-pixel stripes. The coarse colour
# change should survive, the stripes should be lost wherever the veil is up.
python3 - "$OUT/input.png" <<'PY'
import sys
import numpy as np
from PIL import Image
x = np.broadcast_to(np.arange(1600), (900, 1600))
field = np.where((x < 800)[..., None], [76, 158, 158], [186, 98, 86])
field += np.where(x % 4 < 2, 60, -60)[..., None]
Image.fromarray(field.astype('uint8')).save(sys.argv[1])
Image.new('RGB', (32, 32), 'white').save(sys.argv[1] + '.other.png')
PY
printf '{"slots":{"eva.%s":{"last":"%s/input.png"}}}\n' "${MODE:-dark}" "$OUT" > "$work/state/theme/wallpaper-bag.json"

# Patch only the copy, with no Wayland. The stand-in replaces the input to
# s0tex, leaving the inpaint, blur layers and their visibility intact.
SANDBOX="$work/tree" MOCKUP_REPO="" "$ROOT/tools/dev/sandbox.sh" -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE \
    XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" XDG_CACHE_HOME="$work/cache" \
    QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi VEIL_HOUR=12 OUT="$OUT" FIXTURE="$OUT/input.png" ARM="${ARM:-}" \
    QT_LOGGING_RULES=qt.qpa.services.warning=false tools/dev/notifications_bus.sh bash -eu -c '
    # Keep imports inside the Quickshell root via the usual tools/dev/qml/modules link.
    sed "s|../../../../modules/|modules/|" tools/dev/lock_env/probes/veil_blur.qml > tools/dev/qml/veil_blur.qml
    layer=modules/lockscreen/lock/DesktopLayer.qml
    sed -i "s/sourceItem: s0Loader/sourceItem: root.parent.fixture/;s/sourceComponent: root._s0Gen % 2 === 0 ? s0Even : s0Odd/sourceComponent: null/" "$layer"
    case "$ARM" in
        "") ;;
        global) sed -i "s/visible: root._warm || root._whole/visible: root._warm || root._stillOn/" "$layer" ;;
        bare) sed -i "s/still: desk.still/still: null/" tools/dev/qml/veil_blur.qml ;;
        opaque) sed -i "s/root.boot \\&\\& !root.still/root.boot/" modules/lockscreen/veil/LockVeil.qml ;;
        ghost) sed -i "/visible: root._stillOn /s/ && !root._live//" "$layer" ;;
        stale) sed -i "s/root._captureKey !== root._hintsKey/false/" "$layer" ;;
        early) sed -i "s/root._unlocking && root._hs.unlockReady/root._unlocking/" "$layer" ;;
        *) exit 2 ;;
    esac
    # In this copy the bag picks the second picture. The first is a decoy.
    if [ -e config ]; then mv config config.saved; fi
    mkdir config
    list="[\"$FIXTURE.other.png\",\"$FIXTURE\"]"
    echo "{\"wallpapers\":{\"eva\":{\"light\":$list,\"dark\":$list}}}" > config/theme.json
    BOOT=0 timeout -k 3 120 quickshell -n -p tools/dev/qml/veil_blur.qml > "$OUT/render.log" 2>&1
    BOOT=1 OUT="$OUT/boot" timeout -k 3 120 quickshell -n -p tools/dev/qml/veil_blur.qml >> "$OUT/render.log" 2>&1
'
if grep -E 'WARN|ERROR|ReferenceError|TypeError' "$OUT/render.log" | grep -vE 'portal.Desktop was not provided|HYPRLAND_INSTANCE_SIGNATURE is unset|does not support setting window masks'; then
    echo "VEIL_BLUR RESULT FAIL (render warning)"
    exit 1
fi
test "$(grep -c 'VEIL_BLUR RENDERED' "$OUT/render.log")" = 2

python3 - "$OUT" <<'PY'
from pathlib import Path
import sys
import numpy as np
from PIL import Image, ImageFilter

out = Path(sys.argv[1])
def read(name):
    return np.array(Image.open(out / (name + ".png")).convert("RGB"), dtype=np.int16)

sharp, captured, blurred = read("input"), read("sharp"), read("blurred")
ref = Image.open(out / "sharp.png").convert("RGB").filter(ImageFilter.GaussianBlur(20))
error = np.abs(blurred - np.asarray(ref))
assert error.mean() < 2 and error[60:-60, 100:550].std() < 1, "wrong blur radius, grain or lost colours"
print("Gaussian reference, mean absolute error %.2f of 255" % error.mean())

def contrast(frame):
    # Recover the alternating stripe signal in each 20x20 block.
    red = frame[:, :, 0].reshape(45, 20, 80, 5, 4)
    return (red[..., :2] - red[..., 2:]).mean(axis=(1, 3, 4)) / 120

for name in "relief gooey dimples paper louvres keycaps dials".split():
    def shot(pose):
        return read(name + "-" + pose)
    assert abs(contrast(shot("locked"))).max() < 0.18, (name, "sharp stripes")
    for pose in ("rise", "locked", "clear", "gone"):
        boot = read("boot/" + name + "-" + pose)
        if pose in ("rise", "locked"):
            assert abs(contrast(boot)).max() < 0.18, (name, pose, "sharp boot wallpaper")
        # Compare away from the captured popup, which only the ordinary
        # lock paints out. The moving fronts must expose the same pixels.
        if pose == "gone":
            assert abs(boot - sharp).max() <= 1, (name, "blur left behind at boot")
        elif pose != "rise":
            error = abs(boot[420:] - shot(pose)[420:])
            assert error.mean() < 1, (name, pose, "boot differs", error.mean())
    for pose in ("rise", "clear"):
        frame = shot(pose)
        untouched = (abs(frame - sharp).max(axis=2) <= 1).mean()
        covered = (abs(contrast(frame)) < 0.1).mean()
        print("%s %s: %.1f%% sharp, %.1f%% blurred" % (name, pose, 100 * untouched, 100 * covered))
        assert untouched > 0.02, (name, pose, "blur in front of the veil")
        assert covered > 0.02, (name, pose, "sharp behind the veil")
    gone = shot("gone")
    assert abs(gone[32:342, 664:936] - sharp[32:342, 664:936]).max() <= 1, (name, "popup ghost")
    assert abs(gone - sharp).max() <= 1, (name, "blur left behind")
assert abs(captured[:, :640] - sharp[:, :640]).max() <= 1, "desktop changed before the entrance"
assert abs(contrast(captured)[2:16, 34:46]).max() < 0.1, "missing popup in fixture"
assert captured[32:342, 664:936].max() < 250, "captured popup survived the mask"
assert abs(read("pending") - blurred).max() <= 1, "uncovered desktop before xray confirmation"
boot = read("boot/blurred")
assert abs(boot - np.asarray(Image.open(out / "input.png").filter(ImageFilter.GaussianBlur(20)))).mean() < 2, "wrong boot wallpaper or blur"
for pose in ("sharp", "pending"):
    assert abs(read("boot/" + pose) - boot).max() <= 1, "boot exposed desktop before xray confirmation"
PY
echo "VEIL_BLUR RESULT PASS"

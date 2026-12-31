#!/usr/bin/env bash
# The real recorder on a private 125% output. ARM=region substitutes the old recorder.
# ARM=unscaled sends full-size frames down the pipe. Both faults must fail on a capable host.
# Only synthetic motion and loopback RTP. Never pass the calling session's display to a recorder.
set -euo pipefail
cd "$(dirname "$0")/../.."
export LOCK_ENV="cc$$" HOST=headless LOCK_REFRESH=120 OUTPUTS=1
E=tools/dev/lock_env.sh
B="/tmp/lrlk-$LOCK_ENV"
test ! -e "$B"
D=$(mktemp -d /tmp/lares-capture.XXXXXX)
trap '"$E" down; rm -rf "$D"' EXIT
"$E" up
"$E" hyprctl eval 'hl.monitor({output = "LOCK-1", mode = "2880x1620@120", position = "0x0", scale = 1.25})'
sleep 1
"$E" hyprctl -j monitors | python3 -c '
import json,sys
m, = json.load(sys.stdin)
assert (m["name"], m["scale"], round(m["refreshRate"])) == ("LOCK-1", 1.25, 120)'
"$E" run python3 -B - "$D" <<'PY'
import sys
sys.path.insert(0, "tools/panorama")
from wfd import sender
assert sender.recorder(sys.argv[1], print)
PY
# An unknown output must never silently select another monitor.
if "$E" run timeout 3 "$D/cast-capture" MISSING 30 1280 720 >"$D/wrong" 2>"$D/error" || [ -s "$D/wrong" ]; then exit 1; fi
grep -q 'requested output not found' "$D/error"

# Compare the two paths on exactly the same still image. An aspect mismatch leaves scaling to FFmpeg.
if pkg-config --exists 'libswscale >= 9'; then
    "$E" run timeout -k 2 15 mpv --no-config --no-audio --vo=gpu --gpu-context=wayland --no-osc --pause \
        --no-terminal 'av://lavfi:smptebars=size=720x480:rate=1' &
    bars=$!
    sleep 1
    for path in fallback scaled; do
        h=720
        if [ "$path" = fallback ] || [ "${ARM:-}" = unscaled ]; then h=768; fi
        { "$E" run timeout -k 2 1 "$D/cast-capture" LOCK-1 30 1280 "$h" || test "$?" = 124; } |
            ffmpeg -nostdin -hide_banner -f nut -i pipe:0 -vf 'select=eq(n\,0),scale=1280:720,format=yuv420p' \
                -fps_mode passthrough -c:v rawvideo -f rawvideo "$D/$path.raw" 2>"$D/$path.log"
    done
    kill "$bars"
    wait "$bars" || :
    [[ $(grep -m1 'Video: rawvideo' "$D/fallback.log") == *bgr0*2880x1620* ]] || { echo "CAPTURE RESULT FAIL aspect fallback"; exit 1; }
    [[ $(grep -m1 'Video: rawvideo' "$D/scaled.log") == *yuv420p*1280x720* ]] || { echo "CAPTURE RESULT FAIL full-size pipe"; exit 1; }
    python3 - "$D" <<'PY'
from pathlib import Path
import sys
d = Path(sys.argv[1])
a, b = [(d / (name + ".raw")).read_bytes() for name in ("fallback", "scaled")]
if len(a) != len(b) or len(a) != 1280 * 720 * 3 // 2 or max(a) - min(a) < 120:
    sys.exit("CAPTURE RESULT FAIL missing color bars")
mae = sum(abs(x - y) for x, y in zip(a, b)) / len(a)
print(f"CAPTURE 720p YUV vs FFmpeg, mean absolute difference {mae:.4f}")
if mae > 1:
    sys.exit("CAPTURE RESULT FAIL scaled pixels")
PY
fi

record_thumbnails() {
    local seconds=$1 sig=$2
    shift 2
    { "$E" run env WAYLAND_DEBUG=client timeout -k 2 -s "$sig" "$seconds" "$@" 2>"$D/trace" || test "$?" = 124; } |
        ffmpeg -nostdin -loglevel error -f nut -i pipe:0 -vf scale=64:36,format=gray -fps_mode passthrough -c:v rawvideo -f rawvideo -y "$D/thumb"
}

# Compare the same moving workload on the nested compositor before and after the recorders.
cpu() {
    python3 - "$(cat "$B/hypr.pid")" "$1" <<'PY'
import os,sys,time
def ticks():
    with open("/proc/" + sys.argv[1] + "/stat") as f:
        return sum(map(int, f.read().split()[13:15]))
a, start = ticks(), time.monotonic()
time.sleep(1.5)
print("CAPTURE compositor CPU %s %.1f%% of a core" % (sys.argv[2], 100*(ticks()-a)/os.sysconf("SC_CLK_TCK")/(time.monotonic()-start)))
PY
}
"$E" run timeout -k 2 25 mpv --no-config --no-audio --vo=gpu --gpu-context=wayland --no-osc --no-input-default-bindings \
    --no-terminal 'av://lavfi:testsrc2=size=480x270:rate=120' &
player=$!
sleep 1
cpu before
for fps in 30 60; do
    record=("$D/cast-capture" LOCK-1 "$fps" 1280 720)
    sig=TERM
    if [ "${ARM:-}" = region ]; then
        record=(wf-recorder -y -D -r "$fps" -o LOCK-1 -c rawvideo -m nut -f /dev/stdout)
        sig=INT
    fi
    record_thumbnails 3 "$sig" "${record[@]}"
    python3 - "$D" "$fps" <<'PY'
from pathlib import Path
import re,sys
d, fps = Path(sys.argv[1]), int(sys.argv[2])
trace = (d / "trace").read_text()
def require(ok, why):
    if not ok:
        sys.exit("CAPTURE RESULT FAIL " + why)
require(".capture_output_region(" not in trace, "region request")
require(trace.count(".create_session(") == 1, "one session")
require(len(re.findall(r"ext_image_copy_capture_session_v1#\d+\.destroy\(\)", trace)) == 1, "session cleanup")
require(".buffer_size(2880, 1620)" in trace, "full physical output")
frames = (d / "thumb").read_bytes()
size = 64 * 36
n = len(frames) // size
distinct = len({frames[i:i+size] for i in range(0, len(frames), size)})
print(f"CAPTURE {fps} fps, {n} pictures, {distinct} distinct, {trace.count('.ready()')} copies, one session released")
require(2 * fps <= n <= 3 * fps + 2 and len(frames) % size == 0 and distinct > 10, "timed moving video")
PY
done
"$E" run python3 -B - "$D/cast-capture" <<'PY'
import sys
sys.path.insert(0, "tools/panorama")
from wfd import rtsp, sender
from wfd.loop import Loop
loop = Loop()
for fps in (30, 60):
    mode = rtsp.choose(rtsp.MODES, 1280, 720, fps)
    why = sender.trial(loop, sys.argv[1], "LOCK-1", mode, 4000, "", 6, print)
    if why:
        sys.exit("CAPTURE RESULT FAIL " + why)
PY
sleep 1
cpu after
kill "$player"
wait "$player" || :
# Even when the compositor has no new damage, the video clock must keep ticking.
sleep 1
record_thumbnails 2 TERM "$D/cast-capture" LOCK-1 30 1280 720
python3 - "$D/thumb" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
size = 64 * 36
if len(data) < 40 * size or data[-size:] != data[-2*size:-size]:
    sys.exit("CAPTURE RESULT FAIL still screen")
print("CAPTURE still screen, %d pictures" % (len(data) // size))
PY
echo "CAPTURE RESULT PASS"

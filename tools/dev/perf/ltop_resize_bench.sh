#!/usr/bin/env bash
# ltop_resize_bench.sh -- what a drag resize of ltop costs: mockups/ltop.qml's `resizebench` scene steps liveSize (the path
# PopupEdgeResize drives) 4 px a frame from 760 x 700 to 1400 x 1020 and back, 320 steps, on the mock daemon, offscreen in a
# sandbox copy. It prints the synchronous cost of a step (the bindings' cascade: plans, layout, the boxes' bindings) and
# Qt's own split of the frames it rendered (QSG_RENDER_TIMING: polish / sync / render, median and p90 in ms).
#
#   tools/dev/perf/ltop_resize_bench.sh                     this tree
#   ROOT=<another tree> tools/dev/perf/ltop_resize_bench.sh  a baseline (a git worktree with the same scene patched in)
#   BENCH_SCENE="proconly" ...                              more scene words (onlycpu, onlymem, ...: one box alone)
#   PROFILE=1 ...                                           also Qt's QML profiler over the whole run (--waitfordebug), ranked
#                                                           by self time (tools/dev/perf/qml_profile.py; read shares, not ms)
#
# One benchmark at a time, machine to itself (docs/contracts/performance.md). Ends in LTOP_BENCH RESULT PASS | FAIL (FAIL
# only when no numbers came: this is an instrument, not a gate).
set -u
ROOT="${ROOT:-$(cd "$(dirname "$0")/../../.." && pwd)}"
cd "$ROOT" || exit 1
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-ltopbench-$(echo "$ROOT" | md5sum | cut -c1-6)}"
D="$(mktemp -d "${SCRATCH:-/tmp}/ltopbench.XXXXXX")"
trap 'rm -rf "$D"' EXIT
PORT=$((20000 + RANDOM % 20000))
DBG=""; PROF=""
if [ -n "${PROFILE:-}" ]; then
    DBG="--debug $PORT --waitfordebug"
    PROF="( sleep 1; /usr/lib/qt6/bin/qmlprofiler -a 127.0.0.1 -p $PORT -o $D/trace.qtd --include javascript,binding,handlingsignal,creating > $D/prof.log 2>&1 ) &"
fi
tools/dev/sandbox.sh bash -c "P=\$(mktemp -d /tmp/ltb.XXXXXX); mkdir -p \$P/config/theme \$P/state \$P/cache
    printf '{\"theme\":\"eva\",\"mode\":\"light\"}\n' > \$P/config/theme/state.json
    $PROF
    env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi QML_DISABLE_DISTANCEFIELD=1 QSG_RENDER_TIMING=1 \
        XDG_CONFIG_HOME=\$P/config XDG_STATE_HOME=\$P/state XDG_CACHE_HOME=\$P/cache \
        LTOP_SCENE='resizebench ${BENCH_SCENE:-}' timeout 120 quickshell $DBG -p mockups/ltop.qml > $D/log 2>&1
    wait; rm -rf \$P; true" > /dev/null 2>&1
line=$(grep -a -o 'LTOP_BENCH steps.*' "$D/log" | tail -1)
if [ -z "$line" ]; then
    cp "$D/log" "${TMPDIR:-/tmp}/ltop_resize_bench.log"
    echo "LTOP_BENCH RESULT FAIL (no numbers: ${TMPDIR:-/tmp}/ltop_resize_bench.log)"; exit 1
fi
echo "$line"
# an ablation's own figures (a copy that times one thing prints LTOP_BENCH_EXTRA lines)
grep -a -o 'LTOP_BENCH_EXTRA.*' "$D/log"
python3 - "$D/log" <<'PYEOF'
import re, sys
pol, syn, ren = [], [], []
for l in open(sys.argv[1], errors="replace"):
    m = re.search(r"polish=(\d+)", l)
    if m: pol.append(int(m.group(1)))
    m = re.search(r"sync=(\d+)", l)
    if m: syn.append(int(m.group(1)))
    m = re.search(r"render=(\d+)", l)
    if m: ren.append(int(m.group(1)))
def q(a):
    if not a: return "none"
    a = sorted(a); return "median %d p90 %d max %d (n %d)" % (a[len(a)//2], a[int(len(a)*.9)], a[-1], len(a))
print("frames polish " + q(pol)); print("frames sync   " + q(syn)); print("frames render " + q(ren))
PYEOF
if [ -n "${PROFILE:-}" ]; then
    if [ -s "$D/trace.qtd" ]; then
        python3 "$(dirname "$0")/qml_profile.py" "$D/trace.qtd" --top "${PROFILE_TOP:-25}" --strip "$SANDBOX/"
        [ -z "${KEEP_TRACE:-}" ] || cp "$D/trace.qtd" "$KEEP_TRACE"
    else
        echo "no trace ($(head -c 300 "$D/prof.log" 2>/dev/null))"
    fi
fi
echo "LTOP_BENCH RESULT PASS"

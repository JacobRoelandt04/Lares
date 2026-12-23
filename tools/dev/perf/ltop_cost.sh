#!/usr/bin/env bash
# What ltopd costs the machine (the user's run policy: "negligible" -> always on with 30 min of history; anything
# visible -> the numbers go to the user). Runs the RELEASE build on the real /proc and /sys as the calling user
# (no root: RAPL, the Intel PMU and other users' io/fdinfo are not read, so a root run costs a little more in the
# open case), once "closed" (totals only: what runs all day) and once "open" (the process scan, what runs while
# ltop shows). Reads the daemon's own utime+stime, max RSS and context switches; it forks nothing (counted from the
# reaped children's minor faults, as lares_watchdog_probe does).
#   tools/dev/perf/ltop_cost.sh [SECONDS=120]
# A third run is ltop open at its fastest interval (the `rate` command's 250 ms beat: what ltop costs while the user
# watches it at 250 ms; history stays one sample a second).
# Prints LTOP_COST closed=<% of a core> open=<%> open250=<%> rss=<MiB> and LTOP_COST RESULT PASS|FAIL (FAIL: closed >= 0.2 %).
set -u
here=$(cd "$(dirname "$0")/../../.." && pwd)
secs=${1:-120}
crate=$here/helpers/ltopd
( cd "$crate" && cargo build --release --offline -q ) || { echo "LTOP_COST RESULT FAIL (build)"; exit 1; }
bin=$crate/target/release/ltopd
tck=$(getconf CLK_TCK)
run() { # $1 label, $2.. extra args
    local label=$1; shift
    "$bin" --beats "$secs" "$@" > /dev/null &
    local pid=$!
    sleep 1
    read -r -a s0 < "/proc/$pid/stat"; local t0=$(date +%s.%N)
    sleep $((secs - 3))
    read -r -a s1 < "/proc/$pid/stat"; local t1=$(date +%s.%N)
    local rss=$(awk '/VmHWM/{print $2}' "/proc/$pid/status")
    local vcs=$(awk '/^voluntary_ctxt/{print $2}' "/proc/$pid/status")
    # utime 14, stime 15 (1-based) -> array index 13, 14 (comm has no spaces: "ltopd"); cminflt 11 -> 10
    local ticks=$(( s1[13] + s1[14] - s0[13] - s0[14] ))
    local forks=$(( s1[10] - s0[10] ))
    wait "$pid"
    python3 -c "
t=$ticks/$tck; w=$t1-$t0
print('$label cpu_s=%.3f wall_s=%.1f core_pct=%.3f per_beat_ms=%.2f rss_mib=%.1f vol_ctx=%s child_faults=%s' % (t, w, 100*t/w, 1000*t/w, $rss/1024, '$vcs', '$forks'))"
}
c=$(run closed); echo "$c"
o=$(run open --procs); echo "$o"
f=$(run open250 --procs --rate-ms 250 --beats $((secs * 4))); echo "$f"
cp=$(sed -E 's/.*core_pct=([0-9.]+).*/\1/' <<< "$c"); op=$(sed -E 's/.*core_pct=([0-9.]+).*/\1/' <<< "$o"); fp=$(sed -E 's/.*core_pct=([0-9.]+).*/\1/' <<< "$f")
rss=$(sed -E 's/.*rss_mib=([0-9.]+).*/\1/' <<< "$o")
echo "LTOP_COST closed=$cp open=$op open250=$fp rss=$rss"
python3 -c "import sys; sys.exit(0 if $cp < 0.2 else 1)" && echo "LTOP_COST RESULT PASS" || { echo "LTOP_COST RESULT FAIL (closed $cp % of a core)"; exit 1; }

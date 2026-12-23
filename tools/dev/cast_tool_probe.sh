#!/usr/bin/env bash
# The REAL tools/panorama/lares-cast with the real ffmpeg against a simulated Wi-Fi and TV, each case in a world of its own on a private bus; never the
# machine's NetworkManager, sound server, outputs or a TV. The cases, the faults and how they are played: tools/dev/fixtures/cast/tool_harness.py; the
# TV and the card: fixtures/cast/fake_air.py.
#
#   tools/dev/cast_tool_probe.sh                 every case; ends in CAST_TOOL RESULT PASS|FAIL
#   ARM=all | ARM="<name> ..."                   faults in copies of tools/panorama, each must fail on its own check (ARMS in the harness)
#   CASE=<name>                                  one case; its world is kept
# The clean run hands the tool's real lines (a whole cast with its figures) to the shell's own reader: node tools/dev/cast_parse_cases.js --lines.
set -u
cd "$(dirname "$0")/../.." || exit 1
H=tools/dev/fixtures/cast/tool_harness.py
if [ -n "${ARM:-}" ]; then
    # shellcheck disable=SC2086
    if timeout 200 python3 -B "$H" $ARM; then echo "CAST_TOOL ARMS RESULT PASS"; exit 0; fi
    echo "CAST_TOOL ARMS RESULT FAIL"; exit 1
fi
lines=$(mktemp /tmp/lrc-lines.XXXXXX) || exit 1
trap 'rm -f "$lines"' EXIT
rc=0
CT_SEAM=$lines timeout 120 python3 -B "$H" || rc=1
[ -n "${CASE:-}" ] || node tools/dev/cast_parse_cases.js --lines "$lines" || rc=1
if [ $rc = 0 ]; then echo "CAST_TOOL RESULT PASS"; else echo "CAST_TOOL RESULT FAIL"; fi
exit $rc

#!/usr/bin/env bash
# screen_luma_env_probe.sh -- ScreenLuma (ltop's screen term) against a REAL compositor: tools/dev/qml/screen_luma_env.qml as a client of
# lock_env's nested Hyprland, run from a sandbox copy. A full-screen layer half white, half black must read a mean linear luminance of
# ~0.5 through ScreencopyView -> a 128 x 72 ShaderEffectSource -> PictureProbe, and the process's CPU is measured over PHASE_S seconds
# without sampling and PHASE_S seconds sampling every 5 s (the env tier: one benchmark at a time, a vsync-driven client).
#
#   LOCK_ENV=<name> tools/dev/screen_luma_env_probe.sh      SCREEN_LUMA_ENV RESULT PASS | FAIL     (PHASE_S, default 60)
#   ARM=noluma    PictureProbe sums no luminance             -> "luma: half white"
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-lumaenv}"
export LOCK_ENV="${LOCK_ENV:-lumaenv}"
D="$(mktemp -d "${SCRATCH:-/tmp}/lumaenv.XXXXXX")"
started=0
cleanup() { [ "$started" = 1 ] && [ -z "${KEEP:-}" ] && tools/dev/lock_env.sh down > /dev/null 2>&1; [ -n "${KEEP:-}" ] || rm -rf "$D"; }
trap cleanup EXIT
ARMCMD="" NEEDLE=""
case "${ARM:-}" in
    "") ;;
    noluma) ARMCMD="sed -i 's/sum += lum\\[code\\] || 0;/sum += 0;/' modules/common/components/PictureProbe.qml; grep -q 'sum += 0;' modules/common/components/PictureProbe.qml || { echo 'ARM anchor gone'; exit 3; }; "; NEEDLE="luma: half white" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
if ! tools/dev/lock_env.sh status 2>/dev/null | grep -q " up:"; then
    tools/dev/lock_env.sh up > "$D/up.log" 2>&1 || { cat "$D/up.log"; echo "SCREEN_LUMA_ENV RESULT FAIL (lock_env up)"; exit 1; }
    started=1
fi
LE="$(pwd)/tools/dev/lock_env.sh"
tools/dev/sandbox.sh bash -c "$ARMCMD"'"'"$LE"'" run env PHASE_S='"${PHASE_S:-60}"' timeout 200 quickshell -n -p "$(realpath tools/dev/qml/screen_luma_env.qml)"' > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o -E 'LUMAENV .*'
if [ -n "${ARM:-}" ]; then
    if ! rl_has "$D/log" 'SCREEN_LUMA_ENV RESULT'; then cp "$D/log" "${TMPDIR:-/tmp}/screen_luma_env.log"; echo "SCREEN_LUMA_ENV RESULT FAIL (no result: ${TMPDIR:-/tmp}/screen_luma_env.log)"; exit 1; fi
    if rl_clean "$D/log" | grep -a 'LUMAENV .* FAIL' | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result SCREEN_LUMA_ENV "$D/log" 'SCREEN_LUMA_ENV RESULT .*'); rc=$?
if rl_isnoresult "$res"; then cp "$D/log" "${TMPDIR:-/tmp}/screen_luma_env.log"; fi
printf '%s\n' "$res"
exit $rc

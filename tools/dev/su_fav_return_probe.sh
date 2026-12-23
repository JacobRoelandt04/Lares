#!/usr/bin/env bash
# su_fav_return_probe.sh -- a starred row lands, then the list glides back to where it stood (RowFlight's way back,
# SystemUpdatePopup.flightReturn; feedback/system_update.md "Favoriting tweak", solution 1).
#
#   tools/dev/su_fav_return_probe.sh                 FAVRETURN RESULT PASS | FAIL (...)
#   ARM=noreturn tools/dev/su_fav_return_probe.sh    the popup does not ask for the way back: the `back` check must fail
#
# The real popup on the service's mock set (extra: 180 rows), a private favourites file; a row ~1500 px down is starred through
# the popup's own path, then unstarred from the top (tools/dev/qml/su_fav_return_probe.qml). Runs in the sandbox, offscreen, rhi.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
D="$(mktemp -d "${SCRATCH:-/tmp}/sufr.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
ARMCMD=""
case "${ARM:-}" in
    "") ;;
    noreturn) ARMCMD="sed -i 's|^    property bool flightReturn: true|    property bool flightReturn: false // armed|' modules/bar/system_update/components/SystemUpdatePopup.qml; grep -q 'flightReturn: false // armed' modules/bar/system_update/components/SystemUpdatePopup.qml" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"${ARMCMD:+$ARMCMD; }"'st=$(mktemp -d); mkdir -p "$st/cfg/theme"; printf "{\"mode\":\"light\"}\n" > "$st/cfg/theme/state.json"; env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi FR_RUN=1 XDG_STATE_HOME="$st" XDG_CONFIG_HOME="$st/cfg" XDG_CACHE_HOME="$st/cache" timeout 120 quickshell -p tools/dev/qml/su_fav_return_probe.qml; rm -rf "$st"'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -ao 'FR .*' | grep -a -v '^FR RESULT'
if [ -n "${ARM:-}" ]; then
    if rl_clean "$D/log" | grep -ao 'FR .*' | grep -a -q '^FR FAIL back:'; then echo "ARM $ARM: failed as it must (the list stays at the landing)"; exit 0; fi
    if ! rl_has "$D/log" 'FR RESULT (PASS|FAIL)'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; KEEP=1; exit 1; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see the way back"; exit 1
fi
res=$(rl_result FAVRETURN "$D/log" 'FR RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
printf '%s\n' "$res" | sed 's/^FR RESULT/FAVRETURN RESULT/'
exit $rc

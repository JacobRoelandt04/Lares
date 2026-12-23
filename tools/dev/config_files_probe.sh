#!/usr/bin/env bash
# config_files_probe.sh -- ShellConfig's three files (2026-12): config/lares.jsonc, its former name shell.jsonc, and theme.jsonc, read hot,
# each winning where it should (tools/dev/qml/config_files_probe.qml has the steps).
#
#   tools/dev/config_files_probe.sh                 CONFIG_FILES RESULT PASS | FAIL (<n>/<n>)
#   ARM=noformer tools/dev/config_files_probe.sh    the former name is not read: the start and the first step go red
#   ARM=notheme tools/dev/config_files_probe.sh     theme.jsonc is not read: "theme.jsonc wins ..." goes red
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
D="$(mktemp -d "${SCRATCH:-/tmp}/cf.XXXXXX")"
KEEP_D=0
trap '[ "$KEEP_D" = 1 ] || [ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/start/config" "$D/hot/config"
printf '// the user'"'"'s, not moved yet\n{ "font": "S", "modules": { "wiki": false }, "theme": { "curtainStyle": "louvres" } }\n' > "$D/start/config/shell.jsonc"
ARMCMD=""
case "${ARM:-}" in
    "") ;;
    noformer) ARMCMD="sed -i 's|^var FORMER = { \"lares\": \"shell\" };|var FORMER = {};|' modules/common/components/JsonComments.js && grep -q '^var FORMER = {};' modules/common/components/JsonComments.js" ;;
    notheme) ARMCMD="sed -i 's|onLoaded: if (root.live) root._applyTheme(fvTheme.text())|onLoaded: {}|' modules/shell/ShellConfig.qml && grep -q 'onLoaded: {}' modules/shell/ShellConfig.qml" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"${ARMCMD:+$ARMCMD; }"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CACHE_HOME='"$D"'/cache XDG_STATE_HOME='"$D"'/state XDG_CONFIG_HOME='"$D"'/xdg CF_ROOT='"$D"' timeout 90 quickshell -p tools/dev/qml/config_files_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a '^ *DEBUG qml: CF \|^CF ' | grep -a -v 'CF RESULT' | grep -a 'FAIL'
if [ -n "${ARM:-}" ]; then
    if rl_clean "$D/log" | grep -a -q 'CF FAIL'; then echo "ARM $ARM: failed as it must"; exit 0; fi
    if ! rl_has "$D/log" 'CF RESULT'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; rl_clean "$D/log" | grep -a 'ERROR' | head -5; exit 1; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result CONFIG_FILES "$D/log" 'CF RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP_D=1; printf '%s\n' "$res"; exit 1; fi
printf '%s\n' "$res" | sed 's/^CF RESULT/CONFIG_FILES RESULT/'
exit $rc

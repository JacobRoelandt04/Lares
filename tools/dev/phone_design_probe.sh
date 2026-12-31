#!/usr/bin/env bash
# phone_design_probe.sh -- a phone somebody drew: the popup that wears it and the editor it is drawn in (mockups/phone.qml), offscreen, in a
# copy of the tree, with private state / config / cache homes. No phone, no adb, no KDE Connect: the bridge's service is not live and the
# phones Bridge "knows" are a file. The pictures are painted for real (tools/bridge/phone_decor.py).
#
#   tools/dev/phone_design_probe.sh             PHONE_DESIGN_PROBE RESULT PASS | FAIL
#   ARM=<name> tools/dev/phone_design_probe.sh  the named check must fail; ARM=all: every arm, two at a time
#
# Two harnesses, side by side: tools/dev/qml/phone_designs_probe.qml (PD: the popup, PhoneDesigns) and phone_editor_probe.qml (PE: the editor, and
# once more where the painter's Python packages are missing).
# ARMs (each patches its own copy):
#   early     a changed design's table is worn before its pictures are painted     -> PD C1
#   nostage   the stage does not look at the design                                 -> PD A3
#   ahead     the editor shows the values of now over the pictures of before        -> PE B1
#   unnamed   what has no name is written too                                       -> PE E2
#   atonce    a phone that is only looked at is written                             -> PE D2
#   stuck     a set that fails while more has changed is not asked again             -> PE step (without the painter's packages)
# The rules of a design are tools/dev/phone_design_cases.js, the painter's protocol tools/dev/phone_decor_cases.py.
set -u
{
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${PDP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-phone-design}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-/tmp/lares-sbx-phone-design}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi PDP_INNER=1 ARM="${ARM:-}" bash tools/dev/phone_design_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
declare -A NEED=([early]="PD FAIL C1" [nostage]="PD FAIL A3" [ahead]="PE FAIL B1" [unnamed]="PE FAIL E2" [atonce]="PE FAIL D2" [stuck]="PE FAIL step")

patch() {
    python3 - "$@" <<'PY'
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print("ARM anchor found %d times in %s: %r" % (s.count(a), p, a[:80])); sys.exit(2)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
}

one() {   # one <harness> <NAME> <ID> [arm]: a copy of its own, its checks on stdout
    local tree log out rc bad path=$PATH
    tree=$(mktemp -d "$SCRATCH/$1.XXXXXX") || return 1
    rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$tree/" || return 1
    case "${4:-}" in
        "") ;;
        early) patch "$tree/modules/bridge/data/PhoneDesigns.qml" '        root._asked = asked;
' '        root._asked = asked;
        for (const name in looks)
            looks[name] = { sk: asked[name].sk, decor: looks[name].decor };
        gone = true;
' || return 3 ;;
        nostage) patch "$tree/modules/bridge/body/PhoneStage.qml" 'stage.design ? stage.design.sk : Geo.fitted' 'Geo.fitted' || return 3 ;;
        ahead) patch "$tree/mockups/phone.qml" 'win.look = { sk: win._asked, decor: base };' 'win.look = { sk: Design.table(win.design()), decor: base };' || return 3 ;;
        unnamed) patch "$tree/mockups/phone.qml" 'if (win.phone === "" || !win._dirty)' 'if (!win._dirty)' || return 3 ;;
        atonce) patch "$tree/mockups/phone.qml" '            const plain = Check' '            Qt.callLater(win._touched);
            const plain = Check' || return 3 ;;
        stuck) patch "$tree/mockups/phone.qml" 'if (win._more)              //' 'if (false)              //' || return 3 ;;
        *) echo "unknown ARM $4"; return 3 ;;
    esac
    mkdir -p "$tree/xdg/config/theme" "$tree/xdg/state" "$tree/xdg/cache" "$tree/xdg/designs" "$tree/home"
    printf '{"theme":"eva","mode":"light"}\n' > "$tree/xdg/config/theme/state.json"
    printf '#!/bin/sh\nexec python3 -S "$@"\n' > "$tree/xdg/poor"; chmod +x "$tree/xdg/poor"
    if [ -n "${POOR:-}" ]; then mkdir "$tree/xdg/bin"; printf '#!/bin/sh\nexec %s -S "$@"\n' "$(command -v python3)" > "$tree/xdg/bin/python3"; chmod +x "$tree/xdg/bin/python3"; path=$tree/xdg/bin:$PATH; fi
    # the editor's: two phones in the file; one Bridge knows, and a tablet it does not offer
    [ "$1" != phone_editor_probe ] || printf '%s\n' '{ "phones": { "Old one": { "width": 66, "layout": "bar" }, "Two": { "width": 80 } } }' > "$tree/xdg/designs/phones.json"
    printf '%s\n' '{"v":1,"devices":[{"key":"kdc:a","name":"Pixel 9","type":"phone","facts":{"screen":{"w":1080,"h":2424}}},{"key":"kdc:b","name":"Desk","type":"desktop","facts":null}]}' > "$tree/xdg/known"
    log="$tree/run.log"
    ( cd "$tree" && env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CONFIG_HOME="$tree/xdg/config" XDG_STATE_HOME="$tree/xdg/state" XDG_CACHE_HOME="$tree/xdg/cache" HOME="$tree/home" \
        PATH="$path" PE_POOR="${POOR:-}" PD_TREE="$tree" PD_FILE="$tree/xdg/designs/phones.json" PD_POOR="$tree/xdg/poor" PHONE_FILE="$tree/xdg/designs/phones.json" PHONE_KNOWN="$tree/xdg/known" \
        tools/dev/notifications_bus.sh timeout -k 2 60 quickshell -n -p "tools/dev/qml/$1.qml" > "$log" 2>&1 )
    out=$(rl_result "$2" "$log" "$2 RESULT .*"); rc=$?
    rl_clean "$log" | rl_platform_noise | grep -a -o -E "$3 (ok|FAIL) .*"
    printf '%s\n' "$out"
    bad=$(rl_clean "$log" | rl_platform_noise | grep -a -E "WARN|ERROR" | grep -a -v -E "phones.jsonc|quickshell.paths|org.freedesktop.portal" | head -6)
    if [ -n "$bad" ]; then echo "$3 FAIL log: a warning in the log:"; printf '%s\n' "$bad" | sed 's/^/    /'; rc=1; fi
    # (a scripted editor writes only the file it was given)
    if [ -e "$tree/xdg/config/quickshell/config/phones.json" ]; then echo "$3 FAIL file: a scripted run wrote the user's own file"; rc=1; fi
    rl_isnoresult "$out" || rm -rf "$tree"
    return $rc
}
pd() { one phone_designs_probe PHONE_DESIGNS PD "${1:-}"; }
pe() { one phone_editor_probe PHONE_EDITOR PE "${1:-}"; }
poor() { POOR=1 one phone_editor_probe PHONE_EDITOR PE "${1:-}"; }      # the editor where the painter's Python packages are missing
armed() {   # armed <arm>: the harness its check is in
    local o
    case "${NEED[$1]:-}" in "PE FAIL step") o=$(poor "$1") ;; PD*) o=$(pd "$1") ;; PE*) o=$(pe "$1") ;; *) echo "unknown ARM $1"; return 1 ;; esac
    if rl_isnoresult "$o"; then echo "ARM $1: did not load (proves nothing)"; return 1; fi
    if printf '%s\n' "$o" | grep -aqF "${NEED[$1]}:"; then echo "ARM $1: failed as it must (${NEED[$1]})"; return 0; fi
    echo "ARM $1: not caught at ${NEED[$1]}: $(printf '%s\n' "$o" | grep -a "FAIL" | head -2 | tr '\n' ';')"; return 1
}

if [ "${ARM:-}" = all ]; then
    bad=0
    for pair in "early ahead" "nostage unnamed" "atonce stuck"; do
        pids=()
        for a in $pair; do armed "$a" & pids+=($!); done
        for p in "${pids[@]}"; do wait "$p" || bad=1; done
    done
    echo "PHONE_DESIGN_PROBE ARMS $([ "$bad" = 0 ] && echo PASS || echo FAIL)"
    exit $bad
fi
if [ -n "${ARM:-}" ]; then armed "$ARM"; exit $?; fi
pd > "$SCRATCH/pd.out" & p1=$!
pe > "$SCRATCH/pe.out" & p2=$!
poor > "$SCRATCH/pp.out" & p3=$!
bad=0
wait "$p1" || bad=1
wait "$p2" || bad=1
wait "$p3" || bad=1
cat "$SCRATCH/pd.out" "$SCRATCH/pe.out" "$SCRATCH/pp.out"
echo "PHONE_DESIGN_PROBE RESULT $([ "$bad" = 0 ] && echo PASS || echo FAIL)"
exit $bad
}

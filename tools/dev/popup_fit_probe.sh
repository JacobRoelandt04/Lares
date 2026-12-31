#!/usr/bin/env bash
# No popup is larger than the screen, and none is drawn too small to read: the real ShellFrame on the mock services, every popup in every view and with every
# detail, at the sizes below (tools/dev/qml/popup_fit_probe.qml; the engine's rule is docs/contracts/gooey_engine.md "The fit"). Offscreen in the sandbox,
# three at a time, about a minute.
#
#   tools/dev/popup_fit_probe.sh            last line: POPUP-FIT RESULT PASS|FAIL
#   SIZES="1366x768@1 ..."                  other outputs, <w>x<h>@<Hyprland's scale>; ONLY="silicon clock" other popups, "floating ..." with the bars hidden
#   SHOTS=<folder>                          a picture of each case there as well
#   ARM=nofit      nothing is ever drawn smaller                       -> "OVER"
#   ARM=oneside    a detail opens where it was asked, room or not      -> "TOO SMALL"
#   ARM=mute       a popup's word on its detail's size is not heard    -> "TOO SMALL"
#   ARM=firstlook  a detail's side is judged by its size at that moment -> "TOO SMALL"
#   ARM=all        every ARM; POPUP-FIT ARMS PASS when each one failed on its words
cd "$(dirname "$0")/../.." || exit 1
if [ -e .git ] && [ -z "${PFP_INNER:-}" ]; then
    SCRATCH="${SCRATCH:-/tmp/lares-scratch-popup-fit}"
    mkdir -p "$SCRATCH"
    exec env SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox}" SCRATCH="$SCRATCH" MOCKUP_REPO= tools/dev/sandbox.sh \
        QT_QPA_PLATFORM=offscreen PFP_INNER=1 ARM="${ARM:-}" SIZES="${SIZES:-}" ONLY="${ONLY:-}" SHOTS="${SHOTS:-}" bash tools/dev/popup_fit_probe.sh "$@"
fi
. tools/dev/result_lib.sh
SCRATCH="${SCRATCH:-/tmp}"
NAME="POPUP-FIT"
EN=modules/bar/gooey/GooeyEngine.qml
SIZES="${SIZES:-1366x768@1 1920x1080@1.25 2560x1440@1 3840x2160@2 1080x1920@1}"
GROUPS_OF=("clock weather stocks notes llm player" "aerial silicon bridge panorama" "update ltop windowtray power idle notifications launcher clipboard picker audio theme"
    "floating clock weather stocks silicon aerial update")
[ -z "${ONLY:-}" ] || GROUPS_OF=("$ONLY")

armed() {  # the arm's name -> "from to words popups", its anchor in the engine exactly once
    case "$1" in
        nofit) A=('return Math.max(0.1, Math.min(1, w > roomW' 'return Math.max(1, Math.min(1, w > roomW' "OVER" "aerial") ;;
        oneside) A=('for (const e of [opposite[C.wantEdge], "bottom", "top", "left", "right"]) {' 'for (const e of []) {' "TOO SMALL" "stocks") ;;
        mute) A=('if (!z || !(z.width > 0 && z.height > 0))' 'if (true)' "TOO SMALL" "weather") ;;
        firstlook) A=('const least = P.contentItem && P.contentItem.detailSize ? P.contentItem.detailSize : null;' 'const least = null;' "TOO SMALL" "silicon") ;;
        *) return 1 ;;
    esac
}

one() {  # tree size popups: a shell of its own, its lines
    local d log rc
    d=$(mktemp -d "$SCRATCH/pfp.XXXXXX"); mkdir -p "$d"/{cfg/theme,state,cache,rt}; chmod 700 "$d/rt"; log="$d/run.log"
    printf '{"theme":"eva","mode":"dark"}\n' > "$d/cfg/theme/state.json"
    ( cd "$1" && env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE HOME="$d" XDG_RUNTIME_DIR="$d/rt" XDG_CONFIG_HOME="$d/cfg" XDG_STATE_HOME="$d/state" XDG_CACHE_HOME="$d/cache" \
        LARES_SLEEP_MONITOR=off QT_QUICK_BACKEND="$([ -n "${SHOTS:-}" ] && echo rhi || echo software)" PFP_OUT="$2" PFP_ONLY="${3#floating }" PFP_FLOAT="$([[ "$3" == floating* ]] && echo 1)" PFP_SHOTS="${SHOTS:-}" \
        timeout -k 5 110 quickshell -p tools/dev/qml/popup_fit_probe.qml > "$log" 2>&1 )
    out=$(rl_result "$NAME" "$log" "PFP RESULT .*"); rc=$?
    ! rl_isnoresult "$out" || printf 'PFP FAIL %s (%s): %s\n' "$2" "$3" "$out"
    rl_clean "$log" | grep -a "PFP" | sed "s/.*PFP \(ok  \|FAIL\) /PFP \1 $2 /; s/.*PFP RESULT/PFP RESULT/"
    rm -rf "$d"
    return $rc
}
export -f one rl_result rl_isnoresult rl_clean rl_noresult 2> /dev/null
export NAME SCRATCH SHOTS

if [ -n "${ARM:-}" ]; then
    bad=0
    try() {  # one arm in a tree of its own
        local a=$1 t out
        armed "$a" || { echo "unknown ARM $a"; return 3; }
        t=$(mktemp -d "$SCRATCH/pfa.XXXXXX"); rsync -a --exclude-from tools/dev/copy_excludes.txt ./ "$t/" || return 1
        python3 - "$t/$EN" "${A[0]}" "${A[1]}" <<'PY' || { rm -rf "$t"; return 3; }
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
if s.count(a) != 1:
    print("ARM anchor found %d times: %r" % (s.count(a), a[:80])); sys.exit(2)
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY
        out=$(one "$t" "1366x768@1" "${A[3]}"); rm -rf "$t"
        if printf '%s\n' "$out" | grep -a "PFP FAIL" | grep -aqF "${A[2]}"; then
            echo "ARM $a: failed as it must ($(printf '%s\n' "$out" | grep -a "PFP FAIL" | grep -aF "${A[2]}" | head -1 | cut -c1-150))"; return 0
        fi
        echo "ARM $a: still PASSES (toothless), or failed on other words"; printf '%s\n' "$out" | tail -3; return 1
    }
    if [ "$ARM" = all ]; then
        pids=()
        for a in nofit oneside mute firstlook; do
            try "$a" & pids+=($!)
            [ "${#pids[@]}" -lt 3 ] || { wait "${pids[0]}" || bad=1; pids=("${pids[@]:1}"); }
        done
        for p in "${pids[@]}"; do wait "$p" || bad=1; done
        echo "$NAME ARMS $([ "$bad" = 0 ] && echo PASS || echo FAIL)"; exit "$bad"
    fi
    try "$ARM"; rc=$?
    [ "$rc" = 0 ] && echo "$NAME RESULT FAIL (ARM $ARM)" || echo "$NAME RESULT PASS (ARM $ARM is toothless)"
    exit 1
fi

runs=0 list=()
for z in $SIZES; do
    for g in "${GROUPS_OF[@]}"; do
        # (the floating ones follow the same rule: once, at the first size)
        [[ "$g" == floating* && "$z" != "${SIZES%% *}" && -z "${ONLY:-}" ]] || { list+=("$z" "$g"); runs=$((runs + 1)); }
    done
done
out=$(printf '%s\0' "${list[@]}" | xargs -0 -n2 -P3 bash -c 'one . "$1" "$2"' _)
printf '%s\n' "$out" | grep -a "PFP FAIL"
[ -z "${ONLY:-}" ] || printf '%s\n' "$out" | grep -a "PFP ok"
passed=$(printf '%s\n' "$out" | grep -ac "PFP RESULT PASS")
if [ "$passed" = "$runs" ] && ! printf '%s\n' "$out" | grep -aq "PFP FAIL"; then
    echo "$NAME RESULT PASS ($(printf '%s\n' "$out" | grep -ac "PFP ok") boxes at $(wc -w <<< "$SIZES") sizes)"; exit 0
fi
echo "$NAME RESULT FAIL ($passed of $runs runs passed)"; exit 1

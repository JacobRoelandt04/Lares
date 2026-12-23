#!/usr/bin/env bash
# curtain_styles_probe.sh -- the theme curtain's eight styles (radial, peel, louvres, herringbone, hexes, argyle, chevron, truchet), judged on pictures:
# tools/dev/qml/curtain_styles_probe.qml draws each style's REAL shaders (the stand-alone curtain_<style>.frag, and curtain_ghost.frag, which
# includes the same curtain_reveal.glsl as the live curtain's under / over / rest / ground) into a transparent sheet, offscreen (rhi) in a sandbox
# copy, and tools/dev/curtain_styles.py reads the alpha (= coverage) of every picture.
#
#   tools/dev/curtain_styles_probe.sh             CURTAIN_STYLES RESULT PASS | FAIL (<n> checks)
#   SHEET=1 OUT_SHEET=<png> tools/dev/curtain_styles_probe.sh    the filmstrip: every style (rows) at p = .15 .35 .55 .75 .9, origin in the middle
#   OLD_REV=<rev> tools/dev/curtain_styles_probe.sh   also draws radial / peel / louvres from <rev>'s packs: the stand-alone shells must give 0
#                                                 differing pixels against them (the thin form of the old three)
#   ARM=all | noorder | loosebound | seam         the fault, patched into the sandbox copy (anchor checked), must go red on its own needle
#
# Per style x origin (corner, middle, edge) x size (640x360, 960x540: the 16:9 of 1920 and 2880, a third and a half... scaled down so a
# sheet of 25 cells grabs in a second; the cells are px, so a screen has fewer of them, the same code paths):
#   (1) p = 0 is the picture exactly (alpha 255, colour within one level of the picture drawn plain) and p = 1 has alpha 0 everywhere
#   (2) coverage never rises as p grows (24 steps, one level of noise; the stand-alone radial / peel draw a shadow that rises by design, so
#       theirs is read in the live form)
#   (3) localFade agrees: CurtainFade.bounds (the code ThemeWipe runs) gives a, b for ~200 random rects per style; at p = a - eps the rect is
#       whole, at p = b + eps it is gone
#   (4) the stand-alone shell and the live include draw the same picture within two levels (louvres and the five new: the live include places a pixel as place + uv * size, the shell as uv * size, and a smoothstep makes that a level or two)
#   (5) the shader drew ink: at p = 0.5 some of the picture is gone and some is left
# A grab of a transparent item carries the coverage in its ALPHA (tools/dev/curtain_styles.py reads that and never an unpremultiplied colour of a
# faint pixel).
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-curtains}"
D="$(mktemp -d "${SCRATCH:-/tmp}/csp.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/state" "$D/cache"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"

if [ "${ARM:-}" = all ]; then
    rc=0
    for a in noorder loosebound seam; do
        r=$(ARM=$a SANDBOX="$SANDBOX-$a" "$0" 2>&1 | tail -1)
        echo "$r"
        case "$r" in *"failed as it must"*) ;; *) rc=1 ;; esac
    done
    exit $rc
fi

ARMCMD="" NEEDLE=""
arm() {   # arm <file> <old> <new>   (several may be chained: each must match exactly once)
    local n=${ARMN:-0}; ARMN=$((n + 1))
    printf '%s' "$2" > "$D/arm$n.from"; printf '%s' "$3" > "$D/arm$n.to"
    ARMCMD="$ARMCMD python3 -c 'import sys; p=sys.argv[1]; a=open(sys.argv[2]).read(); b=open(sys.argv[3]).read(); s=open(p).read(); sys.exit(\"ARM anchor gone\") if s.count(a)!=1 else open(p,\"w\").write(s.replace(a,b))' $1 $D/arm$n.from $D/arm$n.to || exit 9;"
}
REBAKE=""
case "${ARM:-}" in
    "") ;;
    noorder)   # the hexes' delay ignores where the line starts
        arm modules/common/components/shaders/curtain_reveal.glsl 'curtainHexN(cen - origin) /' 'curtainHexN(cen) /'
        REBAKE=1; NEEDLE="localFade" ;;
    loosebound)   # localFade's b is 10 % too early
        arm modules/shell/CurtainFade.js 'return [D * dl2[0], D * dl2[1] + (1 - D)];' 'return [D * dl2[0], D * dl2[1] + (1 - D) - 0.1 * (D * (dl2[1] - dl2[0]) + (1 - D))];'
        NEEDLE="localFade" ;;
    seam)      # hexes: no guard on lp <= 0 and the edge without its one pixel of growth
        arm modules/common/components/shaders/curtain_reveal.glsl 'float lp = curtainLp(curtainHexN(cen - origin) / max(curtainHexN(m), 1.0));
    if (lp <= 0.0)
        return 1.0;' 'float lp = curtainLp(curtainHexN(cen - origin) / max(curtainHexN(m), 1.0));'
        arm modules/common/components/shaders/curtain_reveal.glsl '    float dist = curtainHexN(dr);
    float cov = curtainEdge(hw, dist);' '    float dist = curtainHexN(dr);
    float cov = clamp(hw - dist + 0.5, 0.0, 1.0) * smoothstep(0.0, 1.0, hw);'
        REBAKE=1; NEEDLE="p=0" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

OLDARG=""
if [ -n "${OLD_REV:-}" ]; then
    mkdir -p "$D/old"
    for n in radial peel louvres; do git show "$OLD_REV:modules/common/components/shaders/curtain_$n.frag.qsb" > "$D/old/curtain_$n.frag.qsb" || { echo "CURTAIN_STYLES RESULT FAIL (no $n pack at $OLD_REV)"; exit 1; }; done
    OLDARG="--old $D/old"
fi
if [ -n "${SHEET:-}" ]; then python3 -I tools/dev/curtain_styles.py plan "$D" --sheet; else python3 -I tools/dev/curtain_styles.py plan "$D" $OLDARG; fi

BAKECMD=""
[ -z "$REBAKE" ] || BAKECMD="tools/dev/bake_shaders.sh curtain_ > $D/bake.log 2>&1 || { cat $D/bake.log; exit 8; };"
run='set -e; '"$ARMCMD $BAKECMD"'
env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi JOBS='"$D"'/jobs.json XDG_CONFIG_HOME='"$D"'/cfg XDG_STATE_HOME='"$D"'/state XDG_CACHE_HOME='"$D"'/cache timeout 1500 quickshell -p tools/dev/qml/curtain_styles_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
sbrc=$?
warn=$(rl_clean "$D/log" | rl_platform_noise | grep -a -E 'WARN|ERROR|Unable to assign|Binding loop|non-existent|TypeError|ReferenceError|Failed to find shader|Failed to compile' | grep -a -v 'window masks' | head -5)
if [ -n "${ARM:-}" ]; then
    if rl_has "$D/log" 'ARM anchor gone'; then echo "ARM $ARM: its anchor is gone -- it proves nothing"; exit 1; fi
    if ! rl_has "$D/log" 'CSP DONE'; then KEEP=1; echo "ARM $ARM: the armed copy did not load -- it proves nothing ($D/log)"; exit 1; fi
    python3 -I tools/dev/curtain_styles.py judge "$D" "$D/log" > "$D/judge" 2>&1
    if grep -a '^CS FAIL' "$D/judge" | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    KEEP=1; echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it ($D/judge)"; exit 1
fi
if ! rl_has "$D/log" 'CSP DONE'; then KEEP=1; rl_noresult CURTAIN_STYLES "$D/log"; exit 1; fi
if [ -n "${SHEET:-}" ]; then
    python3 -I tools/dev/curtain_styles.py sheet "$D" "${OUT_SHEET:-$D/sheet.png}" || exit 1
    echo "CURTAIN_STYLES sheet ${OUT_SHEET:-$D/sheet.png}"
    echo "CURTAIN_STYLES RESULT PASS (sheet)"
    exit 0
fi
python3 -I tools/dev/curtain_styles.py judge "$D" "$D/log" $OLDARG > "$D/judge" 2>&1
jrc=$?
cat "$D/judge"
[ -z "$warn" ] || { echo "CSP FAIL warnings: $warn"; jrc=1; }
n=$(grep -a -o -E '^CS [0-9]+ checks' "$D/judge" | grep -o -E '[0-9]+' | head -1)
if [ "$jrc" = 0 ]; then echo "CURTAIN_STYLES RESULT PASS (${n:-?} checks)"; else KEEP=${KEEP:-}; echo "CURTAIN_STYLES RESULT FAIL"; fi
exit $jrc

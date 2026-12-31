#!/usr/bin/env bash
# player_swap_probe.sh -- the player's popup while the player changes under it (tools/dev/qml/player_swap_probe.qml): one record for another with its own
# choreography, the sidebar that goes with the library, the name on the card and its list.
#
#   tools/dev/player_swap_probe.sh            PLAYERSWAP RESULT PASS | FAIL (<n>/<n>)      SHOTS=<dir> keeps pictures of the swap
#   ARM=placed    the new player's record is just laid down                  -> "its record is put away" red
#   ARM=sidebar   the sidebar stays out for a player without a library        -> "the sidebar went in" red
#   ARM=nomenu    the list's choice reaches nobody                            -> "..." red
#   ARM=typing    letters open the search of a library that is not there      -> "letters open no search" red
#   ARM=all       every one of them, two at a time: PLAYERSWAP ARMS RESULT PASS | FAIL
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
set -- "$PWD/tools/dev/${0##*/}"
if [ "${ARM:-}" = all ]; then
    out=$(printf '%s\n' placed sidebar nomenu typing | SANDBOX="${SANDBOX:-/tmp/lares-sandbox-player-swap}" xargs -P 2 -I{} sh -c 'ARM={} SANDBOX="$SANDBOX-{}" "$0" 2>&1 | tail -1' "$1")
    printf '%s\n' "$out"
    [ "$(printf '%s\n' "$out" | grep -c 'failed as it must$')" = 4 ] && { echo "PLAYERSWAP ARMS RESULT PASS"; exit 0; }
    echo "PLAYERSWAP ARMS RESULT FAIL"; exit 1
fi
D="$(mktemp -d "${SCRATCH:-/tmp}/psw.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
export ARMF=modules/bar/player/components/AudioPlayerPopup.qml A="" B="" SANDBOX="${SANDBOX:-/tmp/lares-sandbox-player-swap}"
case "${ARM:-}" in
    "") ;;
    placed)  A='        if (root._onPlatter === "") {
            root._platterArt = "";' B='        if (true) {
            root._platterArt = "";' NEEDLE='Spotify began first' ;;
    sidebar) A='root.browseOpen && !root.compact && root._hasLibrary' B='root.browseOpen && !root.compact' NEEDLE='the sidebar went in' ;;
    nomenu)  A='root.choice.pick(id)' B='{}' NEEDLE='\.\.\.' ;;
    typing)  A='        if (!root._hasLibrary)
            return false;
' B='' NEEDLE='letters open no search' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
mkdir -p "$D/cfg/theme" "$D/state" "$D/cache" "${SHOTS:-$D/shots}"
echo "{\"theme\":\"eva\",\"mode\":\"${MODE:-light}\"}" > "$D/cfg/theme/state.json"
python3 - "$D/music/Albums" <<'PY'
import os, sys
from PIL import Image, ImageDraw
for name, a, b in (("Mira Lund - Station to Sea", (28, 74, 92), (236, 178, 88)), ("The Low Tides - Salt", (120, 40, 60), (240, 220, 200))):
    d = os.path.join(sys.argv[1], name)
    os.makedirs(d)
    im = Image.new("RGB", (400, 400), a)
    g = ImageDraw.Draw(im)
    g.ellipse((90, 60, 310, 280), fill=b)
    g.rectangle((0, 280, 400, 300), fill=b)
    im.save(os.path.join(d, "cover.jpg"))
    for i in range(6):
        open(os.path.join(d, "%02d Song %d.flac" % (i + 1, i + 1)), "w").close()
PY
cat > "$D/run.sh" <<RUN_EOF
if [ -n "\$A" ]; then
    python3 -c 'import os, sys
f, a, b = os.environ["ARMF"], os.environ["A"], os.environ["B"]
s = open(f).read()
sys.exit("ARMLOST") if s.count(a) != 1 else open(f, "w").write(s.replace(a, b, 1))' || { echo ARMLOST; exit 3; }
fi
env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CONFIG_HOME="$D/cfg" XDG_STATE_HOME="$D/state" XDG_CACHE_HOME="$D/cache" PSW_MUSIC="$D/music" \
    PSW_SHOTS="${SHOTS:-}" timeout 100 quickshell -p tools/dev/qml/player_swap_probe.qml
RUN_EOF
tools/dev/sandbox.sh tools/dev/notifications_bus.sh bash "$D/run.sh" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o 'PSW .*' | grep -a -v 'PSW DONE'
if [ -n "${ARM:-}" ]; then
    if rl_has "$D/log" 'ARMLOST'; then echo "ARM $ARM: its anchor matched nothing -- it proves nothing"; exit 1; fi
    if rl_clean "$D/log" | grep -a -E -q "PSW FAIL $NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    rl_has "$D/log" 'PSW DONE' || { echo "ARM $ARM: the armed copy did not load -- it proves nothing"; exit 1; }
    echo "ARM $ARM: DID NOT FAIL on '$NEEDLE' -- the probe cannot see it"; exit 1
fi
rl_has "$D/log" 'PSW DONE' || { KEEP=1; rl_noresult PLAYERSWAP "$D/log"; exit 1; }
noise=$(rl_clean "$D/log" | rl_platform_noise | grep -aE '^\s*(WARN|ERROR)|Unable to assign|Binding loop|TypeError|ReferenceError' | grep -av 'portal\|HYPRLAND_INSTANCE' | sort | uniq -c | head -8)
[ -z "$noise" ] || printf 'PSW warnings FAIL\n%s\n' "$noise"
n=$(rl_clean "$D/log" | grep -aoE 'PSW DONE .*' | grep -oE '[0-9]+/[0-9]+')
if [ -z "$noise" ] && rl_has "$D/log" 'PSW DONE PASS'; then echo "PLAYERSWAP RESULT PASS ($n)"; exit 0; fi
echo "PLAYERSWAP RESULT FAIL ($n)"; exit 1

#!/usr/bin/env bash
# player_others_probe.sh -- other programs' players (MPRIS) on the record: modules/common/components/PlayerChoice.qml, OtherPlayer.qml, WebCovers.qml and
# the media keys (modules/osd/data/sources/MpdSource.qml), against programs on a PRIVATE bus (player_others_bus.py) and a web server on this machine.
# The rules alone, without a bus: tools/dev/player_rules_cases.js.
#
#   tools/dev/player_others_probe.sh          PLAYEROTHERS RESULT PASS | FAIL (<n>/<n> checks)
#   ARM=pieces     a song is taken from its first piece                    -> "said in three pieces" / "one song, one card" red
#   ARM=noyield    a breath between two songs loses the record             -> "for a breath" red
#   ARM=forgetful  the hand's choice is not remembered                     -> "stands beside one that plays" red
#   ARM=anybytes   whatever the web sends is kept as a cover               -> "no picture" red
#   ARM=nohold     the library being out holds nothing                     -> "the library is out" red
#   ARM=mpdkeys    the keys are mpd's, whoever has the record              -> "the media key goes to" red
#   ARM=twin       VLC's two names are two players                         -> "named once" red
#   ARM=all        every one of them, three at a time: PLAYEROTHERS ARMS RESULT PASS | FAIL
set -u
cd "$(dirname "$0")/../.." || exit 1
set -- "$PWD/tools/dev/${0##*/}"
. tools/dev/result_lib.sh
if [ "${ARM:-}" = all ]; then
    out=$(printf '%s\n' pieces noyield forgetful anybytes nohold mpdkeys twin | SANDBOX="${SANDBOX:-/tmp/lares-sandbox-player-others}" xargs -P 3 -I{} sh -c 'ARM={} SANDBOX="$SANDBOX-{}" "$0" 2>&1 | tail -1' "$1")
    printf '%s\n' "$out"
    [ "$(printf '%s\n' "$out" | grep -c 'failed as it must$')" = 7 ] && { echo "PLAYEROTHERS ARMS RESULT PASS"; exit 0; }
    echo "PLAYEROTHERS ARMS RESULT FAIL"; exit 1
fi
D="$(mktemp -d "${SCRATCH:-/tmp}/plo.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
C=modules/common/components ARMF="" A="" B="" NEEDLE=""
case "${ARM:-}" in
    "") ;;
    pieces)    ARMF=$C/OtherPlayer.qml A='property int settleMs: 200' B='property int settleMs: 1' NEEDLE='PLO FAIL (a song of its own|a song said)' ;;
    noyield)   ARMF=$C/PlayerChoice.qml A='if (here && !waited && ' B='if (false && ' NEEDLE='PLO FAIL it stops for a breath' ;;
    forgetful) ARMF=$C/PlayerChoice.qml A='root._pick = { id: id, at: root._count };' B='' NEEDLE="PLO FAIL the hand's choice stands" ;;
    anybytes)  ARMF=$C/WebCovers.qml A='*) rm -f "$3.part"; exit 1 ;;' B='*) e=png ;;' NEEDLE='PLO FAIL a cover that is no picture' ;;
    nohold)    ARMF=$C/PlayerChoice.qml A='if (here && root.hold && ' B='if (false && ' NEEDLE='PLO FAIL the library is out' ;;
    twin)      ARMF=$C/PlayerRules.js A='return busName(bus) === "vlc" && ' B='return false && ' NEEDLE='PLO FAIL another BEGINS' ;;
    mpdkeys)   ARMF=tools/dev/qml/player_others_probe.qml A='backend: choice.player' B='backend: daemon' NEEDLE='PLO FAIL the media key goes to' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
mkfifo "$D/fifo"; : > "$D/bus.log"
export SANDBOX="${SANDBOX:-/tmp/lares-sandbox-player-others}" ARMF A B
cat > "$D/run.sh" <<RUN_EOF
if [ -n "\$ARMF" ]; then
    python3 -c 'import os, sys
f, a, b = os.environ["ARMF"], os.environ["A"], os.environ["B"]
s = open(f).read()
sys.exit("ARMLOST") if a not in s else open(f, "w").write(s.replace(a, b, 1))' || { echo ARMLOST; exit 3; }
fi
python3 tools/dev/player_others_bus.py "$D/fifo" "$D/bus.log" & bus=\$!
for _ in \$(seq 100); do grep -q UP "$D/bus.log" && break; sleep 0.05; done
env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CACHE_HOME="$D/cache" PLO_FIFO="$D/fifo" PLO_LOG="$D/bus.log" \
    timeout 120 quickshell -p tools/dev/qml/player_others_probe.qml
kill \$bus
RUN_EOF
tools/dev/sandbox.sh tools/dev/notifications_bus.sh bash "$D/run.sh" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o 'PLO .*' | grep -a -v 'PLO RESULT'
if [ -n "${ARM:-}" ]; then
    if rl_has "$D/log" 'ARMLOST'; then echo "ARM $ARM: its anchor matched nothing -- it proves nothing"; exit 1; fi
    if rl_clean "$D/log" | grep -a -E -q "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    rl_has "$D/log" 'PLO RESULT' || { echo "ARM $ARM: the armed copy did not load -- it proves nothing"; exit 1; }
    echo "ARM $ARM: DID NOT FAIL on '$NEEDLE' -- the probe cannot see it"; exit 1
fi
res=$(rl_result PLAYEROTHERS "$D/log" 'PLO RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
printf '%s\n' "$res" | sed 's/^PLO RESULT/PLAYEROTHERS RESULT/'
exit $rc

#!/usr/bin/env bash
# clock_timers_probe.sh -- end-to-end probe for clock timers rolling, hybrid S/P
# calendar overlays, Pomodoro history, alarm 17:60 / ringing / editing, and shortcuts.
#
#   tools/dev/clock_timers_probe.sh            CLOCKTIMERS RESULT PASS | FAIL
#   ARM=<name> tools/dev/clock_timers_probe.sh fault check in sandbox copy
#   ARM=all tools/dev/clock_timers_probe.sh    every arm in turn
#     alarm1760       puts back float tgt%60 rounding       -> "CT FAIL alarm: never displays 17:60"
#     nofetch         skips range load on month change      -> "CT FAIL swipe while latched: new range requested"
#     stophundredths  disables DigitCells suffix fast-path  -> "CT FAIL sw: hundredths keep prefix roll alive"
#     nolatch         disables short-tap S latching         -> "CT FAIL tap S: latched on"
#     noringing       ignores t.ringing.alarm in _shownAlarm -> "CT FAIL ringing alarm: shows its own time & label"
#     btnjitter       reverts primaryAction width to odd/even -> "CT FAIL button rescale: Start->Start focus zero screenX jitter"
#     touchskip       drops WheelStepper touchpad cooldown  -> "CT FAIL touchpad burst: alarm steps at most 1 min"
#     headerdip       fades AppointmentList on _pomoF       -> "CT FAIL pomo overlay: weekday header never fades mid-transition"
#     longdefault     forces continueCycle=true on long brk -> "CT FAIL pomo long break default stop: finishes idle & 50m later return never penalizes"
#     lockaway        ignores locked away spans on break    -> "CT FAIL pomo lock away: locked past break end excused as 'away'"
#     excusetoggle    includes excused breaks in breakAvg   -> "CT FAIL pomo manual excuse: one-click toggle excuses break & restores 100%"
#     stale2501       reverts _words to stale card.now      -> "CT FAIL start/resume: never flashes stale >remaining figure"
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh

if [ "${ARM:-}" = all ]; then
    rc=0
    for a in alarm1760 nofetch stophundredths nolatch noringing btnjitter touchskip headerdip longdefault lockaway excusetoggle stale2501; do
        out=$(ARM="$a" bash "$0" 2>&1); printf '%s\n' "$out" | grep -a '^ARM ' | tail -1
        printf '%s\n' "$out" | grep -aq "^ARM $a: failed as it must" || rc=1
    done
    [ "$rc" -eq 0 ] && echo "CLOCKTIMERS ARMS RESULT PASS" || echo "CLOCKTIMERS ARMS RESULT FAIL"
    exit "$rc"
fi

D="$(mktemp -d "${SCRATCH:-/tmp}/ct.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
ARMCMD="" NEEDLE=""
TC=modules/clock/timers/TimersCard.qml
PC=modules/clock/ClockPopupContent.qml
DC=modules/common/components/DigitCells.qml
RB=modules/common/components/RaisedButton.qml
PH=modules/clock/data/pomo_history.js
TJ=modules/clock/data/timers.js
case "${ARM:-}" in
    "") ;;
    alarm1760)
        ARMCMD="grep -q 'const totalMin = ((Math.round(al.hour' $TC && sed -i 's|const totalMin = ((Math.round(al.hour \* 60 + al.minute) % 1440) + 1440) % 1440;|const _t = card._alarmTarget(); const totalMin = _t;|; s|const hh = Math.floor(totalMin / 60), mm = totalMin % 60;|const hh = Math.floor(totalMin / 60) % 24, mm = Math.round(totalMin % 60);|' $TC"
        NEEDLE='CT FAIL alarm: never displays 17:60' ;;
    nofetch)
        ARMCMD="grep -q 'on_TintFetchSpanChanged:' $PC && sed -i '/on_TintFetchSpanChanged:/,/^[[:space:]]*}/ s|root._requestTintRange();||' $PC"
        NEEDLE='CT FAIL swipe while latched: new range requested' ;;
    stophundredths)
        ARMCMD="grep -q 'if (same && !anyRoll && limit < len' $DC && sed -i 's|if (same && !anyRoll && limit < len|if (false \&\& same \&\& !anyRoll \&\& limit < len|' $DC"
        NEEDLE='CT FAIL sw: hundredths keep prefix roll alive' ;;
    nolatch)
        ARMCMD="grep -q 'root._tintLatched = true;' $PC && sed -i 's|root._tintLatched = true;|root._tintLatched = false;|' $PC"
        NEEDLE='CT FAIL tap S: latched on' ;;
    noringing)
        ARMCMD="grep -q 'const r = t.ringing && t.ringing.alarm' $TC && sed -i 's|const r = t.ringing && t.ringing.alarm ? t.ringing.alarm : null;|const r = null;|' $TC"
        NEEDLE='CT FAIL ringing alarm: shows its own time & label' ;;
    btnjitter)
        ARMCMD="grep -q '2 \* Math.round(card._mixOver' $TC && sed -i 's|width: 2 \* Math.round(card._mixOver(card._hasAction, v => card._actionWidth(v)) / 2)|width: Math.round(card._mixOver(card._hasAction, v => card._actionWidth(v)))|' $TC && sed -i 's|x: Math.round(btn._hostX + (btn.width - label.implicitWidth) / 2) - btn._hostX|anchors.centerIn: parent|' $RB"
        NEEDLE='CT FAIL button rescale: Start->Start focus zero screenX jitter' ;;
    touchskip)
        ARMCMD="grep -q 'property int windCooldownMs: 200' $TC && sed -i 's|property int windCooldownMs: 200|property int windCooldownMs: 0|; s|property real windPixelUnits: 1000|property real windPixelUnits: 120|' $TC"
        NEEDLE='CT FAIL touchpad burst: alarm steps at most 1 min' ;;
    headerdip)
        ARMCMD="grep -q 'overlayExtent: root._pomoF' $PC && sed -i 's|overlayExtent: root._pomoF|overlayExtent: root._pomoF; opacity: 1 - root._pomoF * 0.1|' $PC"
        NEEDLE='CT FAIL pomo overlay: weekday header never fades mid-transition' ;;
    longdefault)
        ARMCMD="grep -q 'if (!p.continueCycle)' $TJ && sed -i 's|if (!p.continueCycle)|if (false \&\& !p.continueCycle)|' $TJ"
        NEEDLE='CT FAIL pomo long break default stop: finishes idle & 50m later return never penalizes' ;;
    lockaway)
        ARMCMD="grep -q 'var excusedAway = isOvershoot && awayMs > 0' $PH && sed -i 's|var excusedAway = isOvershoot && awayMs > 0|var excusedAway = false \&\& isOvershoot \&\& awayMs > 0|' $PH"
        NEEDLE='CT FAIL pomo lock away: locked past break end excused as '\''away'\''' ;;
    excusetoggle)
        ARMCMD="grep -q 'if (breaks\[i\].excused)' $PH && sed -i 's|if (breaks\[i\].excused)|if (false \&\& breaks[i].excused)|' $PH"
        NEEDLE='CT FAIL pomo manual excuse: one-click toggle excuses break & restores 100%' ;;
    stale2501)
        ARMCMD="grep -q 'const now = card._now();' $TC && sed -i 's|const now = card._now();|const now = card.now;|g' $TC && sed -i 's|return Math.max(0, cap > 0 ? Math.min(cap, left) : left);|return Math.max(0, left);|g' $TJ"
        NEEDLE='CT FAIL start/resume: never flashes stale >remaining figure' ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac

mkdir -p "$D/cfg/theme" "$D/state" "$D/cache"
printf '{"theme":"eva","mode":"dark"}\n' > "$D/cfg/theme/state.json"
run='set -e; '"${ARMCMD:+{ $ARMCMD; \} || { echo the line that $ARM breaks is gone; exit 3; \}; }"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CONFIG_HOME='"$D/cfg"' XDG_STATE_HOME='"$D/state"' XDG_CACHE_HOME='"$D/cache"' CLOCK_PROBE=1 timeout 60 quickshell -p tools/dev/qml/clock_timers_probe.qml'
SANDBOX="${SANDBOX:-/tmp/lares-sbx-clocktimers}" tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o 'CT .*' | grep -a -v 'CT RESULT'
if [ -n "${ARM:-}" ]; then
    if rl_clean "$D/log" | grep -a -q "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    if ! rl_has "$D/log" 'CT RESULT'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; KEEP=1; echo "$D/log"; exit 1; fi
    echo "ARM $ARM: DID NOT FAIL on '$NEEDLE' -- the probe cannot see it"; exit 1
fi
res=$(rl_result CLOCKTIMERS "$D/log" 'CT RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
printf '%s\n' "$res" | sed 's/^CT RESULT/CLOCKTIMERS RESULT/'
exit $rc

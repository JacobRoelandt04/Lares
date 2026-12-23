#!/usr/bin/env bash
# notif_links_probe.sh -- the links of a notification body (modules/notifications/data/Linkify.js, NotificationCard's body): on the real
# NotificationService, ToastEntry and NotificationRow (tools/dev/qml/notif_links_probe.qml), real synthetic clicks on the window, a STUB
# opener (no URL is ever opened). A sandbox copy, a private bus, private XDG dirs.
#
#   tools/dev/notif_links_probe.sh            NOTIF_LINKS RESULT PASS|FAIL (<n> checks)
#   ARM=<name> tools/dev/notif_links_probe.sh one fault in the snapshot; must FAIL on its own check
#   ARM=all                                   every arm: NOTIF_LINKS ARMS RESULT PASS|FAIL
#     nolinkify     a bare address is not made a link                                  -> K1 the stored body links
#     toastdismiss  a link click also runs the body click (the default action)         -> K2 toast: no default action
#     managerstays  the manager's card does not close the manager on a link             -> K4 manager: the link opens
# Every anchor is ONE line (`notif_arm` takes one).
set -u
export LARES_SLEEP_MONITOR=off
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-notiflinks}"
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
. tools/dev/fixtures/notifications/probe_lib.sh
. tools/dev/result_lib.sh
NAME=NOTIF_LINKS
PROBE=notif_links_probe.qml
notif_reexec tools/dev/notif_links_probe.sh
OUT="$SCRATCH/notif_links_probe"
mkdir -p "$OUT"
ARMS="nolinkify toastdismiss managerstays"
C=modules/notifications/parts/NotificationCard.qml

arm_of() {  # name -> file<TAB>from<TAB>to<TAB>needle
    case "$1" in
        nolinkify) printf '%s\t%s\t%s\t%s' modules/notifications/data/NotificationService.qml \
                       'body: Links.linkify(Markup.sanitize(body)), bodyText' 'body: Markup.sanitize(body), bodyText' "K1 the stored body links" ;;
        toastdismiss) printf '%s\t%s\t%s\t%s' "$C" \
                       '                    card.service.openLink(link, card.linkClosesManager);' \
                       '                    { card.service.openLink(link, card.linkClosesManager); card.service.activate(card.d.uid); }' "K2 toast: no default action" ;;
        managerstays) printf '%s\t%s\t%s\t%s' modules/notifications/manager/NotificationRow.qml \
                       '        linkClosesManager: true' '        linkClosesManager: false' "K4 manager: the link opens" ;;
        *) return 1 ;;
    esac
}

run_one() {  # cfg log
    notif_run "$1" "$PROBE" "$2"
    local out
    out=$(notif_lines "$2" NOTIF_LINKS)
    if ! printf '%s\n' "$out" | grep -q "NOTIF_LINKS RESULT"; then
        rl_noresult "$NAME" "$2"; return 2
    fi
    printf '%s\n' "$out"
    printf '%s\n' "$out" | grep -q "NOTIF_LINKS RESULT PASS" || return 1
    local w
    w=$(notif_warnings "$2")
    [ -z "$w" ] || { echo "warnings:"; printf '%s\n' "$w" | head -5; return 1; }
    # the stubbed opener must be the only way out: xdg-open was never run
    ! grep -q '^OPEN ' "$1/stub.log" || { echo "a real opener ran:"; grep '^OPEN ' "$1/stub.log" | head -3; return 1; }
    return 0
}

one_arm() {
    local a="$1" spec f from to needle cfg="$OUT/cfg_$1"
    spec=$(arm_of "$a") || { echo "ARM $a: unknown"; return 1; }
    IFS=$'\t' read -r f from to needle <<< "$spec"
    notif_snapshot "$cfg" "tools/dev/qml/$PROBE"
    notif_arm "$cfg/$f" "$from" "$to" || { echo "ARM $a: NOT PROVEN (its anchor is gone)"; return 1; }
    notif_run "$cfg" "$PROBE" "$OUT/arm_$a.log"
    local out
    out=$(notif_lines "$OUT/arm_$a.log" NOTIF_LINKS)
    if ! printf '%s\n' "$out" | grep -q "NOTIF_LINKS RESULT"; then echo "ARM $a: NOT PROVEN (the armed copy did not load)"; return 1; fi
    if printf '%s\n' "$out" | grep -q "NOTIF_LINKS RESULT PASS"; then echo "ARM $a: STAYED GREEN"; return 1; fi
    if printf '%s\n' "$out" | grep "FAIL" | grep -qF "$needle"; then echo "ARM $a: FAILED AS IT MUST ($needle)"; rm -rf -- "${cfg:?}"; return 0; fi
    echo "ARM $a: FAILED, BUT NOT ON ITS CHECK: $(printf '%s\n' "$out" | grep 'FAIL' | head -1)"; return 1
}

if [ "${ARM:-}" = all ]; then
    fail=0
    for a in $ARMS; do one_arm "$a" || fail=1; done
    [ "$fail" = 0 ] && echo "$NAME ARMS RESULT PASS" || echo "$NAME ARMS RESULT FAIL"
    exit $fail
elif [ -n "${ARM:-}" ]; then
    one_arm "$ARM"; exit $?
fi

cfg="$OUT/cfg"
notif_snapshot "$cfg" "tools/dev/qml/$PROBE"
run_one "$cfg" "$OUT/probe.log"; rc=$?
[ "$rc" = 2 ] && exit 1
if [ "$rc" = 0 ]; then echo "$NAME RESULT PASS ($(notif_lines "$OUT/probe.log" NOTIF_LINKS | grep -c 'NOTIF_LINKS PASS') checks)"; exit 0; fi
echo "$NAME RESULT FAIL (log: $OUT/probe.log)"; exit 1

#!/usr/bin/env bash
# popup_owner_probe.sh -- PopupOwner and EscapeLayers alone (docs/contracts/popup_owner.md): four small owners on the real engine, offscreen, in
# a sandbox copy (tools/dev/qml/popup_owner_probe.qml). The real owners over real services are shell_hosted_m1..m3's.
#
#   tools/dev/popup_owner_probe.sh             POPUP_OWNER RESULT PASS|FAIL
#   ARM=<name> tools/dev/popup_owner_probe.sh  one fault in the copy, which must fail the check named beside it; ARM=all: every one
#   ONLY_ARMS="a b"                            with ARM=all: only these
# Nothing touches the desktop: offscreen, a private config / cache / state home.
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
NAME=POPUP_OWNER
SCRATCH="${SCRATCH:-/tmp}"
P=modules/common/popup/PopupOwner.qml L=modules/common/popup/EscapeLayers.qml
# name | the check it must fail | file | anchor (exactly once) | fault
ARMS="absent|absent.opens-nothing|$P|!base.bar \|\| !base.ready \|\||!base.bar \|\|
middle|button.hangs-from-its-middle|$P|from.width / 2, from.height / 2|0, 0
between|button.hangs-from-its-middle|$P|Math.round(along)|along
nobykey|key.opens|$P|{ byKey: byKey }|{}
everykey|button.is-not-its-key|$P|{ byKey: byKey }|{ byKey: true }
nofresh|reopened.starts-afresh|$P|base._freshen(base.content);|
eager|asks-first.only-asks|$P|if (!base.popup.asksFirst)|if (true)
nooutlet|outlet.hangs-there|$P|!!base.outlet && !!base.outlet.bar|false
noflag|button.opens|$P|({ popupOpen: base.popupMine })|({ popupOpen: false })
lastfirst|escape.first-layer|$L|const l = root.layers[i];|const l = root.layers[root.layers.length - 2 - i] \|\| root.layers[i];
trytakes|escape.a-false-try-goes-on|$L|if (l.tries() === true)|if (l.tries() \|\| true)
detailalways|escape.closes-with-the-detail|$L|l.detail !== detail|false"
if [ "${ARM:-}" = all ]; then
    one() { ARM="$1" SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox-popup-owner}-$1" "$0"; rm -rf "${SANDBOX:-$SCRATCH/lares-sandbox-popup-owner}-$1"; }
    export SCRATCH; export -f one
    names="${ONLY_ARMS:-$(printf '%s\n' "$ARMS" | cut -d'|' -f1)}"
    res="$(printf '%s\n' $names | xargs -P 4 -I{} bash -c 'one {}' "$0" | grep "^ARM ")"
    printf '%s\n' "$res"
    if [ "$(printf '%s\n' "$res" | grep -c "failed as it must")" = "$(printf '%s\n' $names | wc -l)" ]; then echo "$NAME ARMS PASS"; exit 0; fi
    echo "$NAME ARMS FAIL"; exit 1
fi
D="$(mktemp -d "$SCRATCH/popupowner.XXXXXX")"
KEEP=0
trap '[ "$KEEP" = 1 ] || rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/cache" "$D/state"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"
: > "$D/arm"
if [ -n "${ARM:-}" ]; then
    printf '%s\n' "$ARMS" | grep "^$ARM|" > "$D/arm"
    [ -s "$D/arm" ] || { echo "unknown ARM=$ARM"; exit 2; }
fi
cat > "$D/patch.py" <<'PY'
import re, sys
line = open(sys.argv[1]).read().rstrip("\n")
if line:
    name, needle, path, a, b = [x.replace("\\|", "|") for x in re.split(r"(?<!\\)\|", line)]
    s = open(path).read()
    if s.count(a) != 1:
        sys.exit("ARM anchor %r: %d times" % (a, s.count(a)))
    open(path, "w").write(s.replace(a, b))
PY
run='set -e; python3 -I "'"$D"'/patch.py" "'"$D"'/arm"; env -u WAYLAND_DISPLAY XDG_CONFIG_HOME="'"$D/cfg"'" XDG_CACHE_HOME="'"$D/cache"'" XDG_STATE_HOME="'"$D/state"'" QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi RUN=1 timeout 120 quickshell -p tools/dev/qml/popup_owner_probe.qml > "'"$D"'/log" 2>&1 || true'
SANDBOX="${SANDBOX:-$SCRATCH/lares-sandbox-popup-owner}" tools/dev/sandbox.sh bash -c "$run" > "$D/run.log" 2>&1
grep -h "ARM anchor" "$D/run.log"
if [ -n "${ARM:-}" ]; then
    needle="$(cut -d'|' -f2 "$D/arm")"
    if ! rl_has "$D/log" "$NAME RESULT"; then
        KEEP=1; echo "ARM $ARM: the armed copy did not load -- it proves nothing"; rl_noresult "$NAME" "$D/log"; exit 1
    fi
    if rl_clean "$D/log" | grep -a -q "PO FAIL $needle "; then echo "ARM $ARM: failed as it must ($needle)"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL $needle -- the probe cannot see it"; exit 1
fi
rl_clean "$D/log" | grep -a -o 'PO \(ok  \|FAIL\) .*'
res="$(rl_result "$NAME" "$D/log")"; rc=$?
rl_isnoresult "$res" && KEEP=1
warn="$(rl_clean "$D/log" | grep -a -E 'WARN scene|TypeError|ReferenceError' | grep -a -v 'Cannot open' | head -3)"
if [ $rc = 0 ] && [ -n "$warn" ]; then printf '%s\n' "$warn"; res="$NAME RESULT FAIL (warnings)"; rc=1; fi
printf '%s\n' "$res"
exit $rc

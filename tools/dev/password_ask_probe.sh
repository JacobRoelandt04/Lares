#!/usr/bin/env bash
# password_ask_probe.sh -- PasswordAsk (modules/auth/data), the shell's side of the central password check
# (docs/contracts/password_auth.md), on a real AuthBroker with a fake helper: a wrong password asks again, the right one
# ends ok, a refusal ends as an error, both cancels end the card. tools/dev/qml/password_ask_probe.qml, offscreen, in a
# sandbox copy; nothing of the machine is asked (no PAM, no polkit).
#
#   tools/dev/password_ask_probe.sh              PASSWORD_ASK RESULT PASS | FAIL
#   ARM=noreopen tools/dev/password_ask_probe.sh  a wrong password does not reopen the prompt: "asks again" red
#   ARM=face     tools/dev/password_ask_probe.sh  the record asks for a face scan: "face-less" red
set -u
cd "$(dirname "$0")/../.." || exit 1
. tools/dev/result_lib.sh
export SANDBOX="${SANDBOX:-/tmp/lares-sbx-pap}"
D="$(mktemp -d "${SCRATCH:-/tmp}/pap.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$D"' EXIT
mkdir -p "$D/cfg/theme" "$D/state" "$D/cache"
printf '{"theme":"eva","mode":"light"}\n' > "$D/cfg/theme/state.json"
ARMCMD="" NEEDLE=""
arm() {   # arm <file> <old> <new>
    printf '%s' "$2" > "$D/arm.from"; printf '%s' "$3" > "$D/arm.to"
    ARMCMD="python3 -c 'import sys; p=sys.argv[1]; a=open(sys.argv[2]).read(); b=open(sys.argv[3]).read(); s=open(p).read(); sys.exit(\"ARM anchor gone\") if s.count(a)!=1 else open(p,\"w\").write(s.replace(a,b))' $1 $D/arm.from $D/arm.to; "
}
case "${ARM:-}" in
    "") ;;
    noreopen) arm modules/auth/data/PasswordAsk.qml 'state: "failed", prompt: root.promptText, isError: true,' 'state: "failed", isError: true,'; NEEDLE="asks again" ;;
    face) arm modules/auth/data/PasswordAsk.qml 'prompt: root.promptText, echo: false, face: "none"' 'prompt: root.promptText, echo: false, face: "scanning"'; NEEDLE="face-less" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
run='set -e; '"$ARMCMD"'env -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=rhi XDG_CONFIG_HOME='"$D"'/cfg XDG_STATE_HOME='"$D"'/state XDG_CACHE_HOME='"$D"'/cache timeout 60 quickshell -p tools/dev/qml/password_ask_probe.qml'
tools/dev/sandbox.sh bash -c "$run" > "$D/log" 2>&1
rl_clean "$D/log" | grep -a -o -E 'PAP (ok|FAIL) .*'
rl_clean "$D/log" | grep -a -E 'WARN|ERROR' | rl_platform_noise | head -5
if [ -n "${ARM:-}" ]; then
    if ! rl_has "$D/log" 'PAP RESULT'; then echo "ARM $ARM: the armed copy did not load -- it proves nothing"; cp "$D/log" "${TMPDIR:-/tmp}/password_ask_probe.log"; echo "PASSWORD_ASK RESULT FAIL (no result: ${TMPDIR:-/tmp}/password_ask_probe.log)"; exit 1; fi
    if rl_clean "$D/log" | grep -a 'PAP FAIL' | grep -a -q -F -- "$NEEDLE"; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
res=$(rl_result PASSWORD_ASK "$D/log" 'PAP RESULT .*'); rc=$?
if rl_isnoresult "$res"; then KEEP=1; printf '%s\n' "$res"; exit 1; fi
if rl_clean "$D/log" | grep -a -E 'WARN|ERROR' | rl_platform_noise | grep -q .; then echo "PASSWORD_ASK RESULT FAIL (warnings)"; exit 1; fi
printf '%s\n' "$res" | sed 's/^PAP RESULT/PASSWORD_ASK RESULT/'
exit $rc

#!/usr/bin/env bash
# dead_keys_env_probe.sh -- what a DEAD KEY writes reaches the items that read their keys themselves: a query typed at a list (modules/common/components/
# KeySink.qml), a password (ComposeKeys.qml in PasswordBuffer), and the lock opens with one. In a nested Hyprland (tools/dev/lock_env.sh) with the
# US-International layout, its keys pressed as a keyboard presses them (tools/dev/vkbd.c): the ' " ~ ^ ` of that layout, of the Belgian, French, German,
# Spanish and many others, are dead keys, and an item without a text field hears no letter from them.
#
#   tools/dev/dead_keys_env_probe.sh             DEAD_KEYS RESULT PASS | FAIL
#   ARM=<name> tools/dev/dead_keys_env_probe.sh  a fault in the TREE COPY; must fail the check named; ARM=all: every one
#     nofield     a query's field never takes the focus, as before it was there          -> K1
#     inside      it takes it inside the window's own signal                             -> K1
#     twice       a key it hands over goes its own way as well                           -> K2
#     plain       a password reads the keys' own text, as before                         -> K4
#     field       a password is given to a text field: letters overtake one another      -> K4
#     lock        the lock's buffer does                                                  -> K5
#
#   K1  a query typed at an item reads a ^ ñ é ' 2
#   K2  every key of it is heard once: by the item, and by the one above it when the item refuses it
#   K3  nothing stays in the field
#   K4  the same as a password, typed while the shell hangs: every character, in the order of the keys
#   K5  the lock (a tree copy, PAM = the scripted stub) opens with that password
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
PNAME=DEAD_KEYS
arm_check() { case $1 in nofield|inside) echo K1 ;; twice) echo K2 ;; plain|field) echo K4 ;; lock) echo K5 ;; esac; }
if [ "${ARM:-}" = all ]; then
    bad=0
    for a in nofield inside twice plain field lock; do
        line=$(ARM=$a "$0" 2>&1 | grep -a "^$PNAME ARM $a" | tail -1)
        echo "${line:-$PNAME ARM $a BAD (no verdict)}"
        case $line in *"FAILED AS IT MUST"*) ;; *) bad=1 ;; esac
    done
    [ "$bad" -eq 0 ] && { echo "$PNAME ARMS PASS"; exit 0; }
    echo "$PNAME ARMS FAIL"; exit 1
fi
. tools/dev/vkbd.sh
. tools/dev/lock_a1_lib.sh
a1_init deadkeys
trap a1_down EXIT
FAILED=""
check() { if [ "$2" = "$3" ]; then echo "$PNAME $1 PASS ($4)"; else FAILED="$FAILED $1"; echo "$PNAME $1 FAIL ($4: \"$2\", not \"$3\")"; fi; }
stop() { echo "$PNAME RESULT FAIL ($1)"; exit 1; }

vkbd_build "$W/vkbd" || stop "the virtual keyboard did not build"
a1_build_pam || stop "the PAM stub did not build"
SECRET="a^ñé'2"
a1_scripts "prompt Password:
expect $SECRET" 'sleep 60000'
a1_tree '{ "face": "off", "veil": "dimples", "veils": ["dimples"] }' || stop "the tree copy"
SCENE=tools/dev/qml/dead_keys_probe.qml
cp "$SCENE" "$T/$SCENE" 2> /dev/null
SINK=modules/common/components/KeySink.qml
BUFFER=modules/common/components/PasswordBuffer.qml
PART=both
arm() { a1_patch "$@" || stop "ARM anchor gone"; }
case ${ARM:-} in
    "") ;;
    nofield) PART=scene; arm $SINK '            root.forceActiveFocus();' '            ;' ;;
    inside) PART=scene; arm $SINK 'on_AskedChanged: Qt.callLater(root._take)' 'on_AskedChanged: root._take()' ;;
    twice) PART=scene; arm $SINK '    Keys.onPressed: event => event.accepted = true
' '' ;;
    plain) PART=scene; arm $BUFFER 'const text = root._keys.write(event);' 'const text = event.text;' ;;
    field) PART=scene; arm "$SCENE" '                property bool hung: false' '                property bool hung: false
                KeySink { onTyped: text => buffer.handleKey({ key: 0, modifiers: 0, text: text }) }' ;;
    lock) PART=lock; arm $BUFFER 'const text = root._keys.write(event);' 'const text = event.text;' ;;
    *) stop "no such ARM: $ARM" ;;
esac
a1_up OUTPUTS=1 || stop "the nested Hyprland"

press() { "$E" run env VK_LAYOUT=us VK_VARIANT=intl "$W/vkbd" "$@" sleep 200 > /dev/null 2>&1; }
# a, ^ and space, ~ and n, ' and e, ' and space, 2 -- Shift (42) comes between a dead key and its letter as it does for a hand
WORD=(tap 30 down 42 tap 7 up 42 tap 57 down 42 tap 41 up 42 tap 49 tap 40 tap 18 tap 40 tap 57 tap 3)

if [ "$PART" != lock ]; then
    "$E" run quickshell -p "$T/$SCENE" > "$W/scene.log" 2>&1 &
    QP=$!
    ok=0; for _ in $(seq 1 100); do grep -aq "DK ready" "$W/scene.log" && { ok=1; break; }; sleep 0.1; done
    [ $ok = 1 ] || stop "the scene did not load: $(tail -2 "$W/scene.log" | tr '\n' ' ' | cut -c1-200)"
    sleep 0.3
    press "${WORD[@]}" down 56 tap 30 up 56 tap 102 tap 14 tap 28 sleep 150 tap 42 "${WORD[@]}" tap 28
    for _ in $(seq 1 30); do grep -aq "DK left" "$W/scene.log" && break; sleep 0.1; done
    kill $QP 2> /dev/null; wait $QP 2> /dev/null
    said() { rl_clean "$W/scene.log" | sed -n "s/^.*DK $1 //p" | tr '\n' ' ' | sed 's/ $//'; }
    # (the Shift before it: the scene hangs on the first key it hears, and the a then waits with all the others)
    # in the query: a, Shift, Shift (their dead keys and letters are composed), 2, Alt and a, Home, Backspace, Enter -- and what it refuses, above.
    check K1 "$(said text)" "$SECRET" "the query"
    check K2 "$(said query) | $(rl_clean "$W/scene.log" | sed '/DK second/,$d' | sed -n 's/^.*DK above //p' | tr '\n' ' ' | sed 's/ $//')" \
        "65 16777248 16777248 50 16777251 65 16777232 16777219 16777220 | 16777248 16777248 16777251 65" "each key once"
    check K3 "$(said left)" '""' "nothing left in the field"
    check K4 "$(said secret)" "$SECRET" "the password, typed while the shell hangs"
fi
if [ "$PART" != scene ]; then
    a1_lock || stop "the lock did not start"
    a1_wait_log "LARESLOCK secure" 15 || stop "the lock did not come up: $(a1_lock_log | tail -2 | tr '\n' ' ' | cut -c1-200)"
    sleep 0.3
    press "${WORD[@]}" tap 28
    open=no; a1_wait_log "LARESLOCK unlocked" 6 && open=yes
    check K5 "$open" yes "the lock opens with $SECRET"
fi
if [ -n "${ARM:-}" ]; then
    case " $FAILED " in
        *" $(arm_check "$ARM") "*) echo "$PNAME ARM $ARM FAILED AS IT MUST ($(arm_check "$ARM"))" ;;
        *) echo "$PNAME ARM $ARM BAD (${FAILED:+failed$FAILED, }not $(arm_check "$ARM"))" ;;
    esac
fi
[ -z "$FAILED" ] && { echo "$PNAME RESULT PASS"; exit 0; }
echo "$PNAME RESULT FAIL ($FAILED )"; exit 1

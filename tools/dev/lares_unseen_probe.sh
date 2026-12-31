#!/usr/bin/env bash
# lares_unseen_probe.sh -- `lares doctor`'s first question with the REAL quickshell: the whole shell loaded unseen (modules/shell/ShellUnseen.qml), and
# the same with one mistake in the tree. No window, no compositor, no graphics card; a home of its own.
#
#   tools/dev/sandbox.sh tools/dev/lares_unseen_probe.sh     ends in LARES_UNSEEN RESULT PASS|FAIL
#
#   clean    on a Qt that has debug messages switched off for the whole system, as Fedora's (qtlogging.ini), and without the sound theme, as NixOS
#            (needs bwrap): it starts, without one warning; the size of the shell on each screen is what lares.jsonc says, or the screen's own;
#            the tree is as it was; no shell and no folder is left
#   module   a file imports a module that is not installed   -> no, that module and that file
#   type     a file uses a type that does not exist          -> no, that type and its line
#   late     a mistake that shows only while the shell runs  -> yes, and the warning; and quickshell's own word that it was built for another Qt
#   root     shell.qml itself does not parse                 -> no, Quickshell's own words
# The four faults are what proves that the clean run can fail. They run at the same time, each on a tree of links with one file of its own.
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=LARES_UNSEEN
W=$(mktemp -d "${TMPDIR:-/tmp}/lunseen.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/home/.config/quickshell/config" "$W/run" "$W/tmp"
chmod 700 "$W/run"
printf '#!/bin/sh\necho %s\n' "'"'[{"name":"A-1","width":2880,"height":1620,"scale":1.25,"transform":0},{"name":"B-1","width":3840,"height":2160,"scale":2,"transform":1}]'"'" > "$W/bin/hyprctl"
chmod +x "$W/bin/hyprctl"
printf '[Rules]\n*.debug=false\n' > "$W/qtlogging.ini"
echo '{ "scale": { "global": "auto", "outputs": { "B-1": { "global": 1.5 } } }, "modules": { "stocks": false } }' > "$W/home/.config/quickshell/config/lares.jsonc"

bare=()
[ ! -d /usr/share/sounds ] || ! command -v bwrap > /dev/null || bare=(bwrap --dev-bind / / --tmpfs /usr/share/sounds)
ask() {   # ask <name> <tree>: the doctor's answer about that tree, in $W/<name>.out
    local under=(); [ "$1" != clean ] || under=("${bare[@]}")
    env -u DISPLAY -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u XDG_STATE_HOME -u XDG_CONFIG_HOME HOME="$W/home" XDG_RUNTIME_DIR="$W/run" TMPDIR="$W/tmp" LARES_REPO="$2" LARES_HYPRCTL="$W/bin/hyprctl" \
        QT_LOGGING_CONF="$([ "$1" != clean ] || echo "$W/qtlogging.ini")" "${under[@]}" tools/shell/lares doctor > "$W/$1.out" 2>&1 < /dev/null
}
fault() {   # fault <name> <file> <sed>: a tree of links whose <file> has that mistake
    mkdir "$W/$1"; cp -as "$PWD/." "$W/$1/" 2> /dev/null; rm -f "$W/$1/.qmlls.ini"
    sed "$3" "$2" > "$W/$1.file"; ! cmp -s "$W/$1.file" "$2" || { echo "  FAIL $1: the line the mistake goes into is gone from $2"; touch "$W/bad"; }
    rm "$W/$1/$2"; mv "$W/$1.file" "$W/$1/$2"
    ask "$1" "$W/$1"
}
before=$(find . -path ./.git -prune -o -type f -newer "$W/bin/hyprctl" -print)
ask clean "$PWD" &
fault module modules/bridge/BridgeBarButton.qml '0,/^import QtQuick/s//import Nope.Media\nimport QtQuick/' &
fault type modules/clock/ClockBarOwner.qml '$ s/.*/    NoSuchType {}\n}/' &
fault late modules/shell/ShellFrame.qml 's/^    property bool prewarm: true$/&\n    Timer { running: true; interval: 1; onTriggered: { console.log("Quickshell was built against Qt 6.0.0 but the system has updated to another"); frame.width.nothing.more } }/' &
fault root shell.qml 's/^ShellRoot {/ShellRoot [/' &
wait
P=0 F=0
says() {   # says <name> <what is checked> <pattern>
    if grep -aqE -- "$3" "$W/$1.out"; then echo "  ok   $1: $2"; P=$(( P + 1 ))
    else echo "  FAIL $1: $2"; sed -n '/^does the shell/,/^this machine/p' "$W/$1.out" | sed 's/^/      /'; F=$(( F + 1 )); fi
}
says clean "it starts, without a warning" '^  starts +yes, in [0-9.]+ s\. Loaded unseen: '
says clean "each screen has the size lares.jsonc says, or its own" '^  screens +A-1 2880 x 1620 at 1\.25, the shell at 1\.25; B-1 2160 x 3840 at 2, the shell at 1\.5$'
says clean "it knows which Qt it ran on" '^  system .*Quickshell [0-9.]+, Qt 6\.[0-9.]+$'
says module "no: the module, and the file that asks for it" '^  starts +no: modules/bridge/BridgeBarButton\.qml:[0-9:]+ module "Nope\.Media" is not installed$'
says type "no: the type, and its line" '^  starts +no: modules/clock/ClockBarOwner\.qml:[0-9:]+ NoSuchType is not a type$'
says late "yes, and what it complains of" '^ +WARN scene: modules/shell/ShellFrame\.qml.*TypeError'
says late "and that quickshell was built for another Qt" '^  system .*, Qt 6\.[0-9.]+ \(quickshell was built for 6\.0\.0\)$'
says root "no: what Quickshell says of it" '^  starts +no: shell\.qml\[[0-9:]+\]: Expected token'
[ ! -e "$W/bad" ] || F=$(( F + 1 ))
left=$(ls -A "$W/tmp")$(for p in $(pgrep -x quickshell); do tr '\0' '\n' < "/proc/$p/environ" 2> /dev/null | grep -aF "$W/tmp"; done)
if [ -z "$left" ]; then echo "  ok   nothing is left of the five shells"; P=$(( P + 1 )); else echo "  FAIL something is left: $left"; F=$(( F + 1 )); fi
if [ "$before" = "$(find . -path ./.git -prune -o -type f -newer "$W/bin/hyprctl" -print)" ]; then echo "  ok   no file of the tree was written"; P=$(( P + 1 )); else echo "  FAIL a file of the tree was written"; F=$(( F + 1 )); fi
if [ "$F" -eq 0 ]; then echo "$NAME RESULT PASS ($P checks)"; else echo "$NAME RESULT FAIL ($F failed)"; fi
[ "$F" -eq 0 ]

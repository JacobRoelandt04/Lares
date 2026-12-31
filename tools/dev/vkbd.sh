# shellcheck shell=bash
# Sourced, never run: vkbd_build FILE builds the keyboard with real keycodes (tools/dev/vkbd.c) from its protocol; run from the repo's root.
vkbd_build() {
    local g xml=tools/stt/ime/protocols/virtual-keyboard-unstable-v1.xml rc
    g=$(mktemp -d "${SCRATCH:-/tmp}/vkbd.XXXXXX") || return 1
    # shellcheck disable=SC2046
    wayland-scanner client-header "$xml" "$g/virtual-keyboard-unstable-v1-client-protocol.h" && wayland-scanner private-code "$xml" "$g/vk-protocol.c" &&
        gcc -O2 -Wall -o "$1" -I "$g" tools/dev/vkbd.c "$g/vk-protocol.c" $(pkg-config --cflags --libs wayland-client xkbcommon)
    rc=$?
    rm -rf "$g"
    return $rc
}

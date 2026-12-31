# shellcheck shell=bash
# egl.sh -- glvnd's file of one EGL library (sourced by lares-lock and lares-lock-warm; bash).
egl_file() {   # egl_file mesa|nvidia: its path, 1 when this system has none (NixOS keeps them with its driver)
    local f
    for f in {/usr/share,/run/opengl-driver/share,/etc}/glvnd/egl_vendor.d/[0-9]*_"$1".json; do
        [ ! -f "$f" ] || { printf '%s' "$f"; return 0; }
    done
    return 1
}

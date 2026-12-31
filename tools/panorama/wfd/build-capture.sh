#!/usr/bin/env bash
# Build into this cast's private scratch directory. The trial and all its encoders reuse the same binary.
set -eu
src=$(dirname "$0")
out=$1
protocols=$(pkg-config --variable=pkgdatadir wayland-protocols)/staging
for p in ext-image-capture-source ext-image-copy-capture ext-foreign-toplevel-list; do
    wayland-scanner client-header "$protocols/$p/$p-v1.xml" "$out/$p.h"
    wayland-scanner private-code "$protocols/$p/$p-v1.xml" "$out/$p.c"
done
# FFmpeg 8 added dynamic sws_scale_frame. Older installations still scale in the encoder.
scale=()
if pkg-config --exists 'libswscale >= 9'; then
    scale=(-DCAST_SCALE)
    libs=(libswscale)
else
    libs=()
fi
# shellcheck disable=SC2046
cc -std=gnu11 -O2 -Wall -Wextra -Wno-unused-parameter "${scale[@]}" -I "$out" "$src/capture.c" "$out"/ext-*.c \
   $(pkg-config --cflags --libs wayland-client libavcodec libavformat libavutil "${libs[@]}") -o "$out/cast-capture"

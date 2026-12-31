#!/usr/bin/env bash
# release.sh -- builds the helpers for every distribution at once, in a container (docker), under the names helpers/get.sh looks for:
#
#   helpers/release.sh <outdir>        a helper whose build is in <outdir> already is left out
#
# GitHub runs it at every publish (.github/workflows/distros.yml); tools/dev/distros.sh runs it here, to try the same programs before that.
# The base decides where they run: they need its C library or a newer one (Debian 13: glibc 2.41). An older base does not do, its clang
# cannot build ltopd's eBPF program. libbpf goes into ltopd, because not every distribution installs it; libelf and zlib come with
# every Mesa. This file is part of the builds' names (get.sh): a change here makes new ones.
set -euo pipefail
[ -n "${1:-}" ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
want=()
for h in ltopd screentimed silicon_helper; do [ -s "$OUT/$(./get.sh --file "$h")" ] || want+=("$h"); done
[ "${#want[@]}" -gt 0 ] || { echo "release.sh: all of them are there"; exit 0; }

docker build -q -t lares-distros:helpers - > /dev/null <<'D'
FROM rust:1-trixie
LABEL lares-distros=image
RUN apt-get update -q && apt-get install -yq --no-install-recommends clang libbpf-dev libelf-dev zlib1g-dev libpam0g-dev \
 && rm /usr/lib/*/libbpf.so
D
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tar --exclude=target -cf - lares-pam "${want[@]}" | docker run --rm -i --label lares-distros=helpers lares-distros:helpers sh -euc '
    mkdir /b && cd /b && tar -xf - --no-same-owner
    for h in "$@"; do
        # (the static libbpf does not say what it needs itself)
        if [ "$h" = ltopd ]; then export RUSTFLAGS="-C link-arg=-lelf -C link-arg=-lz"; else unset RUSTFLAGS; fi
        (cd "$h" && cargo build --release --locked) >&2
    done
    tar -cf - */target/release/ltopd */target/release/screentimed */target/release/silicon-helper 2> /dev/null || true' - "${want[@]}" | tar -C "$tmp" -xf -
# a missing clang is only a warning to build.rs, and the program without its eBPF part looks fine
[[ " ${want[*]} " != *" ltopd "* ]] || grep -qa kretprobe/tcp_sendmsg "$tmp/ltopd/target/release/ltopd" || { echo "release.sh: ltopd came out without its eBPF program" >&2; exit 1; }
for h in "${want[@]}"; do
    f=$(./get.sh --file "$h")
    install -m 755 "$tmp/$h/target/release/${f%-*-*}" "$OUT/$f"
    echo "release.sh: $f"
done

#!/usr/bin/env bash
# get.sh -- puts a helper's program where its install.sh takes it from (helpers/<helper>/target/release/), so that nobody needs Rust:
#
#   helpers/get.sh ltopd|screentimed|silicon_helper      the build GitHub made of exactly these sources; where there is none, cargo's
#   helpers/get.sh --build <helper>                      cargo's, whatever GitHub has
#   helpers/get.sh --file <helper>                       only says what the build of these sources is called
#   helpers/get.sh --older <program> <helper>            true when these sources changed after that program was installed: an update brought new ones
#
# GitHub builds the helpers at every publish (helpers/release.sh, .github/workflows/distros.yml) into one release, `helpers`. A build carries
# the hash of its sources in its name, so a changed source, an older clone and another processor each get their own build or none, never
# a wrong one. As yourself, never as root: it installs nothing. LARES_HELPERS_URL is another place to look (a test: file:///folder).
set -euo pipefail
export LC_ALL=C
URL=${LARES_HELPERS_URL:-https://github.com/JacobRoelandt04/Lares/releases/download/helpers}
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
say() { printf 'get.sh: %s\n' "$*"; }
die() { say "$*" >&2; exit 1; }

HOW=fetch PROGRAM=""
case ${1:-} in
    --build|--file) HOW=${1#--}; shift ;;
    --older) HOW=older PROGRAM=${2:-}; shift 2 ;;
esac
H=${1:-} CRATES=("${1:-}")
case $H in
    ltopd) BIN=ltopd CRATES+=(lares-pam) ;;
    screentimed) BIN=screentimed ;;
    silicon_helper) BIN=silicon-helper ;;
    *) sed -n '2,/^set /p' "${BASH_SOURCE[0]##*/}" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
esac

FROM=()   # all that goes into it: its tests and its install.sh do not
for c in "${CRATES[@]}"; do for p in Cargo.toml Cargo.lock .cargo build.rs src bpf; do [ ! -e "$c/$p" ] || FROM+=("$c/$p"); done; done
if [ "$HOW" = older ]; then [ -n "$(find "${FROM[@]:-/dev/null}" -type f ! -name '*_tests.rs' -newer "$PROGRAM" -print -quit)" ]; exit; fi
# the build's name: the program, the processor, and the hash of its sources and of how it is built
FILE=$BIN-$(uname -m)-$(find release.sh "${FROM[@]}" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16)
[ "$HOW" != file ] || { echo "$FILE"; exit 0; }
[ "$(id -u)" != 0 ] || die "run it as yourself, not as root"

if [ "$HOW" = fetch ]; then
    mkdir -p "$H/target/release"
    tmp=$(mktemp "$PWD/$H/target/release/.$BIN.XXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    rc=0; curl -fsSL --connect-timeout 10 --retry 2 -o "$tmp" "$URL/$FILE" 2> /dev/null || rc=$?
    if [ "$rc" -eq 0 ]; then
        chmod 755 "$tmp"
        "$tmp" --help > /dev/null 2>&1 || rc=$?       # (2: it does not know the word, so it runs)
        if [ "$rc" -eq 2 ]; then
            mv -f -- "$tmp" "$H/target/release/$BIN"
            say "$BIN: GitHub's build of these sources ($FILE)"
            exit 0
        fi
        why="GitHub's build does not run on this system"
    elif [ "$rc" -eq 22 ] || [ "$rc" -eq 37 ]; then why="GitHub has no build of these sources for this processor ($FILE)"        # (37: a file:// that is not there)
    else why="the download failed (curl says $rc)"; fi
    say "$BIN: $why"
    command -v cargo > /dev/null || die "without it, it has to be built here, and cargo (Rust) is not installed. Just after an update, GitHub may need some minutes more: try again then"
fi
command -v cargo > /dev/null || die "cargo (Rust) is not installed"
say "$BIN: building it here with cargo"
cd "$H" && cargo build --release --locked

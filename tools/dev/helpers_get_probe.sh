#!/usr/bin/env bash
# helpers_get_probe.sh -- helpers/get.sh in a copy, with a folder as GitHub's release and a cargo that only writes down that it was asked:
# no network, nothing built, nothing installed. The real builds are tried by tools/dev/distros.sh, on every distribution.
#
#   tools/dev/helpers_get_probe.sh         HELPERS_GET RESULT PASS | FAIL
#   ARM=anyname     a build's name does not follow its sources      -> "a changed source"
#   ARM=norun       a download is taken without starting it         -> "a build that does not run here"
#   ARM=neverold    no program is ever older than its sources       -> "an update that changed them"
#   ARM=all         every one, each its own run
set -u
cd "$(dirname "$0")/../.." || exit 1
if [ "${ARM:-}" = all ]; then
    bad=0
    for a in anyname norun neverold; do out=$(ARM=$a "$0" 2>&1 | tail -1); echo "  $out"; [[ $out == *"failed as it must" ]] || bad=1; done
    [ "$bad" = 0 ] && { echo "HELPERS_GET ARMS PASS"; exit 0; }
    echo "HELPERS_GET ARMS FAIL"; exit 1
fi
W=$(mktemp -d "${SCRATCH:-/tmp}/hgp.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/release" "$W/bin" "$W/none"
rsync -a --exclude target helpers "$W/"
G=$W/helpers/get.sh
case ${ARM:-} in
    "") ;;
    anyname) sed -i 's/| cut -c1-16)$/| cut -c1-0)/' "$G" ;;
    neverold) sed -i 's/ -newer "$PROGRAM"/ -name nosuch/' "$G" ;;
    norun) sed -i 's|^        "$tmp" --help .*|        rc=2|' "$G" ;;
    *) echo "unknown ARM=$ARM"; exit 2 ;;
esac
[ -z "${ARM:-}" ] || ! cmp -s "$G" helpers/get.sh || { echo "ARM anchor gone"; exit 3; }
for p in bash cat chmod cut dirname find id mkdir mktemp mv rm sed sha256sum sort uname xargs curl; do ln -s "$(type -P $p)" "$W/none/$p"; done     # a machine without cargo
printf '#!/bin/sh\necho "$PWD $*" >> "%s/cargo.said"\n' "$W" > "$W/bin/cargo"; chmod +x "$W/bin/cargo"
get() { : > "$W/cargo.said"; LARES_HELPERS_URL="file://$W/release" PATH="$1:$W/none" "$G" "${@:2}" > "$W/out" 2>&1; RC=$?; }
build() { printf '#!/bin/sh\n# %s\nexit %s\n' "$2" "$3" > "$W/release/$("$G" --file "$1")"; }     # build <helper> <a word in it> <how it exits when it is asked --help>
BAD=0 FAILS=""
check() { local what=$1; shift; if "$@" > /dev/null 2>&1; then echo "  ok    $what"; else echo "  FAIL  $what"; FAILS+="|$what"; BAD=$(( BAD + 1 )); sed 's/^/        /' "$W/out"; fi; }
cargo_ran() { grep -qx "$W/helpers/$1 build --release --locked" "$W/cargo.said"; }
T=$W/helpers/ltopd/target/release

build ltopd first 2; build screentimed first 2; build silicon_helper first 2
get "$W/none" ltopd
check "a machine without cargo gets the build of its sources, ready for install.sh" bash -c '[ "$1" = 0 ] && [ -x "$2/ltopd" ] && grep -q first "$2/ltopd"' _ "$RC" "$T"
get "$W/none" silicon_helper; check "silicon's helper too, under its program's own name" test -x "$W/helpers/silicon_helper/target/release/silicon-helper"
check "and its installer finds it newer than its sources" test -z "$(find "$W/helpers/silicon_helper/src" -newer "$W/helpers/silicon_helper/target/release/silicon-helper")"
get "$W/none" screentimed; check "and the screen-time daemon" test "$RC" = 0
get "$W/bin" ltopd; check "with cargo here, GitHub's build still goes first" bash -c '[ "$1" = 0 ] && [ ! -s "$2" ]' _ "$RC" "$W/cargo.said"
get "$W/bin" --build ltopd; check "--build is cargo's" cargo_ran ltopd
git archive HEAD helpers | tar -x -C "$W/none" 2> /dev/null; cp helpers/get.sh helpers/release.sh "$W/none/helpers/"
if git diff --quiet HEAD -- helpers; then check "the published copy asks for the same builds" test "$("$W/none/helpers/get.sh" --file ltopd)" = "$(helpers/get.sh --file ltopd)"; fi
n=$("$G" --file ltopd); echo >> "$W/helpers/ltopd/install.sh"; echo >> "$W/helpers/ltopd/tests/fixtures.rs"
check "its tests and its installer do not make it another build" test "$("$G" --file ltopd)" = "$n"

P=$W/installed; : > "$P"; touch -d '+1 min' "$P"; echo >> "$W/helpers/screentimed/src/core_tests.rs"; touch -d '+2 min' "$W/helpers/screentimed/src/core_tests.rs"
check "a program installed after its sources is not older than them, whatever its tests say" bash -c '! "$1" --older "$2" ltopd && ! "$1" --older "$2" screentimed' _ "$G" "$P"
touch -d '+2 min' "$W/helpers/lares-pam/src/lib.rs"
check "an update that changed them (the crate it uses too) makes it older, and only it" bash -c '"$1" --older "$2" ltopd && ! "$1" --older "$2" silicon_helper' _ "$G" "$P"

echo '// changed' >> "$W/helpers/lares-pam/src/lib.rs"
get "$W/bin" ltopd; check "a changed source (of the crate it uses too) has no build at GitHub: cargo's" cargo_ran ltopd
get "$W/none" ltopd; check "and without cargo it says so and fails, so that nothing old is installed" bash -c '[ "$1" = 1 ] && grep -q "cargo (Rust) is not installed" "$2"' _ "$RC" "$W/out"
build ltopd second 127
get "$W/bin" ltopd; check "a build that does not run here is left: cargo's" bash -c 'grep -q ltopd "$1" && ! grep -q second "$2"' _ "$W/cargo.said" "$T/ltopd"
check "nothing half is left behind" test -z "$(find "$W/helpers" -name '.ltopd.*' -o -name '.screentimed.*' -o -name '.silicon-helper.*')"
get "$W/none" nosuch; check "an unknown helper is refused" test "$RC" = 2

if [ -n "${ARM:-}" ]; then
    case $ARM in anyname) needle="a changed source" ;; neverold) needle="an update that changed them" ;; norun) needle="a build that does not run here" ;; esac
    if [[ $FAILS == *"|$needle"* ]]; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL"; exit 1
fi
if [ "$BAD" = 0 ]; then echo "HELPERS_GET RESULT PASS"; exit 0; fi
echo "HELPERS_GET RESULT FAIL ($BAD red)"; exit 1

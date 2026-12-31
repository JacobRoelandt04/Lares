#!/usr/bin/env bash
# login_vm.sh -- the distributions Lares promises, each as a whole machine with a login screen: what no container can show.
#
#   tools/dev/login_vm.sh <outdir> [distro ...]      arch debian ubuntu fedora nixos (default: all five), two at a time: three minutes each
#     --tree        the working tree as it is now (default: HEAD)
#     --fresh       make the disks again (they are kept a week, in ~/.cache/lares-dev/login_vm)
#   ARM=nofile tools/dev/login_vm.sh <outdir> arch       the copy misses a file: the shell never comes, and the run must FAIL there
#   ARM=nosleeplock tools/dev/login_vm.sh <outdir> arch  hypridle is not told of sleep: the machine wakes unlocked, and the run must FAIL there
#   ARM=badpam tools/dev/login_vm.sh <outdir> arch       the lock's password file takes no password: nothing opens it
#
# WHAT IT DOES in each: types the password at SDDM, lays the public copy of the tree in the user's ~/.config/quickshell, runs `lares setup --run` in
# that first session, logs out and in, and looks whether the shell stands there by itself. Then it locks (`loginctl lock-session`), types four wrong
# passwords and the right one, suspends the machine, wakes it, and must find it locked. A new user must get no notification in all of that. Pictures, logs and one row per step are in <outdir>/<distro>/.
# Ends in one LOGIN_VM RESULT PASS|FAIL line. tools/dev/login_vm/drive.py types, tools/dev/login_vm/image.sh makes the disks.
#
# WHAT IT DOES NOT PROVE: the distribution's own kernel (it is this computer's; NixOS too), a real graphics card (the machine draws on its processor), a
# sleep that real hardware takes. Installing the packages is distros.sh's: they are on the disk already, and the machine has no network.
#
# Needs docker, KVM and, for the disks, the network, so it is in no tier. QEMU is unpacked in a work folder, not installed (snapshot_vm/prepare.sh).
# Run it on a quiet computer: with every core busy the typed keys get lost, at the login screen as at the lock, and a row fails that is no fault.
# 2.5 GB of memory per machine, two at a time (--jobs 1: one). Only the machine it started is ever stopped.
set -u
{
cd "$(dirname "$(readlink -f "$0")")/../.." || exit 2
. tools/dev/distros/pack.sh
ALL=(arch debian ubuntu fedora nixos)
OUT="" TREE="" JOBS=2 WANT=()
while [ "$#" -gt 0 ]; do
    case $1 in
        --tree) TREE=tree ;;
        --fresh) export FRESH=1 ;;
        --jobs) JOBS=$2; shift ;;
        -*) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//'; [ "$1" = -h ] || [ "$1" = --help ]; exit $(( $? * 2 )) ;;
        *) if [ -z "$OUT" ]; then OUT=$1; else WANT+=("$1"); fi ;;
    esac
    shift
done
[ -n "$OUT" ] || { "$0" --help >&2; exit 2; }
[ "${#WANT[@]}" -gt 0 ] || WANT=("${ALL[@]}")
for d in "${WANT[@]}"; do [[ " ${ALL[*]} " == *" $d "* ]] || { echo "login_vm: no such distribution: $d" >&2; exit 2; }; done
[ -w /dev/kvm ] || { echo "LOGIN_VM RESULT FAIL (no /dev/kvm)"; exit 1; }
mkdir -p "$OUT" && OUT=$(cd "$OUT" && pwd) || exit 2
exec 8> "${XDG_RUNTIME_DIR:-/tmp}/lares-login-vm.lock"
flock -n 8 || { echo "LOGIN_VM RESULT FAIL (another run is going on)"; exit 1; }
pack "$OUT/lares.tar" "$TREE" || { echo "LOGIN_VM RESULT FAIL (the tree could not be packed)"; exit 1; }
one() {   # one <distro>: its rows, each with its name in front
    local d=$1 o=$OUT/$1
    rm -rf "${o:?}"; mkdir -p "$o"
    if tools/dev/login_vm/image.sh "$d" > "$o/image.log" 2>&1; then
        python3 -B tools/dev/login_vm/drive.py "$d" "${XDG_CACHE_HOME:-$HOME/.cache}/lares-dev/login_vm/$d.qcow2" "$OUT/lares.tar" "$o" 2> "$o/drive.log" | sed -u "s/^/$(printf '%-7s' "$d")/"
    else printf 'FAIL\tdisk\t%s\n' "$(tail -1 "$o/image.log")" | tee "$o/rows"; fi
}
for d in "${WANT[@]}"; do
    while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do wait -n; done
    one "$d" &
done
wait
bad=()
for d in "${WANT[@]}"; do grep -q '^ok.quiet' "$OUT/$d/rows" 2> /dev/null && ! grep -q '^FAIL' "$OUT/$d/rows" || bad+=("$d"); done       # (quiet is the last row: a run cut short is no pass)
rm -f "$OUT/lares.tar"
if [ "${#bad[@]}" -eq 0 ]; then echo "LOGIN_VM RESULT PASS (${WANT[*]})"; else echo "LOGIN_VM RESULT FAIL (${bad[*]})"; exit 1; fi
exit
}

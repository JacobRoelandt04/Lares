#!/usr/bin/env bash
# root_vm.sh -- runs a script as root on this machine's own kernel, in a small virtual machine: for a test that needs root and must not
# touch the running system. Nothing is installed, and nothing is left of it when the script ends.
#
#   tools/dev/root_vm.sh RUN.sh [FILE...]   RUN.sh runs in /work with the files beside it; a program among them is in PATH, with its
#                                           libraries. What it prints comes out here, and its exit status is this command's.
#   SECS=60 CPUS=4 MEM=1024 PY=1            when it is stopped; what it gets (MEM in MiB); python3 too
#
# It has bash, coreutils and the programs in TOOLS, /proc, /sys, /dev and the BPF file system. No network, no disk, no module loaded
# (`insmod` takes a .ko.zst). QEMU is the snapshots' (snapshot_vm/prepare.sh, unpacked in their work folder). Needs KVM.
set -eu
[ -n "${1:-}" ] || { sed -n '2,/^[^#]/s/^# \{0,1\}//p' "$0"; exit 2; }
here=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
bash "$here/snapshot_vm/prepare.sh" --qemu > /dev/null
Q=${SNAPSHOT_WORK:-$HOME/.cache/claude-orch/snapshots}/vm/qemu/root
TOOLS="cat ls sleep mount grep sed awk head tail sort uniq wc tr cut date uname dd ps kill seq mkdir ln rm cp mv chmod nproc env
    timeout taskset diff printf id setpriv nice true ip insmod"
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
r=$d/root
mkdir -p "$r"/{usr/bin,usr/lib,proc,sys,dev,tmp,etc,run,work}
ln -s usr/bin "$r/bin"; ln -s usr/lib "$r/lib"; ln -s usr/lib "$r/lib64"; ln -s lib "$r/usr/lib64"
needs() { # its libraries
    ldd "$1" 2> /dev/null | grep -o '/[^ ]*' | while read -r l; do [ -e "$r/usr/lib/${l##*/}" ] || cp -L "$l" "$r/usr/lib/"; done
}
add() { install -m755 "$1" "$r/usr/bin/${1##*/}"; needs "$1"; }
for p in bash $TOOLS; do add "$(type -P "$p")"; done
ln -s bash "$r/usr/bin/sh"
printf 'root:x:0:0::/:/bin/bash\nsomeone:x:1000:1000::/:/bin/bash\n' > "$r/etc/passwd"
install -m755 "$1" "$r/work/run.sh"
shift
for f in "$@"; do
    if [ "$(head -c4 "$f" | tail -c3)" = ELF ] && [ -x "$f" ]; then add "$f"; else cp -L "$f" "$r/work/"; fi
done
if [ -n "${PY:-}" ]; then # without its tests and packages
    py=$(readlink -f "$(type -P python3)")
    add "$py"
    ln -s "${py##*/}" "$r/usr/bin/python3"
    lib=$(python3 -c 'import sysconfig; print(sysconfig.get_path("stdlib"))')
    tar -C "${lib%/*}" --exclude=site-packages --exclude=test --exclude=idlelib --exclude=ensurepip --exclude=tkinter --exclude='config-*' \
        --exclude='*.opt-*.pyc' -cf - "${lib##*/}" | tar -C "$r/usr/lib" -xf -
    for l in "$r/usr/lib/${lib##*/}"/lib-dynload/*.so; do needs "$l"; done
fi
cat > "$r/init" <<'I'
#!/bin/bash
export PATH=/usr/bin HOME=/ TMPDIR=/tmp
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev; mount -t tmpfs tmp /tmp; mount -t bpf bpf /sys/fs/bpf
ln -s /proc/self/fd /dev/fd
ip link set lo up
cd /work
bash run.sh 2>&1
echo "=== exit $?"
echo o > /proc/sysrq-trigger
sleep 5
I
chmod +x "$r/init"
(cd "$r" && find . -print0 | bsdtar --null -T - --no-recursion --uid 0 --gid 0 --format=newc -cf - | zstd -q -1 -T0 > "$d/img")
rm -rf "$r"
LD_LIBRARY_PATH=$Q/usr/lib timeout "${SECS:-60}" "$Q/usr/bin/qemu-system-x86_64" -enable-kvm -cpu host -smp "${CPUS:-4}" -m "${MEM:-1024}" \
    -nodefaults -no-reboot -display none -serial stdio -L "$Q/usr/share/qemu" -L "$Q/usr/share/seabios" \
    -kernel "/usr/lib/modules/$(uname -r)/vmlinuz" -initrd "$d/img" -append "console=ttyS0 quiet panic=-1 oops=panic" < /dev/null |
    tr -d '\r' | tee "$d/out" | grep -a -v '^=== exit ' || true
rc=$(sed -n 's/^=== exit //p' "$d/out" | tail -1)
[ -n "$rc" ] || { echo "the machine stopped before the script had ended (SECS=${SECS:-60})"; rc=1; }
exit "$rc"

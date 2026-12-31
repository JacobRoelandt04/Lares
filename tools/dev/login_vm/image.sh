#!/usr/bin/env bash
# image.sh -- the disk of one machine of tools/dev/login_vm.sh: a distribution with Hyprland, SDDM and what Lares needs, but without Lares.
#   tools/dev/login_vm/image.sh <distro>        -> ~/.cache/lares-dev/login_vm/<distro>.qcow2, made again when it is a week old (FRESH=1: now)
#
# It stands on the container image of tools/dev/distros.sh (lares-distros:<distro>: the distribution, Hyprland and git), and adds what makes it a
# machine: a system that starts, a login screen, sudo and polkit; then the programs of Lares without which nothing works and those of the lock and the
# idle rules, from tools/shell/needs.tsv. Nothing is installed on this computer and nothing asks for root: docker makes the files, mke2fs the disk.
#
# THE KERNEL is this computer's own, for all of them, with the few modules a virtual machine needs (`modules` below): what is tried is the
# distribution's login, PAM, logind and sleep, not its kernel. NixOS is built by Nix itself (nixos.nix), from the module Lares ships.
set -eu
cd "$(dirname "$(readlink -f "$0")")/../../.."
. tools/dev/distros/bases.sh
d=$1
C=${XDG_CACHE_HOME:-$HOME/.cache}/lares-dev/login_vm
Q=${SNAPSHOT_WORK:-$HOME/.cache/claude-orch/snapshots}/vm/qemu/root/usr
KV=$(uname -r) KD=/usr/lib/modules/$(uname -r)
DISK=$C/$d.qcow2
# the disk is made again for another kernel, another list of needs, another way of making it
SUM="$KV $(cat tools/shell/needs.tsv nix/default.nix tools/dev/login_vm/{image.sh,nixos.sh,nixos.nix} | sha256sum | cut -c1-16)"
mkdir -p "$C"
[ -f "$KD/vmlinuz" ] || { echo "image: no $KD/vmlinuz: the kernel was updated since this computer started" >&2; exit 1; }
if [ "${FRESH:-0}" = 0 ] && [ -f "$DISK" ] && [ -f "$C/initrd-$KV" ] && [ "$(cat "$C/$d.made" 2> /dev/null)" = "$SUM" ] && [ -z "$(find "$DISK" -mtime +7)" ]; then exit 0; fi

# ---- per distribution: what makes it a machine with a login. Before Lares, so nothing Lares needs belongs here ----------------------------------
login_arch() { pacman -Syu --disable-download-timeout --noconfirm --needed --cachedir /hostpkg --cachedir /var/cache/pacman/pkg sddm xorg-server xf86-input-libinput sudo polkit; }
login_debian() {
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends systemd-sysv libpam-systemd dbus dbus-user-session polkitd sudo procps kmod udev sddm xserver-xorg-core xserver-xorg-input-libinput
}
login_ubuntu() { login_debian; }
login_fedora() { dnf install -y --setopt=install_weak_deps=False sddm xorg-x11-server-Xorg xorg-x11-drv-libinput sudo polkit systemd-udev systemd-pam kmod passwd; }
# ---- the programs of Lares: of needs.tsv, the rows of these parts
needs() { awk -F'\t' -v col="$1" '/^#/ { next } ($1 == "programs" || $1 == "idle and lock" || $2 == "mono:any" || $2 == "cmd:notify-send") && $col != "-" { print $col }' /needs.tsv | grep -v '^aur:' | sort -u; }
lares_arch() { pacman -S --disable-download-timeout --noconfirm --needed --cachedir /hostpkg --cachedir /var/cache/pacman/pkg $(needs 3); }
lares_debian() { apt-get install -y --no-install-recommends $(needs 4); }
lares_ubuntu() { lares_debian; }
lares_fedora() {
    local p list=""
    for p in $(needs 5); do case $p in copr:*) p=${p#copr:}; dnf copr enable -y "${p%%:*}"; list="$list ${p##*:}" ;; *) list="$list $p" ;; esac; done
    dnf install -y --setopt=install_weak_deps=False $list
}
# ---- the same for all: a user with a password, the login screen at the start, and the test's own ear: a root shell on the serial line
machine() {
    local f
    find /etc/systemd/system -lname /dev/null -delete          # (an image for containers masks what a machine needs)
    echo 'newcomer:lares-test' | chpasswd
    printf 'newcomer ALL=(ALL) ALL\n' > /etc/sudoers.d/newcomer; chmod 440 /etc/sudoers.d/newcomer
    echo 'lares-login-vm' > /etc/hostname
    printf '/dev/vda / ext4 rw,noatime 0 1\n' > /etc/fstab
    : > /etc/machine-id
    cat > /etc/systemd/system/test-ear.service <<'U'
[Unit]
Description=the test's own: a root shell on the serial line
After=systemd-user-sessions.service
[Service]
ExecStart=/bin/bash --norc --noprofile
Environment=PS1= HOME=/root TERM=dumb
StandardInput=tty
StandardOutput=tty
StandardError=tty
TTYPath=/dev/ttyS0
Restart=always
[Install]
WantedBy=multi-user.target
U
    mkdir -p /etc/systemd/system/multi-user.target.wants
    ln -sfn ../test-ear.service /etc/systemd/system/multi-user.target.wants/test-ear.service
    ln -sfn /dev/null /etc/systemd/system/serial-getty@ttyS0.service
    f=$(ls /usr/lib/systemd/system/sddm.service /lib/systemd/system/sddm.service 2> /dev/null | head -1)
    ln -sfn "$f" /etc/systemd/system/display-manager.service
    ln -sfn /usr/lib/systemd/system/graphical.target /etc/systemd/system/default.target
    find /var/cache/pacman/pkg /var/cache/apt/archives /var/cache/libdnf5 -mindepth 1 -delete 2> /dev/null || true; rm -f /needs.tsv
}

modules() {   # the modules a virtual machine needs, with those they need, into <folder>/usr/lib/modules
    local out=$1/usr/lib/modules/$KV m p
    mkdir -p "$out"
    for m in virtio_pci virtio_blk ext4 virtio_net virtio_gpu bochs virtio_input usbhid hid_generic xhci_pci atkbd i8042 psmouse evdev button fuse nls_utf8 snd_hda_intel uinput; do
        modprobe -S "$KV" --show-depends "$m" 2> /dev/null | sed -n 's/^insmod \([^ ]*\).*/\1/p' | while read -r p; do
            mkdir -p "$out/$(dirname "${p#"$KD/"}")"; cp -n "$p" "$out/${p#"$KD/"}"
        done
    done
    cp "$KD"/modules.builtin* "$KD"/modules.order "$out/"
    depmod -b "$1/usr" -m /lib/modules "$KV" 2> /dev/null || depmod -b "$1" "$KV"
}
initrd() {    # bash, mount, insmod: loads the disk's driver and its file system, and hands over to the init the command line names
    local r p l m
    r=$(mktemp -d); mkdir -p "$r"/{usr/bin,usr/lib,proc,sys,dev,run,new,mod}
    ln -s usr/bin "$r/bin"; ln -s usr/lib "$r/lib"; ln -s usr/lib "$r/lib64"
    for p in bash mount insmod switch_root sleep cat; do
        cp -L "$(type -P "$p")" "$r/usr/bin/"
        ldd "$(type -P "$p")" | grep -o '/[^ ]*' | while read -r l; do cp -Ln "$l" "$r/usr/lib/" 2> /dev/null || true; done
    done
    : > "$r/mod/list"
    for m in virtio_pci virtio_blk ext4; do modprobe -S "$KV" --show-depends "$m" | sed -n 's/^insmod \([^ ]*\).*/\1/p'; done | awk '!s[$0]++' | while read -r p; do
        zstd -qdc "$p" > "$r/mod/$(basename "$p" .zst)"; echo "/mod/$(basename "$p" .zst)" >> "$r/mod/list"
    done
    cat > "$r/init" <<'I'
#!/bin/bash
export PATH=/usr/bin
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev; mount -t tmpfs run /run
while read -r m; do insmod "$m"; done < /mod/list
for ((n = 0; n < 100; n++)); do [ -b /dev/vda ] && break; sleep 0.05; done
mount -t ext4 -o rw,noatime /dev/vda /new
init=/sbin/init
for w in $(cat /proc/cmdline); do case $w in lares.init=*) init=${w#lares.init=} ;; esac; done
mount --move /proc /new/proc; mount --move /sys /new/sys; mount --move /dev /new/dev
exec switch_root /new "$init"
I
    chmod +x "$r/init"
    (cd "$r" && find . -print0 | bsdtar --null -T - --no-recursion --uid 0 --gid 0 --format=newc -cf - | zstd -q -3 -T0 > "$C/initrd-$KV.$$")
    mv "$C/initrd-$KV.$$" "$C/initrd-$KV"; rm -rf "$r"
}
disk() {   # a tar on stdin becomes the disk
    local raw=$C/$d.raw
    rm -f "$raw"; truncate -s 16G "$raw"
    mke2fs -q -t ext4 -O ^metadata_csum_seed -E lazy_itable_init=1,lazy_journal_init=1 -d - "$raw"
    LD_LIBRARY_PATH=$Q/lib "$Q/bin/qemu-img" convert -O qcow2 "$raw" "$DISK.new"
    rm -f "$raw"; mv "$DISK.new" "$DISK"; echo "$SUM" > "$C/$d.made"
}

bash tools/dev/snapshot_vm/prepare.sh --qemu > /dev/null
t=$(mktemp -d "$C/$d.XXXXXX"); c=""
trap 'rm -rf "$t"; [ -z "$c" ] || docker rm -f "$c" > /dev/null' EXIT
[ -f "$C/initrd-$KV" ] || initrd
modules "$t"
docker image inspect "lares-distros:$d" > /dev/null 2>&1 || { echo "image: no lares-distros:$d; run tools/dev/distros.sh once" >&2; exit 1; }
if [ "$d" = nixos ]; then . tools/dev/login_vm/nixos.sh; exit 0; fi
# the system before it is a disk stays as an image of its own, lares-distros:login-<distro>: a new kernel here makes the disk again without the
# network, and a new need fetches only itself
made=$(docker image inspect -f '{{index .Config.Labels "lares-distros-made"}} {{index .Config.Labels "lares-distros-needs"}}' "lares-distros:login-$d" 2> /dev/null) || made="0 -"
want=$({ grep -v '^#' tools/shell/needs.tsv; declare -f "login_$d" "lares_$d" login_debian lares_debian; } | sha256sum | cut -c1-16)
from=lares-distros:$d; [ "${FRESH:-0}" = 1 ] || [ $(( $(date +%s) - ${made% *} )) -gt 604800 ] || from=lares-distros:login-$d
c=$(docker run -d --init --label lares-distros=login --entrypoint "" -v /var/cache/pacman/pkg:/hostpkg:ro "$from" sleep infinity)
if [ "$from" = "lares-distros:$d" ] || [ "${made#* }" != "$want" ]; then
    docker cp -q tools/shell/needs.tsv "$c:/needs.tsv"
    { declare -f needs "login_debian" "login_$d" "lares_debian" "lares_$d"; echo "set -ex; login_$d; lares_$d"; } | docker exec -i "$c" bash -s
    docker commit -c "LABEL lares-distros=image" -c "LABEL lares-distros-made=$(date +%s)" -c "LABEL lares-distros-needs=$want" "$c" "lares-distros:login-$d" > /dev/null
fi
{ declare -f machine; echo "set -ex; machine"; } | docker exec -i "$c" bash -s
docker cp -q "$t/usr/lib/modules" "$c:/usr/lib/"
docker export "$c" | bsdtar -cf - --format=pax --exclude .dockerenv @- | disk        # (with .dockerenv systemd believes it is in a container)

#!/usr/bin/env python3
"""Builds the cached btrfs base image for tools/dev/snapshot_vm/run_btrfs.py:

- GPT disk: 512 MiB FAT32 ESP at /boot + btrfs partition with the flat top-level layout:
    @            -> /
    @home        -> /home
    @snapshots   -> /.snapshots
    @var_log     -> /var/log
    @pkg         -> /var/cache/pacman/pkg
    @ollama      -> /var/lib/ollama
- snapper `root` config (ALLOW_USERS empty, TIMELINE_CREATE=no so hourly timer cannot race the test)
- systemd-boot + Unified Kernel Image (/boot/EFI/Linux/arch-linux.efi via mkinitcpio + systemd-ukify), no Secure Boot
- Installed from Arch archive 2026/10/20, with 2026/11/21 packages + `tree` prefetched into @pkg so updates run offline from cache.

    build_btrfs_base.py [--force]   -> $VM/disks/base-btrfs.qcow2
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vmlib as L

BASE_BTRFS = os.path.join(L.DISKS, "base-btrfs.qcow2")
ARCHIVE_OLD = "https://archive.archlinux.org/repos/2026/10/20"
ARCHIVE_NEW = "https://archive.archlinux.org/repos/2026/11/21"
PACKAGES = (
    "base linux btrfs-progs snapper systemd-ukify mkinitcpio rsync polkit "
    "python sudo openssh which diffutils dosfstools efibootmgr"
)

SETUP = r"""
set -euo pipefail
sfdisk /dev/vda <<'EOF'
label: gpt
size=512M, type=U
type=L
EOF
udevadm settle || sleep 1
mkfs.fat -F32 -n ESP /dev/vda1
mkfs.btrfs -f -L archroot /dev/vda2

mount /dev/vda2 /mnt
for sv in @ @home @snapshots @var_log @pkg @ollama; do
    btrfs subvolume create "/mnt/$sv"
done
umount /mnt

OPTS="rw,noatime,compress=zstd:3,space_cache=v2"
mount -o "${OPTS},subvol=/@" /dev/vda2 /mnt
mkdir -p /mnt/boot /mnt/home /mnt/var/log /mnt/var/cache/pacman/pkg /mnt/var/lib/ollama
mount /dev/vda1 /mnt/boot
mount -o "${OPTS},subvol=/@home" /dev/vda2 /mnt/home
mount -o "${OPTS},subvol=/@var_log" /dev/vda2 /mnt/var/log
mount -o "${OPTS},subvol=/@pkg" /dev/vda2 /mnt/var/cache/pacman/pkg
mount -o "${OPTS},subvol=/@ollama" /dev/vda2 /mnt/var/lib/ollama

echo 'Server = %(old)s/$repo/os/$arch' > /etc/pacman.d/mirrorlist
sed -i 's/^\[options\]/[options]\nDisableDownloadTimeout/' /etc/pacman.conf
for i in 1 2 3 4 5 6; do
    pacstrap -K /mnt %(pkgs)s && break
    echo "pacstrap retry $i"
    sleep 3
done
[ -f /mnt/etc/os-release ]
genfstab -U /mnt > /mnt/etc/fstab
"""

CHROOT = r"""
set -euo pipefail
ln -sf /usr/share/zoneinfo/UTC /etc/localtime
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
locale-gen >/dev/null
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "lares-btrfs-vm" > /etc/hostname
echo 'root:root' | chpasswd
useradd -m -G wheel vmuser
echo 'vmuser ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/vmuser
install -d -m 700 -o vmuser -g vmuser /home/vmuser/.ssh
echo '%(pub)s' > /home/vmuser/.ssh/authorized_keys
chown vmuser:vmuser /home/vmuser/.ssh/authorized_keys
chmod 600 /home/vmuser/.ssh/authorized_keys

cat > /etc/systemd/network/20-wired.network <<'EOF'
[Match]
Name=en*
[Network]
DHCP=yes
EOF
systemctl enable sshd systemd-networkd systemd-resolved

# Configure snapper `root` config against flat @snapshots subvolume
snapper --no-dbus -c root create-config /
sed -i 's/^TIMELINE_CREATE=.*/TIMELINE_CREATE="no"/' /etc/snapper/configs/root
btrfs subvolume delete /.snapshots
mkdir -p /.snapshots
chmod 750 /.snapshots
BUUID=$(blkid -s UUID -o value /dev/vda2)
echo "UUID=${BUUID} /.snapshots btrfs rw,noatime,compress=zstd:3,space_cache=v2,subvol=/@snapshots 0 0" >> /etc/fstab
mount /.snapshots
chmod 750 /.snapshots

# Configure systemd-boot + Unified Kernel Image (no Secure Boot)
mkdir -p /etc/kernel /boot/EFI/Linux
echo "root=UUID=${BUUID} rootflags=subvol=@ rw console=tty0 console=ttyS0,115200" > /etc/kernel/cmdline
sed -i 's/^MODULES=(.*)/MODULES=(btrfs)/' /etc/mkinitcpio.conf
cat > /etc/mkinitcpio.d/linux.preset <<'EOF'
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default')
default_uki="/boot/EFI/Linux/arch-linux.efi"
EOF
rm -f /boot/initramfs-linux*.img
bootctl --esp-path=/boot --no-variables install
cat > /boot/loader/loader.conf <<'EOF'
timeout 0
console-mode max
editor no
EOF
mkinitcpio -P
[ -s /boot/EFI/Linux/arch-linux.efi ]
ukify inspect /boot/EFI/Linux/arch-linux.efi --json=short | grep -q '".uname"'
rsync -rt --delete /boot/ /.bootbackup/

# Decoys outside @ (@home, @ollama) and pre-migration leftovers for install.sh to remove
mkdir -p /home/vmuser/Documents /var/lib/ollama/models /etc/pacman.d/hooks /etc/grub.d
echo "my btrfs thesis" > /home/vmuser/Documents/thesis.txt
head -c 4194304 /dev/urandom > /var/lib/ollama/models/huge.gguf
chown -R vmuser:vmuser /home/vmuser
echo "# old bootbackup hook" > /etc/pacman.d/hooks/zz-sc-bootbackup.hook
echo "# old grub rescue" > /etc/grub.d/45_lares_rescue
"""

PREFETCH = r"""
set -euo pipefail
sed -i 's/^\[options\]/[options]\nDisableDownloadTimeout/' /etc/pacman.conf
echo 'Server = %(old)s/$repo/os/$arch' > /etc/pacman.d/mirrorlist
for i in 1 2 3 4 5 6; do pacman -Syw --noconfirm tree && break; sleep 2; done
cp /var/lib/pacman/sync/core.db /root/old-core.db
cp /var/lib/pacman/sync/extra.db /root/old-extra.db
echo 'Server = %(new)s/$repo/os/$arch' > /etc/pacman.d/mirrorlist
for i in 1 2 3 4 5 6; do pacman -Syuw --noconfirm && break; sleep 3; done
cp /var/lib/pacman/sync/core.db /root/new-core.db
cp /var/lib/pacman/sync/extra.db /root/new-extra.db
# Start booted on 2026/10/20 sync DBs; run_btrfs.py switches offline to /root/new-*.db!
cp /root/old-core.db /var/lib/pacman/sync/core.db
cp /root/old-extra.db /var/lib/pacman/sync/extra.db
echo 'Server = %(old)s/$repo/os/$arch' > /etc/pacman.d/mirrorlist
"""


def main():
    force = "--force" in sys.argv
    if os.path.exists(BASE_BTRFS) and not force:
        L.log("btrfs base image exists:", BASE_BTRFS)
        return 0
    os.makedirs(L.DISKS, exist_ok=True)
    work = os.path.join(L.DISKS, "base-btrfs-build.qcow2")
    if os.path.exists(work):
        os.unlink(work)
    L.qemu_img("create", "-f", "qcow2", work, "16G")
    pub = open(L.SSH_KEY + ".pub", encoding="utf-8").read().strip()
    vm = L.VM("build-btrfs", work, ssh_port=2229, boot_iso=True, graphics=False)
    vm.start()
    try:
        vm.expect(r"archiso login: ", 300)
        vm.send("root\n")
        vm.expect(r"archiso.{0,60}# ", 60)
        vm.send("unsetopt zle\n")
        time.sleep(1)
        vm.sh("systemctl is-system-running --wait || true", timeout=120, check=False)
        L.log("live system up; waiting for network")
        for _ in range(60):
            if vm.sh("curl -sfI %s/core/os/x86_64/core.db >/dev/null" % ARCHIVE_OLD, check=False, timeout=30)[0] == 0:
                break
            time.sleep(3)
        else:
            raise RuntimeError("no network in the live system")
        vm.put_text("/root/setup.sh", SETUP % dict(old=ARCHIVE_OLD, pkgs=PACKAGES))
        L.log("btrfs pacstrap ...")
        vm.sh("bash /root/setup.sh > /root/setup.log 2>&1; r=$?; tail -8 /root/setup.log; (exit $r)", timeout=3000)
        vm.put_text("/mnt/root/chroot.sh", CHROOT % dict(pub=pub))
        L.log("configuring snapper, systemd-boot and UKI ...")
        vm.sh("arch-chroot /mnt bash /root/chroot.sh > /root/chroot.log 2>&1; r=$?; tail -12 /root/chroot.log; (exit $r)", timeout=1200)
        vm.put_text("/mnt/root/prefetch.sh", PREFETCH % dict(old=ARCHIVE_OLD, new=ARCHIVE_NEW))
        vm.sh("ln -sf ../run/systemd/resolve/stub-resolv.conf /mnt/etc/resolv.conf")
        L.log("prefetching 2026/11/21 packages into @pkg ...")
        vm.sh("arch-chroot /mnt bash /root/prefetch.sh > /root/prefetch.log 2>&1; r=$?; tail -8 /root/prefetch.log; (exit $r)", timeout=3000)
        vm.sh("rm -f /mnt/root/*.sh /mnt/root/*.log; sync; umount -R /mnt")
        vm.send("poweroff\n")
        vm.poweroff_wait(90)
    finally:
        vm.kill()
    os.replace(work, BASE_BTRFS)
    L.log("btrfs base image ready:", BASE_BTRFS, os.path.getsize(BASE_BTRFS) // (1024 * 1024), "MiB")
    return 0


if __name__ == "__main__":
    sys.exit(main())

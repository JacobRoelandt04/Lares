#!/usr/bin/env bash
# Takes the system snapshots back out. The hooks go FIRST, so pacman never calls a tool that is half gone. Your snapshots stay.
#
#   sudo ~/.local/share/lares/deploy/current/tools/snapshot/root/uninstall.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
LIB=/usr/local/lib/lares/snapshot
ETCLARES=/etc/lares
HOOKDIR=/etc/pacman.d/hooks
POLICY=/usr/share/polkit-1/actions/org.lares.snapshot.policy
RULE=/etc/polkit-1/rules.d/50-lares-snapshot.rules
SYSTEMD_DIR=/etc/systemd/system
OFFSITE_MOUNT_UNIT='\x2elares\x2doffsite.mount'
STATE=/.lares-snapshots
SNAPCFG=/etc/snapper/configs/root
BOOT_RESCUE=/boot/lares
BOOT_EFI_LINUX=${BOOT_RESCUE%/lares}/EFI/Linux
RESCUE_UNINSTALL=$HERE/rescue/uninstall-rescue.sh

rm -f "$HOOKDIR/00-lares-snapshot.hook" "$HOOKDIR/zzz-lares-snapshot-done.hook" "$HOOKDIR/zz-lares-snapshot-done.hook"
[ -f "$RESCUE_UNINSTALL" ] && bash "$RESCUE_UNINSTALL"
if [ -f "$BOOT_EFI_LINUX/lares-rescue.efi" ]; then
    if command -v sbctl > /dev/null 2>&1 && [ -z "${BOOT_RESCUE%/*lares}" ]; then
        sbctl remove-file "$BOOT_EFI_LINUX/lares-rescue.efi" > /dev/null 2>&1 || true
    fi
    rm -f "$BOOT_EFI_LINUX/lares-rescue.efi"
fi
rm -f "$RULE" "$POLICY" "$SYSTEMD_DIR/local-fs.target.wants/$OFFSITE_MOUNT_UNIT" "$SYSTEMD_DIR/$OFFSITE_MOUNT_UNIT"
rmdir "$SYSTEMD_DIR/local-fs.target.wants" 2> /dev/null || true
if [ -z "${STATE%/.lares-snapshots}" ] && command -v systemctl > /dev/null 2>&1; then
    systemctl daemon-reload > /dev/null 2>&1 || true
fi
rm -rf "$LIB"
rmdir /usr/local/lib/lares 2> /dev/null || true
rmdir "$ETCLARES" 2> /dev/null || true      # only while empty: a snapshot.off in it stays
echo "the snapshot hooks and tool are gone; pacman works as before"
if [ -d "$STATE" ]; then
    echo "Your snapshots are still in $STATE (and restic stays installed). To delete them for good:"
    echo "    sudo rm -rf $STATE"
fi
if [ -f "$SNAPCFG" ]; then
    echo "Your snapper snapshots in /.snapshots are untouched."
    echo "If you want snap-pac and a standalone /.bootbackup pacman hook back (nothing was reinstalled automatically):"
    echo "    sudo pacman -S snap-pac"
    echo "    # and write /etc/pacman.d/hooks/zz-sc-bootbackup.hook with:"
    echo "    # [Trigger] Operation = Install / Upgrade / Remove; Type = Path; Target = usr/lib/modules/*/vmlinuz, boot/*"
    echo "    # [Action]  When = PostTransaction; Exec = /usr/bin/rsync -rt --delete /boot/ /.bootbackup/"
fi

#!/usr/bin/env bash
# The system snapshots' ONE root step (docs/snapshots.md, docs/contracts/snapshots.md).
#
#   sudo ~/.local/share/lares/deploy/current/tools/snapshot/root/install.sh     shows every change, asks for "yes", then makes them
#
# Branches on the detected backend (`btrfs` when / is btrfs with snapper config `root`, else `restic`, overridable by `"backend"` in
# config/snapshots.jsonc). The order is the safety: the tool first, any repository/cleanup before the hooks, and the hooks LAST.
# Every path below is a variable so tools/dev/snapshot_install_probe.sh runs this very file on a fake root.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
LIBSRC=$(cd "$HERE/../../lib" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "run with sudo" >&2; exit 1; }
USER_NAME=${SUDO_USER:-}
[ -n "$USER_NAME" ] && [ "$USER_NAME" != root ] || { echo "run through sudo from your own account" >&2; exit 1; }
[[ $USER_NAME =~ ^[a-z_][a-z0-9_-]*$ ]] || { echo "user name '$USER_NAME' is not one this script will write into a polkit rule" >&2; exit 1; }
for f in lares-snapshot-root common.py backend_btrfs.py rollback.py home_history.py offsite_btrfs.py backend_restic.py snaprules.py defaults.json hook \
         00-lares-snapshot.hook zzz-lares-snapshot-done.hook org.lares.snapshot.policy 50-lares-snapshot.rules.in \
         btrfs_rescue/build btrfs_rescue/mkinitcpio.conf btrfs_rescue/rescue.sh btrfs_rescue/hooks/lares_btrfs_rescue btrfs_rescue/install/lares_btrfs_rescue; do
    [ -f "$HERE/$f" ] || { echo "missing $HERE/$f" >&2; exit 1; }
done
[ -f "$LIBSRC/jsonc.py" ] || { echo "missing $LIBSRC/jsonc.py" >&2; exit 1; }
[ -d /etc/polkit-1/rules.d ] && [ -d /usr/share/polkit-1/actions ] || { echo "polkit is not installed (no /etc/polkit-1/rules.d): install it first" >&2; exit 1; }

LIB=/usr/local/lib/lares/snapshot
ETCLARES=/etc/lares
PYTHON=/usr/bin/python3
HOOKDIR=/etc/pacman.d/hooks
POLICY=/usr/share/polkit-1/actions/org.lares.snapshot.policy
RULE=/etc/polkit-1/rules.d/50-lares-snapshot.rules
SYSTEMD_DIR=/etc/systemd/system
FSTAB=/etc/fstab
OFFSITE_MOUNT_UNIT='\x2elares\x2doffsite.mount'
STATE=/.lares-snapshots
SNAPCFG=/etc/snapper/configs/root
SNAPPER_BIN=/usr/bin/snapper
BTRFS_BIN=/usr/bin/btrfs
GRUB_RESCUE=/etc/grub.d/45_lares_rescue
BOOT_RESCUE=/boot/lares
BOOT_EFI_LINUX=${BOOT_RESCUE%/lares}/EFI/Linux
RESCUE_INSTALL=$HERE/rescue/install-rescue.sh

# ---- detect root fstype & configured backend --------------------------------------------------------------------------------------
ROOT_FSTYPE=${LARES_INSTALL_FSTYPE:-}
if [ -z "$ROOT_FSTYPE" ]; then
    if [ -z "${STATE%/.lares-snapshots}" ]; then
        ROOT_FSTYPE=$(stat -f -c %T / 2> /dev/null || echo unknown)
    elif [ -f "$SNAPCFG" ]; then
        ROOT_FSTYPE=btrfs
    else
        ROOT_FSTYPE=ext4
    fi
fi

USER_HOME=${LARES_INSTALL_HOME:-}
if [ -z "$USER_HOME" ] && command -v getent > /dev/null 2>&1; then
    USER_HOME=$({ getent passwd "$USER_NAME" 2> /dev/null || true; } | cut -d: -f6)
fi
CFG_BACKEND=auto
if [ -n "$USER_HOME" ]; then
    for rel in .config/quickshell/config/snapshots.jsonc .config/quickshell/config/snapshots.json \
               .config/quickshell/snapshots.jsonc .config/quickshell/snapshots.json; do
        cf="$USER_HOME/$rel"
        if [ -f "$cf" ] && [ ! -L "$cf" ]; then
            hit=$(sed 's#//.*##' "$cf" 2> /dev/null | grep -oE '"backend"[[:space:]]*:[[:space:]]*"(auto|btrfs|restic)"' | head -1 | sed -E 's/.*"([^"]+)"$/\1/' || true)
            [ -n "$hit" ] && CFG_BACKEND=$hit
            break
        fi
    done
fi

case $CFG_BACKEND in
    btrfs) BACKEND=btrfs ;;
    restic) BACKEND=restic ;;
    *)
        if [ "$ROOT_FSTYPE" = btrfs ]; then BACKEND=btrfs; else BACKEND=restic; fi
        ;;
esac

install_tool_and_polkit() {
    install -d -m 0755 -o root -g root "$LIB" "$ETCLARES"
    install -m 0755 -o root -g root "$HERE/lares-snapshot-root" "$LIB/lares-snapshot-root"
    install -m 0755 -o root -g root "$HERE/hook" "$LIB/hook"
    for pyf in common.py backend_btrfs.py rollback.py home_history.py offsite_btrfs.py backend_restic.py snaprules.py defaults.json; do
        install -m 0644 -o root -g root "$HERE/$pyf" "$LIB/$pyf"
    done
    install -d -m 0755 -o root -g root "$LIB/btrfs_rescue" "$LIB/btrfs_rescue/hooks" "$LIB/btrfs_rescue/install"
    install -m 0644 -o root -g root "$HERE/btrfs_rescue/mkinitcpio.conf" "$LIB/btrfs_rescue/mkinitcpio.conf"
    for rxf in build rescue.sh hooks/lares_btrfs_rescue install/lares_btrfs_rescue; do
        install -m 0755 -o root -g root "$HERE/btrfs_rescue/$rxf" "$LIB/btrfs_rescue/$rxf"
    done
    install -m 0644 -o root -g root "$LIBSRC/jsonc.py" "$LIB/jsonc.py"
    printf '%s\n' "$USER_NAME" > "$LIB/user"
    chmod 0644 "$LIB/user"

    install -m 0644 -o root -g root "$HERE/org.lares.snapshot.policy" "$POLICY"
    sed "s/@USER@/$USER_NAME/g" "$HERE/50-lares-snapshot.rules.in" > "$RULE"
    chmod 0644 "$RULE"
}

install_offsite_mount_unit() {
    local root_uuid="" what=""
    if [ -z "${STATE%/.lares-snapshots}" ] && command -v findmnt > /dev/null 2>&1; then
        root_uuid=$(findmnt -no UUID / 2> /dev/null || true)
        [ -n "$root_uuid" ] && what="/dev/disk/by-uuid/$root_uuid"
    fi
    if [ -z "$what" ] && [ -f "$FSTAB" ]; then
        what=$(awk '!/^[[:space:]]*(#|$)/ && $2 == "/" { print $1; exit }' "$FSTAB" 2> /dev/null || true)
        case "$what" in
            UUID=*) what="/dev/disk/by-uuid/${what#UUID=}" ;;
        esac
    fi
    [ -n "$what" ] || return 0
    install -d -m 0755 -o root -g root "$SYSTEMD_DIR" "$SYSTEMD_DIR/local-fs.target.wants"
    cat > "$SYSTEMD_DIR/$OFFSITE_MOUNT_UNIT" <<EOT
[Unit]
Description=Lares btrfs off-site snapshot compartment (@lares_offsite)
ConditionPathIsDirectory=/.lares-offsite
After=local-fs-pre.target
Before=local-fs.target umount.target
Conflicts=umount.target

[Mount]
What=$what
Where=/.lares-offsite
Type=btrfs
Options=rw,noatime,subvol=/@lares_offsite

[Install]
WantedBy=local-fs.target
EOT
    chmod 0644 "$SYSTEMD_DIR/$OFFSITE_MOUNT_UNIT"
    ln -sfn "../$OFFSITE_MOUNT_UNIT" "$SYSTEMD_DIR/local-fs.target.wants/$OFFSITE_MOUNT_UNIT"
    if [ -z "${STATE%/.lares-snapshots}" ] && command -v systemctl > /dev/null 2>&1; then
        systemctl daemon-reload > /dev/null 2>&1 || true
        if [ -d /.lares-offsite ]; then
            systemctl start "$OFFSITE_MOUNT_UNIT" > /dev/null 2>&1 || true
        fi
    fi
}

install_hooks_last() {
    install -d -m 0755 -o root -g root "$HOOKDIR"
    rm -f "$HOOKDIR/zz-lares-snapshot-done.hook"
    install -m 0644 -o root -g root "$HERE/zzz-lares-snapshot-done.hook" "$HOOKDIR/zzz-lares-snapshot-done.hook"
    install -m 0644 -o root -g root "$HERE/00-lares-snapshot.hook" "$HOOKDIR/00-lares-snapshot.hook"
}

if [ "$BACKEND" = btrfs ]; then
    [ "$ROOT_FSTYPE" = btrfs ] || { echo "backend is 'btrfs', but / is $ROOT_FSTYPE (not btrfs)" >&2; exit 1; }
    [ -x "$SNAPPER_BIN" ] || { echo "snapper ($SNAPPER_BIN) is not installed: sudo pacman -S snapper" >&2; exit 1; }
    [ -f "$SNAPCFG" ] || { echo "snapper config 'root' ($SNAPCFG) is missing (Lares never runs 'snapper create-config' so your subvolume layout stays yours)" >&2; exit 1; }

    HAS_SNAPPAC=0
    pacman -Qq snap-pac > /dev/null 2>&1 && HAS_SNAPPAC=1
    HAS_BOOTBACKUP_HOOK=0
    [ -f "$HOOKDIR/zz-sc-bootbackup.hook" ] && HAS_BOOTBACKUP_HOOK=1
    LEFTOVERS=()
    [ -f "$GRUB_RESCUE" ] && LEFTOVERS+=("$GRUB_RESCUE")
    [ -d "$BOOT_RESCUE" ] && LEFTOVERS+=("$BOOT_RESCUE/")
    [ -f "$HOOKDIR/zz-lares-snapshot-done.hook" ] && LEFTOVERS+=("$HOOKDIR/zz-lares-snapshot-done.hook")
    [ -d "$LIB/rescue" ] && LEFTOVERS+=("$LIB/rescue/")

    echo "This installs the Lares btrfs system snapshots (via snapper config 'root') for user '$USER_NAME', in this order:"
    step=1
    if [ "$HAS_SNAPPAC" -eq 1 ]; then
        echo "  $step. pacman -Rns snap-pac  (Lares's own pacman hooks replace snap-pac: one pre/post pair per yay run)"
        step=$((step + 1))
    fi
    if [ "$HAS_BOOTBACKUP_HOOK" -eq 1 ]; then
        echo "  $step. remove $HOOKDIR/zz-sc-bootbackup.hook  (Lares's post hook runs 'rsync -rt --delete /boot/ /.bootbackup/' right before each post snapshot)"
        step=$((step + 1))
    fi
    if [ "${#LEFTOVERS[@]}" -gt 0 ]; then
        echo "  $step. remove old restic leftovers: ${LEFTOVERS[*]}"
        step=$((step + 1))
    fi
    cat <<EOT
  $step. $LIB/  (the tool, btrfs + rollback + /home + offsite + rescue UKI builder, rules, defaults, hook wrapper, your name; root:root) and $ETCLARES/
  $((step + 1)). $POLICY and $RULE
     (status, list, plan, files, home, offsite, tidy, create and keep without a password; delete, rollback, home-replace and offsite-key ask)
  $((step + 2)). $SYSTEMD_DIR/$OFFSITE_MOUNT_UNIT  (mounts @lares_offsite at /.lares-offsite at boot when present)
EOT
    if [ -d "$BOOT_EFI_LINUX" ]; then
        echo "  $((step + 3)). $BOOT_EFI_LINUX/lares-rescue.efi  (standalone boot-time rescue UKI, signed with sbctl when enrolled)"
    fi
    cat <<EOT
  last: $HOOKDIR/zzz-lares-snapshot-done.hook (sorts after zz-sbctl.hook), then $HOOKDIR/00-lares-snapshot.hook
        (every transaction makes a pre/post pair once per run; /home and sibling subvolumes stay untouched)
EOT
    if [ -f "$ETCLARES/snapshot.off" ]; then
        echo "Note: $ETCLARES/snapshot.off currently exists (it switches the hook off until removed; you will be asked about it next)."
    fi
    printf 'Type yes to go on: '
    read -r answer
    [ "$answer" = yes ] || { echo "nothing changed"; exit 1; }

    RM_OFF=no
    if [ -f "$ETCLARES/snapshot.off" ]; then
        printf 'Remove %s now so snapshots are active? Type yes to remove it (anything else keeps it): ' "$ETCLARES/snapshot.off"
        read -r RM_OFF || RM_OFF=no
    fi

    [ "$HAS_SNAPPAC" -eq 1 ] && pacman -Rns snap-pac
    [ "$HAS_BOOTBACKUP_HOOK" -eq 1 ] && rm -f "$HOOKDIR/zz-sc-bootbackup.hook"
    rm -f "$GRUB_RESCUE" "$HOOKDIR/zz-lares-snapshot-done.hook"
    rm -rf "$BOOT_RESCUE" "$LIB/rescue"
    [ "$RM_OFF" = yes ] && rm -f "$ETCLARES/snapshot.off"

    install_tool_and_polkit
    install_offsite_mount_unit
    if [ -d "$BOOT_EFI_LINUX" ] && command -v mkinitcpio > /dev/null 2>&1 && command -v ukify > /dev/null 2>&1; then
        "$LIB/btrfs_rescue/build" --out "$BOOT_EFI_LINUX" || echo "Warning: could not build btrfs rescue UKI yet (retry later: sudo $LIB/lares-snapshot-root rescue-build)" >&2
    fi
    install_hooks_last

    cat <<EOT

Installed (btrfs backend, snapper config 'root').
The hooks are in place: the next package transaction updates /.bootbackup and makes a pre/post snapshot pair.
Test it now if you like: lares snapshot status && lares snapshot list
EOT
    exit 0
fi

# ---- restic backend (deprecated, kept) --------------------------------------------------------------------------------------------
cat <<EOT
This installs the system snapshots (restic backend) for user '$USER_NAME', in this order:
  1. pacman -S --needed restic
  2. $LIB/  (the tool, its rules, its defaults, the hook wrapper, your name; root:root) and the folder $ETCLARES/
     (where the file that switches the hook off is made, if you ever need it)
  3. $POLICY and $RULE
     (you may make a snapshot and keep one without a password; deleting one asks)
  4. $STATE/  (the repository and its password; readable by you in encrypted form only), made by 'lares-snapshot-root init'
EOT
[ "$ROOT_FSTYPE" = btrfs ] && [ ! -e "$STATE" ] && echo "     (on a btrfs root, $STATE is created as its own btrfs subvolume first so snapper never copies it)"
[ -f "$RESCUE_INSTALL" ] && echo "  5. the rescue image, by $RESCUE_INSTALL"
cat <<EOT
  last: $HOOKDIR/zzz-lares-snapshot-done.hook, then $HOOKDIR/00-lares-snapshot.hook
        (from then on pacman makes a snapshot before a large or important update; a broken tool never blocks pacman)
Nothing of /home is ever in a snapshot.
EOT
printf 'Type yes to go on: '
read -r answer
[ "$answer" = yes ] || { echo "nothing changed"; exit 1; }

pacman -S --needed restic

install_tool_and_polkit

if [ "$ROOT_FSTYPE" = btrfs ] && [ ! -e "$STATE" ] && [ -x "$BTRFS_BIN" ]; then
    "$BTRFS_BIN" subvolume create "$STATE"
fi
"$PYTHON" -I "$LIB/lares-snapshot-root" init
[ -f "$RESCUE_INSTALL" ] && bash "$RESCUE_INSTALL"

install_hooks_last

cat <<EOT

Installed. The hooks are in place: the next large or important update makes a snapshot first.
Make the first one now if you like (the first is the slow one): lares-snapshot create

THE REPOSITORY PASSWORD. Without it the snapshots cannot be read from another machine or after the disk is lost. It is shown once,
here. Put it in your password manager now:

    $(cat "$STATE/key")

(Later, as root: $PYTHON -I $LIB/lares-snapshot-root password)
EOT

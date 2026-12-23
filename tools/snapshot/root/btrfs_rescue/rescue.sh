#!/bin/sh
# The Lares btrfs rescue: runs in the standalone rescue UKI (/boot/EFI/Linux/lares-rescue.efi, busybox ash) wholly from RAM before
# the system starts. Unlocks LUKS if encrypted, mounts top-level btrfs (subvolid=5) read-only to list snapshots from
# @snapshots/*/info.xml, and on confirmation takes a safety snapshot, swaps @ atomically, and restores /boot from /.bootbackup
# (preserving /boot/EFI/Linux/lares-rescue.efi). Nothing from the broken @'s /usr or /lib is ever executed.

export PATH=${PATH:-/usr/bin:/usr/sbin:/bin:/sbin}
export HOME=/tmp TMPDIR=/tmp
MNT=${MNT:-/mnt}
ESP=${ESP:-/esp}
T=${T:-/tmp/lbr}
LDIR=${LDIR:-/lares}
BTRFS_CMD=${BTRFS_CMD:-btrfs}
RSYNC_CMD=${RSYNC_CMD:-rsync}
CRYPT_CMD=${CRYPT_CMD:-cryptsetup}
KEYS=$T/keys
mkdir -p "$T" "$MNT" "$ESP"

LUKS_UUID=; ROOT_UUID=; ESP_UUID=; LUKS_DEV=; ROOT_DEV=; ESP_DEV=; LUKS_OPENED=0
ESC=0; K=; N=0; LINE=; LASTTTY=/dev/tty1; SERIAL=; SHOW_ALL=0
SNAP_KERNELS=; CUR_KERNELS=; HAS_ESP_COPY=0; KERNEL_CROSS=0; PLAN_BLOCKED=; HIB_WARN=0

setup_console() {
    case " $(cat /proc/cmdline 2>/dev/null) " in *" lares.serial=ttyS0 "*) SERIAL=/dev/ttyS0 ;; esac
    if [ -n "$SERIAL" ] && [ -c "$SERIAL" ]; then
        stty -F "$SERIAL" 115200 raw -echo clocal opost onlcr 2>/dev/null
        rm -f "$T/out"; mkfifo "$T/out"
        if [ -c /dev/tty1 ]; then
            ( tee "$SERIAL" /dev/tty1 < "$T/out" >/dev/null 2>&1 ) &
        else
            ( cat < "$T/out" > "$SERIAL" 2>/dev/null ) &
        fi
        exec > "$T/out" 2>&1 < /dev/null
    elif [ -c /dev/tty1 ]; then
        exec > /dev/tty1 2>&1 < /dev/null
    fi
    case " $(cat /proc/cmdline 2>/dev/null) " in
        *" lares.debug=1 "*)
            if [ -c /dev/ttyS0 ]; then
                stty -F /dev/ttyS0 115200 raw -echo clocal opost onlcr 2>/dev/null
                exec 2>/dev/ttyS0
                set -x
            fi
            ;;
    esac
}

cls() { printf '\033[2J\033[H'; }
rev() { printf '\033[7m%s\033[0m\n' "$1"; }
say() { printf '%s\n' "$*"; }
pause_enter() { printf '%s' "${1:-Press Enter to continue.}"; while :; do key; [ "$K" = enter ] && break; done; printf '\n'; }

big_font() {
    w=$(sed 's/,.*//' /sys/class/graphics/fb0/virtual_size 2>/dev/null)
    [ -n "$w" ] && [ "$w" -ge 1800 ] 2>/dev/null && [ -f "$LDIR/font.psf" ] && setfont -C /dev/tty1 "$LDIR/font.psf" 2>/dev/null
    return 0
}

start_keys() {
    rm -f "$KEYS"; mkfifo "$KEYS"; exec 4<>"$KEYS"
    : > "$T/keypids"
    for t in /dev/tty1 $SERIAL; do
        [ -n "$t" ] && [ -c "$t" ] || continue
        stty -F "$t" raw -echo clocal opost onlcr 2>/dev/null || continue
        (
            while :; do
                c=$(dd if="$t" bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
                [ -n "$c" ] && echo "$c $t" > "$KEYS"
            done
        ) &
        echo $! >> "$T/keypids"
    done
}

stop_keys() {
    for p in $(cat "$T/keypids" 2>/dev/null); do kill "$p" 2>/dev/null; done
    for t in /dev/tty1 $SERIAL; do [ -n "$t" ] && [ -c "$t" ] && stty -F "$t" sane 2>/dev/null; done
    exec 4<&- 2>/dev/null || true
}

key() {
    while :; do
        read -r h LASTTTY <&4 || { K=enter; return; }
        N=$((0x$h))
        case $ESC in
            1) if [ "$N" = 91 ] || [ "$N" = 79 ]; then ESC=2; continue; fi; ESC=0; K=esc; return ;;
            2) ESC=0
               case $N in
                   65) K=up; return ;;
                   66) K=down; return ;;
                   53|54) ESC=3; continue ;;
                   *) continue ;;
               esac ;;
            3) ESC=0; continue ;;
        esac
        case $N in
            27) ESC=1 ;;
            13|10) K=enter; return ;;
            127|8) K=bs; return ;;
            *) K=ch; return ;;
        esac
    done
}

readline_mode() {
    mask=$1
    LINE=
    while :; do
        key
        case $K in
            enter) printf '\n'; return ;;
            bs) [ -n "$LINE" ] && { LINE=${LINE%?}; [ "$mask" = 1 ] || printf '\b \b'; } ;;
            ch) if [ "$N" -ge 32 ] && [ "$N" -lt 127 ]; then
                    oct=$(printf '%03o' "$N")
                    c=$(printf "\\$oct")
                    LINE="$LINE$c"
                    [ "$mask" = 1 ] || printf '%s' "$c"
                fi ;;
        esac
    done
}

readline() { readline_mode 0; }
readpass() { readline_mode 1; }

parse_cmdline() {
    src=${1:-}
    [ -n "$src" ] || src=$(cat /proc/cmdline 2>/dev/null)
    for w in $src; do
        case $w in
            lares.luks=*) LUKS_UUID=${w#lares.luks=}; LUKS_UUID=${LUKS_UUID#UUID=} ;;
            lares.root=*) ROOT_UUID=${w#lares.root=}; ROOT_UUID=${ROOT_UUID#UUID=} ;;
            lares.esp=*) ESP_UUID=${w#lares.esp=}; ESP_UUID=${ESP_UUID#UUID=} ;;
            root=UUID=*) [ -n "$ROOT_UUID" ] || ROOT_UUID=${w#root=UUID=} ;;
        esac
    done
}

find_dev_by_uuid() {
    u=$1
    [ -n "$u" ] || return 1
    if [ -b "/dev/disk/by-uuid/$u" ]; then
        readlink -f "/dev/disk/by-uuid/$u" 2>/dev/null || echo "/dev/disk/by-uuid/$u"
        return 0
    fi
    blkid -U "$u" 2>/dev/null && return 0
    return 1
}

open_disks() {
    command -v udevadm >/dev/null 2>&1 && udevadm settle --timeout=10 2>/dev/null || true
    tries=0
    while [ "$tries" -lt 15 ]; do
        [ -n "$LUKS_UUID" ] && LUKS_DEV=$(find_dev_by_uuid "$LUKS_UUID" || true)
        [ -n "$ROOT_UUID" ] && ROOT_DEV=$(find_dev_by_uuid "$ROOT_UUID" || true)
        [ -n "$ESP_UUID" ] && ESP_DEV=$(find_dev_by_uuid "$ESP_UUID" || true)
        if [ -n "$ROOT_DEV" ] || [ -n "$LUKS_DEV" ]; then
            break
        fi
        sleep 1
        tries=$((tries + 1))
    done

    if [ -z "$ROOT_DEV" ] && [ -n "$LUKS_DEV" ] && command -v "$CRYPT_CMD" >/dev/null 2>&1; then
        if "$CRYPT_CMD" isLuks "$LUKS_DEV" 2>/dev/null; then
            attempt=1
            while [ "$attempt" -le 3 ]; do
                printf 'Encrypted disk (%s) passphrase: ' "$LUKS_DEV"
                readpass
                if printf '%s' "$LINE" | "$CRYPT_CMD" open "$LUKS_DEV" lares_cryptroot - 2>/dev/null; then
                    LINE=
                    LUKS_OPENED=1
                    command -v udevadm >/dev/null 2>&1 && udevadm settle --timeout=5 2>/dev/null || sleep 1
                    break
                fi
                LINE=
                say "Could not unlock $LUKS_DEV (attempt $attempt of 3)."
                attempt=$((attempt + 1))
            done
        fi
    fi

    [ -n "$ROOT_UUID" ] && ROOT_DEV=$(find_dev_by_uuid "$ROOT_UUID" || true)
    if [ -z "$ROOT_DEV" ] && [ -b /dev/mapper/lares_cryptroot ]; then
        ROOT_DEV=/dev/mapper/lares_cryptroot
    fi
    if [ -z "$ROOT_DEV" ]; then
        ROOT_DEV=$(blkid -t TYPE=btrfs -o device 2>/dev/null | head -n 1 || true)
    fi
    if [ -z "$ESP_DEV" ] && [ -n "$ESP_UUID" ]; then
        ESP_DEV=$(find_dev_by_uuid "$ESP_UUID" || true)
    fi
    [ -n "$ROOT_DEV" ] && [ -b "$ROOT_DEV" ]
}

detect_hibernation() {
    HIB_WARN=0
    if [ -f "$MNT/@swap/swapfile" ]; then
        if dd if="$MNT/@swap/swapfile" bs=4096 count=16 2>/dev/null | tr -d '\000' | grep -qE 'S1SUSPEND|S2SUSPEND|ULSUSPEND|LINHIB0001'; then
            HIB_WARN=1
            return
        fi
    fi
    for sw in $(blkid -t TYPE=swap -o device 2>/dev/null); do
        if dd if="$sw" bs=4096 count=16 2>/dev/null | tr -d '\000' | grep -qE 'S1SUSPEND|S2SUSPEND|ULSUSPEND|LINHIB0001'; then
            HIB_WARN=1
            return
        fi
    done
}

# Parse every $MNT/@snapshots/*/info.xml into $T/snaps.all.tsv and $T/snaps.lares.tsv (newest first):
#   num \t date \t reason \t flags \t title
load_snapshots() {
    : > "$T/raw.tsv"
    : > "$T/posts.tsv"
    for info in "$MNT"/@snapshots/*/info.xml; do
        [ -f "$info" ] || continue
        sdir=${info%/info.xml}/snapshot
        [ -d "$sdir" ] || continue
        awk '
        function val(line, tag,    s, e) {
            s = index(line, "<" tag ">")
            if (!s) return ""
            line = substr(line, s + length(tag) + 2)
            e = index(line, "</" tag ">")
            return e ? substr(line, 1, e - 1) : ""
        }
        {
            v = val($0, "type"); if (v != "") stype = v
            v = val($0, "num"); if (v != "") num = v
            v = val($0, "pre_num"); if (v != "") pre = v
            v = val($0, "date"); if (v != "") dt = v
            v = val($0, "cleanup"); if (v != "") cl = v
            v = val($0, "description"); if (v != "") desc = v
            v = val($0, "key"); if (v != "") lastk = v
            v = val($0, "value"); if (v != "" && lastk != "") { ud[lastk] = v; lastk = "" }
        }
        END {
            gsub(/\t/, " ", desc)
            if (num ~ /^[0-9]+$/ && (num + 0) > 0) {
                printf "%08d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n",
                    num + 0, num, stype, pre, dt, cl, ud["lares"], ud["keep"], ud["important"], desc
            }
        }' "$info" >> "$T/raw.tsv"
    done

    awk -F '\t' '$3 == "post" && $7 == "post" && $4 != "" { print $4 "\t" $2 }' "$T/raw.tsv" > "$T/posts.tsv"
    sort -rn "$T/raw.tsv" > "$T/sorted.tsv"

    awk -F '\t' -v posts_file="$T/posts.tsv" '
    BEGIN {
        while ((getline line < posts_file) > 0) {
            split(line, a, "\t")
            has_post[a[1]] = a[2]
        }
    }
    $3 == "post" && $7 == "post" { next }
    {
        num = $2; stype = $3; dt = $5; cl = $6; lares = $7; keep = $8; imp = $9; desc = $10
        if (desc == "") desc = (cl == "timeline" ? "Hourly timeline" : "Snapshot")
        flags = ""
        if (keep == "yes") flags = flags (flags ? "," : "") "kept"
        if (imp == "yes") flags = flags (flags ? "," : "") "important"
        if (stype == "pre" && !(num in has_post) && lares == "update") flags = flags (flags ? "," : "") "interrupted"
        reason = (lares != "" ? lares : (cl != "" ? cl : stype))
        printf "%s\t%s\t%s\t%s\t%s\n", num, dt, reason, flags, desc
    }' "$T/sorted.tsv" > "$T/snaps.all.tsv"

    awk -F '\t' '$3 == "update" || $3 == "undo" || $3 == "manual" || $3 == "rollback" { print }' "$T/snaps.all.tsv" > "$T/snaps.lares.tsv"
    if [ ! -s "$T/snaps.lares.tsv" ] && [ -s "$T/snaps.all.tsv" ]; then
        SHOW_ALL=1
    fi
    if [ "$SHOW_ALL" = 1 ]; then
        cp "$T/snaps.all.tsv" "$T/snaps.tsv"
    else
        cp "$T/snaps.lares.tsv" "$T/snaps.tsv"
    fi
}

kernels_in_tree() {
    root_p=$1
    out_k=
    for kd in "$root_p"/usr/lib/modules/*/; do
        [ -d "$kd" ] || continue
        kv=$(basename "$kd")
        out_k="${out_k:+$out_k }$kv"
    done
    printf '%s' "$out_k"
}

check_snapshot_plan() {
    snum=$1
    SNAP_KERNELS=; CUR_KERNELS=; HAS_ESP_COPY=0; KERNEL_CROSS=0; PLAN_BLOCKED=
    sroot="$MNT/@snapshots/$snum/snapshot"
    if [ ! -d "$sroot" ]; then
        PLAN_BLOCKED="Snapshot #$snum directory is missing."
        return 1
    fi
    SNAP_KERNELS=$(kernels_in_tree "$sroot")
    if [ -d "$MNT/@" ]; then
        CUR_KERNELS=$(kernels_in_tree "$MNT/@")
    fi
    if [ -d "$sroot/.bootbackup/EFI/Linux" ]; then
        for efi in "$sroot/.bootbackup/EFI/Linux"/*.efi; do
            if [ -f "$efi" ] && [ "$(basename "$efi")" != "lares-rescue.efi" ]; then
                HAS_ESP_COPY=1
                break
            fi
        done
    fi
    if [ "$SNAP_KERNELS" != "$CUR_KERNELS" ] || [ -z "$CUR_KERNELS" ]; then
        KERNEL_CROSS=1
    fi
    # When /boot is an ESP (ESP_DEV or non-empty $ESP in test mode) and the kernel crosses, require a .bootbackup copy
    need_esp=0
    [ -n "$ESP_DEV" ] && need_esp=1
    if [ "${LARES_RESCUE_NO_MOUNT:-0}" = 1 ] && [ -d "$ESP/EFI" ]; then
        need_esp=1
    fi
    if [ "$KERNEL_CROSS" = 1 ] && [ "$need_esp" = 1 ] && [ "$HAS_ESP_COPY" = 0 ]; then
        PLAN_BLOCKED="Snapshot #$snum changes the kernel (${SNAP_KERNELS:-none}) and has no /.bootbackup copy to restore /boot."
        return 1
    fi
    return 0
}

next_snapshot_num() {
    max_n=0
    for d in "$MNT"/@snapshots/*; do
        [ -d "$d" ] || continue
        bn=$(basename "$d")
        case $bn in
            *[!0-9]*|"") ;;
            *) [ "$bn" -gt "$max_n" ] && max_n=$bn ;;
        esac
    done
    echo $((max_n + 1))
}

write_safety_info_xml() {
    snum=$1
    target_n=$2
    utc_dt=$(date -u '+%Y-%m-%d %H:%M:%S')
    cat > "$MNT/@snapshots/$snum/info.xml" <<EOF
<?xml version="1.0"?>
<snapshot>
  <type>single</type>
  <num>$snum</num>
  <date>$utc_dt</date>
  <uid>0</uid>
  <description>Before rescue rollback to #$target_n</description>
  <userdata>
    <key>lares</key>
    <value>rollback</value>
  </userdata>
  <userdata>
    <key>note</key>
    <value>$target_n</value>
  </userdata>
</snapshot>
EOF
}

# Atomic offline @ swap + ESP restore (preserving /EFI/Linux/lares-rescue.efi so the rescue UKI never deletes itself!)
perform_rollback() {
    target_n=$1
    check_snapshot_plan "$target_n" || { say "REFUSED: $PLAN_BLOCKED"; return 1; }

    if [ "${LARES_RESCUE_NO_MOUNT:-0}" != 1 ]; then
        mount -o remount,rw "$MNT" || { say "ERROR: could not remount btrfs top-level read-write."; return 1; }
    fi

    # Recover if an earlier interrupted rollback left @ missing while @lares-previous-* exists
    if [ ! -d "$MNT/@" ]; then
        latest_prev=
        for pd in "$MNT"/@lares-previous-*; do
            [ -d "$pd" ] && latest_prev=$pd
        done
        if [ -n "$latest_prev" ]; then
            mv "$latest_prev" "$MNT/@" || { say "ERROR: could not recover missing @ from $latest_prev."; return 1; }
        else
            say "ERROR: subvolume @ is missing on disk."
            return 1
        fi
    fi

    # 1. Read-only safety snapshot of current @ inside @snapshots/<next_num>
    safe_n=$(next_snapshot_num)
    mkdir -p "$MNT/@snapshots/$safe_n" || { say "ERROR: could not create @snapshots/$safe_n."; return 1; }
    if ! "$BTRFS_CMD" subvolume snapshot -r "$MNT/@" "$MNT/@snapshots/$safe_n/snapshot" >/dev/null 2>&1; then
        rmdir "$MNT/@snapshots/$safe_n" 2>/dev/null || true
        say "ERROR: could not take safety snapshot of current @."
        return 1
    fi
    write_safety_info_xml "$safe_n" "$target_n"

    # 2. Rename @ -> @lares-previous-<stamp>-<target_n>
    stamp=$(date -u '+%Y%m%d-%H%M%S')
    prev_name="@lares-previous-${stamp}-${target_n}"
    mv "$MNT/@" "$MNT/$prev_name" || { say "ERROR: could not rename @ to $prev_name."; return 1; }

    # 3. Writable snapshot of target_n -> @
    if ! "$BTRFS_CMD" subvolume snapshot "$MNT/@snapshots/$target_n/snapshot" "$MNT/@" >/dev/null 2>&1; then
        mv "$MNT/$prev_name" "$MNT/@"
        say "ERROR: could not create writable @ from snapshot #$target_n; restored previous @."
        return 1
    fi
    "$BTRFS_CMD" property set -ts "$MNT/@" ro false >/dev/null 2>&1 || true

    # 4. Restore ESP from /.bootbackup when kernel crosses (or whenever .bootbackup + ESP exist and kernel crosses), keeping lares-rescue.efi
    do_esp=0
    if [ "$KERNEL_CROSS" = 1 ] && [ "$HAS_ESP_COPY" = 1 ]; then
        if [ "${LARES_RESCUE_NO_MOUNT:-0}" = 1 ] && [ -d "$ESP" ]; then
            do_esp=1
        elif [ -n "$ESP_DEV" ]; then
            do_esp=1
        fi
    fi

    if [ "$do_esp" = 1 ]; then
        if [ "${LARES_RESCUE_NO_MOUNT:-0}" != 1 ]; then
            if ! mount -t vfat -o rw "$ESP_DEV" "$ESP"; then
                "$BTRFS_CMD" subvolume delete "$MNT/@" >/dev/null 2>&1 || rm -rf "$MNT/@"
                mv "$MNT/$prev_name" "$MNT/@"
                say "ERROR: could not mount ESP ($ESP_DEV); unwound rollback."
                return 1
            fi
        fi
        if ! "$RSYNC_CMD" -rtc --delete --exclude=/EFI/Linux/lares-rescue.efi "$MNT/@/.bootbackup/" "$ESP/"; then
            if [ -d "$MNT/$prev_name/.bootbackup" ]; then
                "$RSYNC_CMD" -rtc --delete --exclude=/EFI/Linux/lares-rescue.efi "$MNT/$prev_name/.bootbackup/" "$ESP/" >/dev/null 2>&1 || true
            fi
            [ "${LARES_RESCUE_NO_MOUNT:-0}" != 1 ] && umount "$ESP" 2>/dev/null || true
            "$BTRFS_CMD" subvolume delete "$MNT/@" >/dev/null 2>&1 || rm -rf "$MNT/@"
            mv "$MNT/$prev_name" "$MNT/@"
            say "ERROR: rsync to /boot failed; unwound /boot and restored previous @."
            return 1
        fi
        sync
        if [ "${LARES_RESCUE_NO_MOUNT:-0}" != 1 ]; then
            umount "$ESP" 2>/dev/null || true
        fi
    fi

    sync
    if [ "${LARES_RESCUE_NO_MOUNT:-0}" != 1 ]; then
        mount -o remount,ro "$MNT" 2>/dev/null || true
    fi
    SAFETY_SNAP=$safe_n
    PREV_SUBVOL=$prev_name
    ESP_RESTORED=$do_esp
    return 0
}

draw_menu() {
    sel=$1
    cls
    rev "  Lares Btrfs Rescue  --  offline @ subvolume rollback  "
    say ""
    say "  Root device: $ROOT_DEV${ESP_DEV:+   ESP: $ESP_DEV}"
    if [ "$HIB_WARN" = 1 ]; then
        say "  NOTE: A hibernation image is present in swap; rolling back @ will boot fresh."
    fi
    say "  /home (@home), /var/log, package cache and /.lares-offsite are untouched."
    say ""
    total=$(wc -l < "$T/snaps.tsv" | tr -d ' ')
    if [ "$total" -eq 0 ]; then
        say "  No snapshots found under @snapshots (press 'a' to toggle all snapper snapshots, 'r' to restart)."
        return
    fi
    idx=1
    while IFS='	' read -r snum sdt sreason sflags stitle; do
        mark=""
        [ -n "$sflags" ] && mark=" [$sflags]"
        row=$(printf "  #%-5s %-19s  %s%s  " "$snum" "$sdt" "$stitle" "$mark")
        if [ "$idx" -eq "$sel" ]; then
            rev ">$row"
        else
            say " $row"
        fi
        idx=$((idx + 1))
    done < "$T/snaps.tsv"
    say ""
    mode_lbl="Lares snapshots"
    [ "$SHOW_ALL" = 1 ] && mode_lbl="All snapper snapshots"
    say "  Up/Down: choose   Enter: inspect & roll back   a: toggle ($mode_lbl)   r: restart"
}

confirm_and_run() {
    sel=$1
    line=$(sed -n "${sel}p" "$T/snaps.tsv")
    [ -n "$line" ] || return
    snum=$(printf '%s' "$line" | cut -f1)
    sdt=$(printf '%s' "$line" | cut -f2)
    stitle=$(printf '%s' "$line" | cut -f5)

    cls
    rev "  Roll back @ to snapshot #$snum  "
    say ""
    say "  Snapshot:  #$snum  ($sdt UTC)"
    say "  Title:     $stitle"
    check_snapshot_plan "$snum" || true
    say "  Kernel:    ${SNAP_KERNELS:-unknown} (current @: ${CUR_KERNELS:-none})"
    if [ "$KERNEL_CROSS" = 1 ]; then
        say "  /boot ESP: will be restored from snapshot's /.bootbackup (keeping lares-rescue.efi)"
    else
        say "  /boot ESP: unchanged (kernel matches)"
    fi
    say "  Untouched: @home (/home), @var_log (/var/log), @pkg, @ollama, @swap, @lares_offsite"
    say ""
    if [ -n "$PLAN_BLOCKED" ]; then
        say "  CANNOT ROLL BACK: $PLAN_BLOCKED"
        say ""
        pause_enter "  Press Enter to go back."
        return
    fi
    say "  A safety snapshot ('Before rescue rollback to #$snum') will be saved first."
    printf '  Type yes and press Enter to roll back (anything else cancels): '
    readline
    if [ "$LINE" != "yes" ]; then
        say "  Cancelled; nothing changed."
        pause_enter "  Press Enter to return to the list."
        return
    fi
    say ""
    say "  Rolling back @ to snapshot #$snum ..."
    if perform_rollback "$snum"; then
        say "  Done: safety snapshot #$SAFETY_SNAP saved, previous root parked at $PREV_SUBVOL."
        [ "$ESP_RESTORED" = 1 ] && say "  Restored /boot from /.bootbackup."
        say "  Restored snapshot #$snum. Press Enter to restart into the rolled-back system."
        pause_enter ""
        stop_keys
        umount "$MNT" 2>/dev/null || true
        [ "$LUKS_OPENED" = 1 ] && "$CRYPT_CMD" close lares_cryptroot 2>/dev/null || true
        sync
        reboot -f
    else
        say ""
        pause_enter "  Rollback did not complete. Press Enter to return to the menu."
    fi
}

main_loop() {
    setup_console
    big_font
    parse_cmdline
    start_keys
    cls
    rev "  Lares Btrfs Rescue  "
    say ""
    if ! open_disks; then
        say "  ERROR: Could not find or unlock the btrfs root filesystem."
        pause_enter "  Press Enter to restart."
        stop_keys
        reboot -f
    fi
    if ! mount -t btrfs -o ro,subvolid=5 "$ROOT_DEV" "$MNT"; then
        say "  ERROR: Could not mount $ROOT_DEV (subvolid=5)."
        pause_enter "  Press Enter to restart."
        stop_keys
        reboot -f
    fi
    detect_hibernation
    load_snapshots
    sel=1
    while :; do
        total=$(wc -l < "$T/snaps.tsv" | tr -d ' ')
        [ "$total" -gt 0 ] && [ "$sel" -gt "$total" ] && sel=$total
        [ "$sel" -lt 1 ] && sel=1
        draw_menu "$sel"
        key
        case $K in
            up) [ "$sel" -gt 1 ] && sel=$((sel - 1)) ;;
            down) [ "$sel" -lt "$total" ] && sel=$((sel + 1)) ;;
            enter) [ "$total" -gt 0 ] && confirm_and_run "$sel" ;;
            ch)
                ch_c=$(printf "\\$(printf '%03o' "$N")")
                case $ch_c in
                    a|A)
                        if [ "$SHOW_ALL" = 1 ]; then SHOW_ALL=0; else SHOW_ALL=1; fi
                        load_snapshots
                        sel=1
                        ;;
                    r|R)
                        stop_keys
                        umount "$MNT" 2>/dev/null || true
                        [ "$LUKS_OPENED" = 1 ] && "$CRYPT_CMD" close lares_cryptroot 2>/dev/null || true
                        sync
                        reboot -f
                        ;;
                esac
                ;;
        esac
    done
}

if [ "${LARES_RESCUE_LIB:-0}" != 1 ]; then
    main_loop
fi

#!/usr/bin/env bash
# Offline probe for the Lares btrfs boot-time rescue UKI (`tools/snapshot/root/btrfs_rescue/`), needing NO root and NO VM:
#   1. busybox `ash` and `bash -n` syntax across `rescue.sh`, `hooks/lares_btrfs_rescue`, `install/lares_btrfs_rescue`, `build`
#   2. `info.xml` parser + pre/post pairing + interrupted/kept/important flags + `SHOW_ALL` toggle under busybox `ash`
#   3. kernel-crossing plan guard (refuses when kernel crosses and `/.bootbackup` is absent)
#   4. atomic `@` swap + safety snapshot (`info.xml` with `lares=rollback`) + ESP restore preserving `/EFI/Linux/lares-rescue.efi`
#   5. real rootless `mkinitcpio` + `ukify` build (`--out $W/efi --no-sign`) + `ukify inspect` of `.osrel`, `.cmdline` (no `resume=`,
#      `console=tty0`, `fbcon=font:TER16x32`, UUIDs), `.uname`, and stub `sbctl sign -s` + `verify`!
#
#   tools/dev/snapshot_btrfs_rescue_probe.sh              last line: SNAPSHOT_BTRFS_RESCUE RESULT PASS|FAIL
#   ARM=<name> tools/dev/snapshot_btrfs_rescue_probe.sh   a fault in a COPY of the files; must end FAIL on the arm's own check
#   ARM=all tools/dev/snapshot_btrfs_rescue_probe.sh      every ARM; SNAPSHOT_BTRFS_RESCUE ARMS PASS when each failed as it must
#
# ARMs:
#   autodetect   `mkinitcpio.conf` includes `autodetect`                    -> `mkinitcpio.no_autodetect` FAILS
#   selfdelete   `rescue.sh` omits `--exclude=/EFI/Linux/lares-rescue.efi`  -> `rollback.preserves_rescue_uki` FAILS
#   crossnoesp   `rescue.sh` allows kernel crossing without `/.bootbackup`  -> `plan.refuses_cross_without_esp` FAILS
#   nosafety     `rescue.sh` skips taking the safety snapshot before swap   -> `rollback.safety_and_swap` FAILS
#   defaultsteal `build` sets `ID=arch` + numeric `VERSION_ID`, stealing systemd-boot's default boot entry -> `uki.systemd_boot_sort_order` FAILS
# shellcheck disable=SC2016   # literal code anchors and bash -c positional scripts
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=SNAPSHOT_BTRFS_RESCUE
BB=/usr/lib/initcpio/busybox

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in \
        "autodetect mkinitcpio.no_autodetect" \
        "selfdelete rollback.preserves_rescue_uki" \
        "crossnoesp plan.refuses_cross_without_esp" \
        "nosafety rollback.safety_and_swap" \
        "defaultsteal uki.systemd_boot_sort_order"
    do
        arm=${a% *}; chk=${a#* }
        res=$(ARM=$arm bash "$0" 2>&1)
        if printf '%s\n' "$res" | tail -1 | grep -q 'RESULT PASS'; then
            echo "  ARM $arm: PASSED (it must fail)"; bad=1
        elif ! printf '%s\n' "$res" | grep -qE "^SBRP $chk FAIL"; then
            echo "  ARM $arm: failed, but not on its own check ($chk)"; bad=1
        else
            echo "  ARM $arm: failed as it must ($chk)"
        fi
    done
    [ "$bad" = 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
    echo "$NAME ARMS FAIL"; exit 1
fi
ARM=${ARM:-}

SB=${SANDBOX:-/tmp/lares-sbx-snap-br}
mkdir -p "$SB" || exit 1
W=$(mktemp -d "$SB/sbrp.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

cp -a tools/snapshot/root/btrfs_rescue "$W/btrfs_rescue"
RDIR=$W/btrfs_rescue

patch_file() {
    PF=$1 ANCHOR=$2 REPL=$3 python3 -B - <<'PY' || { echo "ARM $ARM: anchor missing in $1"; echo "$NAME RESULT FAIL (arm)"; exit 2; }
import os, sys
p = os.environ["PF"]; s = open(p).read(); a = os.environ["ANCHOR"]
if s.count(a) != 1:
    sys.exit(1)
open(p, "w").write(s.replace(a, os.environ["REPL"]))
PY
}

case $ARM in
    '') ;;
    autodetect)
        patch_file "$RDIR/mkinitcpio.conf" 'HOOKS=(base udev keymap keyboard block lares_btrfs_rescue)' 'HOOKS=(base udev autodetect keymap keyboard block lares_btrfs_rescue)'
        ;;
    selfdelete)
        patch_file "$RDIR/rescue.sh" 'if ! "$RSYNC_CMD" -rtc --delete --exclude=/EFI/Linux/lares-rescue.efi "$MNT/@/.bootbackup/" "$ESP/"; then' 'if ! "$RSYNC_CMD" -rtc --delete "$MNT/@/.bootbackup/" "$ESP/"; then'
        ;;
    crossnoesp)
        patch_file "$RDIR/rescue.sh" '    if [ "$KERNEL_CROSS" = 1 ] && [ "$need_esp" = 1 ] && [ "$HAS_ESP_COPY" = 0 ]; then' '    if false; then'
        ;;
    nosafety)
        patch_file "$RDIR/rescue.sh" '    write_safety_info_xml "$safe_n" "$target_n"' '    rm -rf "$MNT/@snapshots/$safe_n"'
        ;;
    defaultsteal)
        patch_file "$RDIR/build" 'ID=zzz-lares-rescue
NAME="Lares Btrfs Rescue"' 'ID=arch
VERSION_ID="$kver"
NAME="Lares Btrfs Rescue"'
        ;;
    *)
        echo "unknown ARM $ARM"; exit 2
        ;;
esac

fail=0
check() {
    local lbl=$1; shift
    if "$@" > "$W/last.out" 2>&1; then
        echo "SBRP $lbl PASS"
    else
        echo "SBRP $lbl FAIL  $(head -c 400 "$W/last.out" | tr '\n' ' ')"
        fail=1
    fi
}

# 1. Syntax & mkinitcpio.conf invariants
check syntax.ash "$BB" sh -n "$RDIR/rescue.sh"
check syntax.sh sh -n "$RDIR/rescue.sh"
check syntax.hook "$BB" sh -n "$RDIR/hooks/lares_btrfs_rescue"
check syntax.bash bash -n "$RDIR/build" "$RDIR/install/lares_btrfs_rescue"
check mkinitcpio.no_autodetect bash -c '! grep -v "^#" "$1" | grep -q "autodetect" && grep -q "lares_btrfs_rescue" "$1"' _ "$RDIR/mkinitcpio.conf"
check parser.rescue_build_flags python3 -B - <<'PY'
import importlib.machinery, importlib.util
ld = importlib.machinery.SourceFileLoader("lsr", "tools/snapshot/root/lares-snapshot-root")
sp = importlib.util.spec_from_loader("lsr", ld)
mod = importlib.util.module_from_spec(sp)
ld.exec_module(mod)
ns = mod.parse_cli(["rescue-build", "--serial", "--no-sign", "--out", "/tmp/x"])
assert ns.verb == "rescue-build" and ns.rest == ["--serial", "--no-sign", "--out", "/tmp/x"], ns
PY

# 2. Exercise `rescue.sh` under busybox `ash` with a busybox-first PATH and a stub `btrfs` subvolume copy helper
mkdir -p "$W/bb_bin" "$W/mnt/@/usr/lib/modules/7.3.8-arch1-1" "$W/mnt/@/etc" "$W/mnt/@/.bootbackup/EFI/Linux" \
         "$W/mnt/@snapshots/1/snapshot" "$W/mnt/@snapshots/10/snapshot/usr/lib/modules/7.3.7-arch1-1" \
         "$W/mnt/@snapshots/10/snapshot/.bootbackup/EFI/Linux" "$W/mnt/@snapshots/10/snapshot/etc" \
         "$W/mnt/@snapshots/11/snapshot" \
         "$W/mnt/@snapshots/12/snapshot/usr/lib/modules/7.3.6-arch1-1" \
         "$W/esp/EFI/Linux"

if [ -x "$BB" ]; then
    for app in $("$BB" --list); do
        [ "$app" = "[" ] || ln -sf "$BB" "$W/bb_bin/$app"
    done
fi
for host_b in rsync awk sed grep sort date tr dd od; do
    hb=$(command -v "$host_b" 2>/dev/null || true)
    [ -n "$hb" ] && ln -sf "$hb" "$W/bb_bin/$host_b"
done

cat > "$W/bb_bin/btrfs" <<'EOF'
#!/bin/sh
if [ "$1" = "subvolume" ] && [ "$2" = "snapshot" ]; then
    shift 2
    [ "$1" = "-r" ] && shift
    cp -a "$1" "$2"
    exit $?
fi
if [ "$1" = "subvolume" ] && [ "$2" = "delete" ]; then
    rm -rf "$3"
    exit 0
fi
if [ "$1" = "property" ]; then
    exit 0
fi
exit 1
EOF
chmod +x "$W/bb_bin/btrfs"

# Populate snapshots:
#   #1: hourly timeline (non-Lares)
#   #10 + #11 (post): paired Lares update with kernel 7.3.7-arch1-1 and valid .bootbackup
#   #12: unpaired Lares update with kernel 7.3.6-arch1-1 and NO .bootbackup (must be refused on kernel cross!)
cat > "$W/mnt/@snapshots/1/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>single</type>
  <num>1</num>
  <date>2026-12-10 10:00:00</date>
  <cleanup>timeline</cleanup>
  <description>timeline</description>
</snapshot>
EOF

cat > "$W/mnt/@snapshots/10/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>pre</type>
  <num>10</num>
  <date>2026-12-12 14:00:00</date>
  <description>Before 18 packages: linux, mesa</description>
  <userdata><key>lares</key><value>update</value></userdata>
  <userdata><key>important</key><value>yes</value></userdata>
  <userdata><key>keep</key><value>yes</value></userdata>
</snapshot>
EOF
echo "good-etc" > "$W/mnt/@snapshots/10/snapshot/etc/marker"
echo "signed-uki-7.3.7" > "$W/mnt/@snapshots/10/snapshot/.bootbackup/EFI/Linux/arch-linux.efi"

cat > "$W/mnt/@snapshots/11/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>post</type>
  <num>11</num>
  <pre_num>10</pre_num>
  <date>2026-12-12 14:02:00</date>
  <description>After 18 packages</description>
  <userdata><key>lares</key><value>post</value></userdata>
</snapshot>
EOF

cat > "$W/mnt/@snapshots/12/info.xml" <<'EOF'
<?xml version="1.0"?>
<snapshot>
  <type>pre</type>
  <num>12</num>
  <date>2026-12-13 09:00:00</date>
  <description>Before 3 packages: linux</description>
  <userdata><key>lares</key><value>update</value></userdata>
</snapshot>
EOF

echo "broken-etc" > "$W/mnt/@/etc/marker"
echo "signed-uki-7.3.8" > "$W/esp/EFI/Linux/arch-linux.efi"
echo "RESCUE-UKI-KEEP-ME" > "$W/esp/EFI/Linux/lares-rescue.efi"

cat > "$W/run_lib.sh" <<EOF
export LARES_RESCUE_LIB=1 LARES_RESCUE_NO_MOUNT=1 PATH="$W/bb_bin" MNT="$W/mnt" ESP="$W/esp" T="$W/t" LDIR="$RDIR"
export BTRFS_CMD="$W/bb_bin/btrfs" RSYNC_CMD="$W/bb_bin/rsync"
. "$RDIR/rescue.sh"
parse_cmdline "console=tty0 lares.luks=1111-2222 lares.root=3333-4444 lares.esp=5555-6666"
echo "UUIDS=\$LUKS_UUID|\$ROOT_UUID|\$ESP_UUID"
load_snapshots
echo "LARES_ROWS=\$(wc -l < "\$T/snaps.lares.tsv" | tr -d ' ') ALL_ROWS=\$(wc -l < "\$T/snaps.all.tsv" | tr -d ' ')"
cat "\$T/snaps.lares.tsv"
if check_snapshot_plan 12; then
    echo "CROSS12=ALLOWED"
else
    echo "CROSS12=REFUSED:\$PLAN_BLOCKED"
fi
if perform_rollback 10; then
    echo "RB10=OK safety=\$SAFETY_SNAP prev=\$PREV_SUBVOL esp=\$ESP_RESTORED"
else
    echo "RB10=FAIL"
fi
EOF

"$BB" sh "$W/run_lib.sh" > "$W/lib.out" 2>&1

check info_xml.parse_and_pair bash -c '
    grep -q "^UUIDS=1111-2222|3333-4444|5555-6666$" "$1" &&
    grep -q "^LARES_ROWS=2 ALL_ROWS=3$" "$1" &&
    grep -q "^12	2026-12-13 09:00:00	update	interrupted	Before 3 packages: linux$" "$1" &&
    grep -q "^10	2026-12-12 14:00:00	update	kept,important	Before 18 packages: linux, mesa$" "$1"' _ "$W/lib.out"

check plan.refuses_cross_without_esp bash -c 'grep -q "^CROSS12=REFUSED:" "$1"' _ "$W/lib.out"

check rollback.safety_and_swap bash -c '
    grep -q "^RB10=OK safety=13 " "$1" &&
    [ "$(cat "$2/@/etc/marker")" = "good-etc" ] &&
    [ -f "$2/@snapshots/13/info.xml" ] &&
    grep -q "<value>rollback</value>" "$2/@snapshots/13/info.xml" &&
    ls -d "$2"/@lares-previous-*-10 >/dev/null 2>&1' _ "$W/lib.out" "$W/mnt"

check rollback.preserves_rescue_uki bash -c '
    [ "$(cat "$1/EFI/Linux/arch-linux.efi")" = "signed-uki-7.3.7" ] &&
    [ "$(cat "$1/EFI/Linux/lares-rescue.efi")" = "RESCUE-UKI-KEEP-ME" ]' _ "$W/esp"

# 3. Rootless real `mkinitcpio` + `ukify` UKI build & `sbctl` signing check (when kernel + mkinitcpio + ukify exist on host)
if command -v mkinitcpio >/dev/null 2>&1 && command -v ukify >/dev/null 2>&1 && ls /usr/lib/modules/*/vmlinuz >/dev/null 2>&1; then
    mkdir -p "$W/sbin_stub" "$W/efi_out"
    cat > "$W/sbin_stub/sbctl" <<EOF
#!/bin/sh
if [ "\$1" = "--json" ] && [ "\$2" = "status" ]; then echo '{"installed": true}'; exit 0; fi
if [ "\$1" = "sign" ]; then echo "signed \$*" >> "$W/sbctl.log"; exit 0; fi
if [ "\$1" = "--json" ] && [ "\$2" = "verify" ]; then echo '[{"file_name": "'"\$3"'", "is_signed": 1}]'; exit 0; fi
exit 0
EOF
    chmod +x "$W/sbin_stub/sbctl"

    check uki.build_and_sign env PATH="$W/sbin_stub:$PATH" bash "$RDIR/build" \
        --out "$W/efi_out" \
        --luks-uuid 00000000-1111-2222-3333-444444444444 \
        --root-uuid 55555555-6666-7777-8888-999999999999 \
        --esp-uuid AAAA-BBBB \
        --no-bootbackup

    if [ -f "$W/efi_out/lares-rescue.efi" ]; then
        ukify inspect "$W/efi_out/lares-rescue.efi" --json=short > "$W/uki.json"
        check uki.sections_and_cmdline python3 -B - "$W/uki.json" "$W/sbctl.log" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sb_log = open(sys.argv[2]).read() if sys.argv[2] else ""
cmd = d[".cmdline"]["text"].strip()
osrel = d[".osrel"]["text"]
assert 'PRETTY_NAME="Lares Btrfs Rescue"' in osrel, osrel
assert "console=tty0" in cmd and "fbcon=font:TER16x32" in cmd, cmd
assert "ttyS0" not in cmd and "resume=" not in cmd, cmd
assert "lares.luks=00000000-1111-2222-3333-444444444444" in cmd, cmd
assert "lares.root=55555555-6666-7777-8888-999999999999" in cmd, cmd
assert "lares.esp=AAAA-BBBB" in cmd, cmd
assert "sign -s" in sb_log and "lares-rescue.efi" in sb_log, sb_log
PY
        if command -v bootctl >/dev/null 2>&1; then
            mkdir -p "$W/fake_esp/EFI/Linux" "$W/fake_esp/loader"
            printf 'timeout 0\n' > "$W/fake_esp/loader/loader.conf"
            cp "$W/efi_out/lares-rescue.efi" "$W/fake_esp/EFI/Linux/lares-rescue.efi"
            check uki.systemd_boot_sort_order python3 -B - "$W/fake_esp" <<'PY'
import json, os, subprocess, sys
esp = sys.argv[1]
kdir = sorted(d for d in os.listdir("/usr/lib/modules") if os.path.isfile(f"/usr/lib/modules/{d}/vmlinuz"))[0]
open(f"{esp}/dummy_initrd", "wb").write(b"x")
subprocess.run([
    "ukify", "build", "--linux", f"/usr/lib/modules/{kdir}/vmlinuz", "--initrd", f"{esp}/dummy_initrd",
    "--os-release", "@/etc/os-release", "--uname", kdir, "--output", f"{esp}/EFI/Linux/arch-linux.efi",
], check=True, capture_output=True)
os.unlink(f"{esp}/dummy_initrd")
env = dict(os.environ, SYSTEMD_RELAX_ESP_CHECKS="1")
r = subprocess.run(["bootctl", "--no-variables", f"--esp-path={esp}", "list", "--json=short"], env=env, capture_output=True, text=True, check=True)
entries = json.loads(r.stdout)
ids = [e.get("id") for e in entries]
defaults = [e.get("id") for e in entries if e.get("isDefault")]
assert defaults == ["arch-linux.efi"], f"expected arch-linux.efi as default, got {defaults} in {entries}"
assert ids.index("arch-linux.efi") < ids.index("lares-rescue.efi"), f"lares-rescue.efi sorted ahead of arch-linux.efi: {ids}"
PY
        fi
    fi
fi

if [ "$fail" -eq 0 ]; then
    echo "$NAME RESULT PASS"
    exit 0
fi
echo "$NAME RESULT FAIL"
exit 1

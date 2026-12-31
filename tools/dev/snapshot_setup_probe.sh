#!/usr/bin/env bash
# snapshot_setup_probe.sh -- `lares setup`'s rows for the system snapshots (R5) and for SSD TRIM, on a FAKE ROOT, and the printed R5 step run
# AS PRINTED with stubs for sudo, lares and proton-drive that only write down what they were asked (nothing is installed, no sudo is run,
# the real installer is never started: tools/dev/snapshot_install_probe.sh proves that one on its own fake root).
#
#   tools/dev/snapshot_setup_probe.sh             SNAPSHOT_SETUP RESULT PASS | FAIL
#   ARM=todoalways    an optional row that nobody asked for counts as a TO DO     -> "not installed, no config: not a TO DO"
#   ARM=trimhdd       the TRIM row also shows for a spinning disk                 -> "a spinning disk: no TRIM row"
#   ARM=timeshiftalways  the Timeshift removal is printed with no Timeshift      -> "no Timeshift: nothing printed about it"
#   ARM=halfokay      a tool with no hooks reads as installed                     -> "hooks missing is half installed: TO DO"
#   ARM=btrfsrestic   a btrfs root prints the restic installer                    -> "btrfs root"
#   ARM=btrfszzhook   an old zz-lares-snapshot-done.hook on btrfs counts as fine  -> "btrfs root with old zz-lares-snapshot-done.hook"
#   ARM=btrfssnappac  snap-pac on btrfs is ignored                                -> "btrfs root with snap-pac"
#   ARM=offsitekeyalways  offsite recovery key shows even when offsite is off     -> "btrfs root fine: ok row"
#
# A copy of tools/shell is the code under test (an arm patches that copy only). `lares setup` reads the machine as it is (read only); HOME,
# the runtime dir, the root prefix, /sys/block and systemctl are the probe's own.
set -u
cd "$(dirname "$0")/../.." || exit 1
if [ "${ARM:-}" = all ]; then   # every arm in turn, each its own run
    bad=0
    for a in todoalways trimhdd timeshiftalways halfokay btrfsrestic btrfszzhook btrfssnappac offsitekeyalways; do
        out=$(ARM=$a "$0" 2>&1 | tail -1); echo "  $out"
        case $out in *"failed as it must"*) ;; *) bad=1 ;; esac
    done
    [ "$bad" = 0 ] && { echo "SNAPSHOT_SETUP ARMS PASS"; exit 0; }
    echo "SNAPSHOT_SETUP ARMS FAIL"; exit 1
fi
W="$(mktemp -d "${SCRATCH:-/tmp}/sns.XXXXXX")"
trap '[ -n "${KEEP:-}" ] || rm -rf "$W"' EXIT
mkdir -p "$W/home" "$W/rt" "$W/stubs" "$W/repo/tools/shell" "$W/repo/tools/snapshot/root"
chmod 700 "$W/rt"
cp -p tools/shell/lares "$W/repo/tools/shell/lares"
for f in tools/shell/*; do [ -f "$f" ] && [ ! -e "$W/repo/$f" ] && cp -p "$f" "$W/repo/$f"; done
patch() {   # patch <old> <new>: one exact anchor in the copy, or the arm is gone
    python3 - "$W/repo/tools/shell/lares" "$1" "$2" << 'PY' || { echo "ARM anchor gone"; exit 3; }
import sys
p, a, b = sys.argv[1:]
s = open(p).read()
sys.exit(1) if s.count(a) != 1 else open(p, "w").write(s.replace(a, b))
PY
}
case "${ARM:-}" in
    "") ;;
    todoalways) patch '    snap_config_in && todo=1' '    todo=1' ;;
    trimhdd) patch '[ "$(cat "$d/queue/rotational" 2> /dev/null)" = 0 ] && ' '' ;;
    timeshiftalways) patch 'snap_timeshift_in() { [ -e' 'snap_timeshift_in() { return 0; [ -e' ;;
    halfokay) patch '    snap_hooks_in || { echo halfhooks; return; }
' '' ;;
    btrfsrestic) patch 'snap_is_btrfs() { [ "$(snap_root_fstype)" = btrfs ]; }' 'snap_is_btrfs() { return 1; }' ;;
    btrfszzhook)
        patch '|| [ -f "$ROOT_PREFIX$SNAP_HOOK_POST_OLD" ] ' ''
        patch 'snap_hooks_in() { [ -f "$ROOT_PREFIX$SNAP_HOOK_PRE" ] && [ -f "$ROOT_PREFIX$SNAP_HOOK_POST" ]; }' 'snap_hooks_in() { [ -f "$ROOT_PREFIX$SNAP_HOOK_PRE" ] && { [ -f "$ROOT_PREFIX$SNAP_HOOK_POST" ] || [ -f "$ROOT_PREFIX$SNAP_HOOK_POST_OLD" ]; }; }' ;;
    btrfssnappac) patch '{ snap_snappac_in || snap_bootbackup_hook_in; } && { echo snappac; return; }' ':' ;;
    offsitekeyalways) patch 'if snap_offsite_enabled; then' 'if true; then' ;;
    *) echo "unknown ARM=${ARM:-}"; exit 2 ;;
esac
# stubs: they write down their argv and do nothing else
for c in sudo lares proton-drive; do
    printf '#!/bin/sh\nprintf "%%s %%s\\n" "%s" "$*" >> "$STUBLOG"\n' "$c" > "$W/stubs/$c"
done
cat > "$W/stubs/systemctl" << 'STUB'
#!/bin/sh
[ "$1" = is-enabled ] && [ "$2" = fstrim.timer ] && { cat "$TRIMSTATE" 2> /dev/null || echo disabled; [ "$(cat "$TRIMSTATE" 2> /dev/null)" = enabled ]; exit; }
exit 1
STUB
chmod +x "$W/stubs/"*
SNAPREL=tools/snapshot/root
run_setup() {   # run_setup <name>: lares setup (.out) and lares setup R5 (.step) against the world $W/w-<name> (root prefix, home, /sys/block)
    local w="$W/w-$1"
    mkdir -p "$w/home" "$w/root" "$w/sys"
    env -i PATH="$W/stubs:/usr/bin:/bin" HOME="$w/home" XDG_RUNTIME_DIR="$W/rt" LARES_ROOT_PREFIX="$w/root" LARES_REPO="$W/repo" \
        LARES_ROOT_FSTYPE="$(cat "$w/fstype" 2> /dev/null || echo ext2/ext3)" LARES_ROOT_SUBVOL="$(cat "$w/subvol" 2> /dev/null || true)" \
        LARES_SYS_BLOCK="$w/sys" LARES_SYSTEMCTL="$W/stubs/systemctl" TRIMSTATE="$w/trim" \
        bash -c 'timeout 90 "$1/tools/shell/lares" setup > "$2.out" 2>&1; timeout 90 "$1/tools/shell/lares" setup R5 > "$2.step" 2>&1' _ "$W/repo" "$W/$1"
}
world() {   # world <name> <what...>: tool btrfstool hooks oldhooks repo index rescue timeshift config deployed olddeployed snapper snapcfg snappac pendingrb hdd ssd trimon btrfs
    local n=$1 w="$W/w-$1" x; shift
    mkdir -p "$w/home" "$w/root" "$w/sys"
    for x in "$@"; do
        case $x in
            tool) mkdir -p "$w/root/usr/local/lib/lares/snapshot"; : > "$w/root/usr/local/lib/lares/snapshot/lares-snapshot-root" ;;
            btrfstool) mkdir -p "$w/root/usr/local/lib/lares/snapshot"; : > "$w/root/usr/local/lib/lares/snapshot/lares-snapshot-root"; : > "$w/root/usr/local/lib/lares/snapshot/backend_btrfs.py" ;;
            hooks) mkdir -p "$w/root/etc/pacman.d/hooks"; : > "$w/root/etc/pacman.d/hooks/00-lares-snapshot.hook"; : > "$w/root/etc/pacman.d/hooks/zzz-lares-snapshot-done.hook" ;;
            oldhooks) mkdir -p "$w/root/etc/pacman.d/hooks"; : > "$w/root/etc/pacman.d/hooks/00-lares-snapshot.hook"; : > "$w/root/etc/pacman.d/hooks/zz-lares-snapshot-done.hook" ;;
            repo) mkdir -p "$w/root/.lares-snapshots/repo" ;;
            index) mkdir -p "$w/root/.lares-snapshots"; printf '%s\t1800000000\tupdate\tBefore 50 packages\n%s\t1799000000\tmanual\tManual\n' "a$(printf 'b%.0s' 1 2 3 4 5 6 7)" "c$(printf 'd%.0s' 1 2 3 4 5 6 7)" > "$w/root/.lares-snapshots/index.tsv" ;;
            rescue) mkdir -p "$w/root/boot/lares" "$w/root/etc/grub.d"; : > "$w/root/boot/lares/rescue.img"; : > "$w/root/etc/grub.d/45_lares_rescue" ;;
            timeshift) mkdir -p "$w/root/usr/bin" "$w/root/timeshift"; : > "$w/root/usr/bin/timeshift" ;;
            config) mkdir -p "$w/home/.config/quickshell/config"; echo '{}' > "$w/home/.config/quickshell/config/snapshots.jsonc" ;;
            offsiteon) mkdir -p "$w/home/.config/quickshell/config"; echo '{"offsite":{"enabled":true}}' > "$w/home/.config/quickshell/config/snapshots.jsonc" ;;
            offsitekeysaved) mkdir -p "$w/root/.lares-offsite"; echo '{"savedAt":1800000000}' > "$w/root/.lares-offsite/key.saved" ;;
            deployed) mkdir -p "$w/home/.local/state/lares/shell/current/$SNAPREL"
                : > "$w/home/.local/state/lares/shell/current/$SNAPREL/backend_btrfs.py"
                for f in install.sh uninstall.sh; do printf '#!/bin/sh\n' > "$w/home/.local/state/lares/shell/current/$SNAPREL/$f"; chmod +x "$w/home/.local/state/lares/shell/current/$SNAPREL/$f"; done ;;
            olddeployed) mkdir -p "$w/home/.local/state/lares/shell/current/$SNAPREL"
                for f in install.sh uninstall.sh; do printf '#!/bin/sh\n' > "$w/home/.local/state/lares/shell/current/$SNAPREL/$f"; chmod +x "$w/home/.local/state/lares/shell/current/$SNAPREL/$f"; done ;;
            snapper) mkdir -p "$w/root/usr/bin"; printf '#!/bin/sh\nexit 0\n' > "$w/root/usr/bin/snapper"; chmod +x "$w/root/usr/bin/snapper" ;;
            snapcfg) mkdir -p "$w/root/etc/snapper/configs"; : > "$w/root/etc/snapper/configs/root" ;;
            snappac) mkdir -p "$w/root/usr/share/libalpm/hooks"; : > "$w/root/usr/share/libalpm/hooks/05-snap-pac-pre.hook" ;;
            pendingrb) echo "/@lares-previous-20261213-120000" > "$w/subvol" ;;
            hdd) mkdir -p "$w/sys/sda/queue"; echo 1 > "$w/sys/sda/queue/rotational"; echo 4096 > "$w/sys/sda/queue/discard_max_bytes" ;;
            ssd) mkdir -p "$w/sys/nvme0n1/queue"; echo 0 > "$w/sys/nvme0n1/queue/rotational"; echo 2199023255040 > "$w/sys/nvme0n1/queue/discard_max_bytes" ;;
            trimon) echo enabled > "$w/trim" ;;
            btrfs) echo btrfs > "$w/fstype" ;;
        esac
    done
}
BAD=0
check() { local what=$1; shift; if "$@" > /dev/null 2>&1; then echo "SNS ok   $what"; else echo "SNS FAIL $what" | tee -a "$W/fails"; BAD=$((BAD + 1)); fi; }
row() { grep -aE "^  (ok|TO DO|-) +$2 " "$1"; }
world none hdd
world nodeploy_cfg config hdd
world deployed deployed hdd
world halfhooks tool config hdd; rm -rf "$W/w-halfhooks/home/.config"; world halfhooks tool hdd
world halftool hooks hdd
world nosnap tool hooks repo hdd
world norescue tool hooks repo index hdd
world fine tool hooks repo index rescue hdd
world fineshift tool hooks repo index rescue timeshift hdd
world shift deployed timeshift hdd
world ssdoff ssd
world ssdon ssd trimon
world btrfs_stale_deploy btrfs olddeployed hdd
world btrfs_nosnapper btrfs deployed hdd
world btrfs_noconfig btrfs snapper deployed hdd
world btrfs_f1 btrfs snapper snapcfg tool rescue config deployed hdd
world btrfs_oldhook btrfs snapper snapcfg btrfstool oldhooks deployed hdd
world btrfs_snappac btrfs snapper snapcfg snappac config deployed hdd
world btrfs_clean btrfs snapper snapcfg deployed hdd
world btrfs_halfhooks btrfs snapper snapcfg btrfstool deployed hdd
world btrfs_fine btrfs snapper snapcfg btrfstool hooks deployed hdd
world btrfs_offsite_unsaved btrfs snapper snapcfg btrfstool hooks deployed offsiteon hdd
world btrfs_offsite_saved btrfs snapper snapcfg btrfstool hooks deployed offsiteon offsitekeysaved hdd
world btrfs_pending btrfs snapper snapcfg btrfstool hooks pendingrb deployed hdd
world btrfs_shift btrfs snapper snapcfg snappac deployed timeshift hdd
for n in none nodeploy_cfg deployed halfhooks halftool nosnap norescue fine fineshift shift ssdoff ssdon \
         btrfs_stale_deploy btrfs_nosnapper btrfs_noconfig btrfs_f1 btrfs_oldhook btrfs_snappac btrfs_clean btrfs_halfhooks btrfs_fine btrfs_offsite_unsaved btrfs_offsite_saved btrfs_pending btrfs_shift; do
    run_setup "$n"
done
todos() { grep -acE '^  TO DO ' "$1"; }
check "nothing installed, no config: a dash row, not a TO DO, and the R5 step is printed when asked for" bash -c '
    grep -aqE "^  - +R5 system snapshots +not installed \(optional" "$1" && ! grep -aq "^R5  " "$1" && grep -aq "^R5  SYSTEM SNAPSHOTS" "$2" && ! grep -aqE "^  TO DO +R5" "$1"' _ "$W/none.out" "$W/none.step"
check "with config/snapshots.jsonc the same state is a TO DO (one more than without)" bash -c '
    grep -aqE "^  TO DO +R5 system snapshots +not installed" "$1" && [ "$(grep -acE "^  TO DO " "$1")" -eq "$(( $(grep -acE "^  TO DO " "$2") + 1 ))" ]' _ "$W/nodeploy_cfg.out" "$W/none.out"
check "no deployed snapshot: the installer line says to deploy first, and prints no path" bash -c '
    b=$(awk "/^R5  /{on=1; print; next} /^R[0-9]+  /{on=0} on" "$1")
    printf "%s\n" "$b" | grep -aq "(after .lares deploy.: the installer comes from" && ! printf "%s\n" "$b" | grep -aqE "^      sudo .*install.sh"' _ "$W/none.step"
check "a deployed snapshot: the installer and the uninstaller are the snapshot copy (not the repo)" bash -c '
    d="$2/home/.local/state/lares/shell/current/tools/snapshot/root"
    grep -aqx "      sudo $d/install.sh" "$1" && grep -aqx "      sudo $d/uninstall.sh" "$1"' _ "$W/deployed.step" "$W/w-deployed"
check "the tool without its hooks is half installed: TO DO, names the hooks" bash -c 'grep -aE "^  TO DO +R5" "$1" | grep -aq "pacman hooks are missing"' _ "$W/halfhooks.out"
check "hooks without the tool is half installed: TO DO" bash -c 'grep -aE "^  TO DO +R5" "$1" | grep -aq "hooks are in /etc/pacman.d/hooks but the tool is not"' _ "$W/halftool.out"
check "installed with no snapshot yet: a dash row naming lares snapshot create, no TO DO" bash -c 'grep -aE "^  - +R5" "$1" | grep -aq "no snapshot yet: lares snapshot create"' _ "$W/nosnap.out"
check "installed, snapshots, no rescue: a dash row with the count and the newest date" bash -c 'grep -aE "^  - +R5" "$1" | grep -aq "2 snapshot(s), the newest 2027-.*rescue image or its GRUB entry is missing"' _ "$W/norescue.out"
check "fine: an ok row with the count and the newest, no R5 step, nothing about Timeshift" bash -c '
    grep -aE "^  ok +R5" "$1" | grep -aq "2 snapshot(s), the newest .*the rescue is built" && ! grep -aq "^R5  " "$1" && ! grep -aqi timeshift "$1"' _ "$W/fine.out"
check "fine with Timeshift installed: only the Timeshift removal is printed, marked irreversible, three commands in order" bash -c '
    grep -aq "^    Timeshift, LAST" "$1" && grep -aq "IRREVERSIBLE" "$1" && ! grep -aq "^R5  SYSTEM" "$1" &&
    [ "$(grep -aE "^      sudo (timeshift --delete-all|rm -rf /timeshift|pacman -Rns timeshift)$" "$1" | tr "\n" "|")" = "      sudo timeshift --delete-all|      sudo rm -rf /timeshift|      sudo pacman -Rns timeshift|" ]' _ "$W/fineshift.out"
check "no Timeshift on the machine: nothing about it is printed" bash -c '! grep -aqi "timeshift" "$1" "$2"' _ "$W/none.out" "$W/none.step"
check "an SSD that takes discards with fstrim.timer off: an informational TRIM row with the command and the honest cause" bash -c '
    grep -aE "^  - +SSD TRIM" "$1" | grep -aq "sudo systemctl enable --now fstrim.timer" && grep -aE "^  - +SSD TRIM" "$1" | grep -aq "before its first TRIM" && ! grep -aE "^  TO DO +SSD" "$1"' _ "$W/ssdoff.out"
check "with fstrim.timer enabled the TRIM row is ok" bash -c 'grep -aqE "^  ok +SSD TRIM +fstrim.timer is enabled" "$1"' _ "$W/ssdon.out"
check "a spinning disk: no TRIM row" bash -c '! grep -aq "SSD TRIM" "$1"' _ "$W/none.out"
check "btrfs root before deploying backend_btrfs.py: refuses to print the stale restic install.sh" bash -c '
    b=$(awk "/^R5  /{on=1; print; next} /^R[0-9]+  /{on=0} on" "$2")
    grep -aE "^  - +R5 system snapshots +btrfs root: the restic installer is not for this machine" "$1" &&
    ! printf "%s\n" "$b" | grep -aqE "^      sudo .*(install|uninstall)\.sh"' _ "$W/btrfs_stale_deploy.out" "$W/btrfs_stale_deploy.step"
check "btrfs root without snapper (nosnapper): names pacman -S snapper and prints no restic rescue/offsite lines" bash -c '
    grep -aE "^  - +R5 system snapshots +btrfs root: snapper is not installed" "$1" &&
    grep -aq "^      sudo pacman -S snapper$" "$2" &&
    ! grep -aqE "lares snapshot rescue|proton-drive|lares snapshot offsite" "$1" "$2"' _ "$W/btrfs_nosnapper.out" "$W/btrfs_nosnapper.step"
check "btrfs root without snapper root config (noconfig): names /etc/snapper/configs/root" bash -c '
    grep -aE "^  - +R5 system snapshots +btrfs root: snapper has no .root. config" "$1"' _ "$W/btrfs_noconfig.out"
check "btrfs root with old restic part (F1 oldpart): TO DO row and prints the btrfs R5 installer" bash -c '
    d="$2/home/.local/state/lares/shell/current/tools/snapshot/root"
    grep -aE "^  TO DO +R5 system snapshots +btrfs root: old restic snapshot files" "$1" &&
    grep -aq "^R5  SYSTEM SNAPSHOTS (btrfs / snapper)" "$1" &&
    grep -aqx "      sudo $d/install.sh" "$1" &&
    ! grep -aqE "lares snapshot rescue|proton-drive" "$1"' _ "$W/btrfs_f1.out" "$W/w-btrfs_f1"
check "btrfs root with old zz-lares-snapshot-done.hook: TO DO (oldpart), never counted as fine" bash -c '
    grep -aE "^  TO DO +R5 system snapshots +btrfs root: old restic snapshot files" "$1"' _ "$W/btrfs_oldhook.out"
check "btrfs root with snap-pac: prints sudo pacman -Rns snap-pac and the btrfs installer" bash -c '
    d="$2/home/.local/state/lares/shell/current/tools/snapshot/root"
    grep -aE "^  TO DO +R5 system snapshots +btrfs root: snap-pac" "$1" &&
    grep -aqx "      sudo pacman -Rns snap-pac" "$1" &&
    grep -aqx "      sudo $d/install.sh" "$1"' _ "$W/btrfs_snappac.out" "$W/w-btrfs_snappac"
check "btrfs root, clean (btrfs-none): optional dash row, btrfs R5 header, no restic rescue/Proton lines" bash -c '
    grep -aE "^  - +R5 system snapshots +not installed \(optional; btrfs snapshots via snapper" "$1" &&
    grep -aq "^R5  SYSTEM SNAPSHOTS (btrfs / snapper)" "$2" &&
    ! grep -aqE "lares snapshot rescue|proton-drive|lares snapshot offsite" "$1" "$2"' _ "$W/btrfs_clean.out" "$W/btrfs_clean.step"
check "btrfs root without hooks (halfhooks): TO DO naming missing pacman hooks" bash -c '
    grep -aE "^  TO DO +R5 system snapshots +installed, the pacman hooks are missing" "$1"' _ "$W/btrfs_halfhooks.out"
check "btrfs root fine: ok row, no R5 section printed" bash -c '
    grep -aE "^  ok +R5 system snapshots +installed \(btrfs/snapper" "$1" && ! grep -aq "^R5  " "$1" && ! grep -aq "R5 offsite key" "$1"' _ "$W/btrfs_fine.out"
check "btrfs root fine with offsite.enabled and unsaved key: TO DO row and prints offsite-key commands" bash -c '
    grep -aqE "^  TO DO +R5 offsite key +save the Proton Drive recovery key" "$1" &&
    grep -aqx "      lares snapshot offsite-key" "$1" &&
    grep -aqx "      lares snapshot offsite-key --confirm-saved" "$1" &&
    ! grep -aq "^R5  SYSTEM" "$1"' _ "$W/btrfs_offsite_unsaved.out"
check "btrfs root fine with offsite.enabled and saved key: ok row, no offsite-key commands" bash -c '
    grep -aqE "^  ok +R5 offsite key +recovery key saved" "$1" &&
    ! grep -aq "lares snapshot offsite-key" "$1"' _ "$W/btrfs_offsite_saved.out"
check "btrfs root pending-rollback: ok row naming pending rollback and --cancel, no R5 install printed" bash -c '
    grep -aE "^  ok +R5 system snapshots +installed \(btrfs/snapper\); a rollback is pending" "$1" &&
    grep -aE "^  ok +R5" "$1" | grep -aq "lares snapshot rollback --cancel" &&
    ! grep -aq "^R5  " "$1"' _ "$W/btrfs_pending.out"
check "btrfs root with Timeshift + snap-pac: btrfs R5 commands run as printed in order, Timeshift lines unchanged" bash -c '
    export STUBLOG="$3/btrfs_stub.log"; : > "$STUBLOG"
    awk "/^R5  /{on=1; print; next} /^R[0-9]+  /{on=0} on" "$1" | grep -aE "^      (sudo |lares |proton-drive )" | sed "s/^ *//" > "$3/btrfs_cmds.sh"
    ( cd "$3" && PATH="$3/stubs:/usr/bin:/bin" bash "$3/btrfs_cmds.sh" > /dev/null 2>&1 )
    d="$2/home/.local/state/lares/shell/current/tools/snapshot/root"
    exp=$(printf "%s\n" "sudo pacman -Rns snap-pac" "sudo $d/install.sh" "lares snapshot create" "lares snapshot status" "sudo timeshift --delete-all" "sudo rm -rf /timeshift" "sudo pacman -Rns timeshift" "sudo $d/uninstall.sh")
    [ "$(cat "$STUBLOG")" = "$exp" ]' _ "$W/btrfs_shift.step" "$W/w-btrfs_shift" "$W"
# the printed R5 step, as printed: every command line goes to a stub that writes it down
export STUBLOG="$W/stub.log"; : > "$STUBLOG"
awk '/^R5  /{on=1; print; next} /^R[0-9]+  /{on=0} on' "$W/shift.step" | grep -aE '^      (sudo |lares |proton-drive )' | sed 's/^ *//' > "$W/cmds.sh"
( cd "$W" && PATH="$W/stubs:/usr/bin:/bin" bash "$W/cmds.sh" > /dev/null 2>&1 )
EXPECT="sudo $W/w-shift/home/.local/state/lares/shell/current/tools/snapshot/root/install.sh
lares snapshot create
lares snapshot rescue status
proton-drive auth login
lares snapshot offsite try
sudo timeshift --delete-all
sudo rm -rf /timeshift
sudo pacman -Rns timeshift
sudo $W/w-shift/home/.local/state/lares/shell/current/tools/snapshot/root/uninstall.sh"
check "the printed R5 commands run as printed, in this order: installer, create, rescue status, Proton login, offsite try, Timeshift's three, uninstaller" test "$(cat "$STUBLOG")" = "$EXPECT"
check "the installer the step names exists in the deployed copy and is executable" bash -c 'f=$(sed -n "1p" "$1" | sed "s/^sudo //"); [ -x "$f" ]' _ "$W/cmds.sh"
# (the packages' rows ask fc-list, and fontconfig keeps its own cache in a home that has none)
check "the setup run wrote nothing into the home or the fake root" bash -c '[ -z "$(find "$1/home" "$1/root" -newer "$2" -type f ! -path "$1/home/.cache/fontconfig/*" 2> /dev/null)" ]' _ "$W/w-none" "$W/rt"
if [ -n "${ARM:-}" ]; then
    case "$ARM" in todoalways) needle="not a TO DO" ;; trimhdd) needle="a spinning disk" ;; timeshiftalways) needle="no Timeshift on the machine" ;; halfokay) needle="without its hooks" ;; btrfsrestic) needle="btrfs root" ;; btrfszzhook) needle="btrfs root with old zz-lares-snapshot-done.hook" ;; btrfssnappac) needle="btrfs root with snap-pac:" ;; offsitekeyalways) needle="btrfs root fine: ok row" ;; esac
    if grep -aq "^SNS FAIL .*$needle" "$W/fails" 2> /dev/null; then echo "ARM $ARM: failed as it must"; exit 0; fi
    echo "ARM $ARM: DID NOT FAIL -- the probe cannot see it"; exit 1
fi
if [ "$BAD" -eq 0 ]; then echo "SNAPSHOT_SETUP RESULT PASS"; exit 0; fi
KEEP=1; echo "SNAPSHOT_SETUP RESULT FAIL ($BAD red: $W)"; exit 1

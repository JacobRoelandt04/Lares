#!/usr/bin/env python3
"""End-to-end KVM VM verification for Lares's btrfs snapshots backend and whole-@ rollback:

- Flat btrfs guest (`@`, `@home`, `@snapshots`, `@var_log`, `@pkg`, `@ollama`), snapper `root` config, systemd-boot + UKIs, no Secure Boot.
- Runs `install.sh` for real (removing `zz-sc-bootbackup.hook` and `45_lares_rescue`).
- Runs a two-transaction `yay`-like upgrade (`pacman -Su` upgrading `linux` + rebuilding the UKI, followed by `pacman -S tree` in the
  same `yay` ancestor process): proves ONE `pre` and ONE `post` snapshot spanning the whole run, `zzz-lares-snapshot-done.hook` capturing
  the newly built UKI into `/.bootbackup`, and reboots into the updated kernel.
- Injects failures at each rollback stage (kill after step 3 leaving `@` missing -> recovered via `rollback --cancel`; failure at step 4
  `btrfs subvolume snapshot` -> unwound; failure at step 5 ESP `rsync` -> new `@` deleted, `@lares-previous-*` and `/boot` restored).
- Runs a real `rollback <N>` followed by `rollback --cancel` (confirming `@` and `/boot` UKI put back).
- Runs a real `rollback <N>`, performs a **real UEFI reboot**, and verifies:
    1. the booted subvolume is the new `@` (`findmnt` + subvolume ID)
    2. `uname -r` reverted to the old kernel and `/usr/lib/modules/$(uname -r)/kernel` is intact
    3. `/etc` and packages inside `@` reverted while `@home` and `@ollama` stayed untouched
    4. `lares-snapshot-root tidy` deleted `@lares-previous-*` after booting into the rolled-back `@`.

    run_btrfs.py [--keep]    ends in `SNAPSHOT_VM btrfs RESULT PASS|FAIL`
"""
import json
import os
import re
import shlex
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import vmlib as L
from build_btrfs_base import BASE_BTRFS

REPO = os.path.abspath(os.path.join(HERE, "../../.."))
LIB = "/usr/local/lib/lares/snapshot"
QS = "/home/vmuser/qs"
SSH_PORT = 2228


class Results:
    def __init__(self):
        self.checks = []
        self.t0 = time.time()

    def step(self, name, ok, detail=""):
        self.checks.append((name, bool(ok)))
        line = f"  CHECK btrfs.{name} {'ok' if ok else 'FAIL'}"
        if not ok and detail:
            line += " " + str(detail).strip()[:500]
        print(line, flush=True)
        return bool(ok)

    def failed(self):
        return [n for n, ok in self.checks if not ok]


def uki_uname(vm, path="/boot/EFI/Linux/arch-linux.efi"):
    rc, out = vm.ssh(f"ukify inspect {shlex.quote(path)} --json=short", check=False)
    if rc != 0:
        return ""
    try:
        d = json.loads(out)
        u = d.get(".uname") or {}
        return (u.get("text") or "").strip() if isinstance(u, dict) else ""
    except Exception:
        return ""


def root_json(vm, *args):
    cmd = f"python3 -I {LIB}/lares-snapshot-root " + " ".join(shlex.quote(a) for a in args)
    rc, out = vm.ssh(cmd, check=False)
    obj = None
    for line in reversed(out.strip().splitlines()):
        try:
            obj = json.loads(line)
            break
        except Exception:
            continue
    return rc, obj, out


def reboot_and_wait(vm, prev_boot_id, timeout=240):
    vm.ssh("nohup bash -c 'sleep 1; systemctl reboot' >/dev/null 2>&1 &", check=False)
    time.sleep(6)
    end = time.time() + timeout
    while time.time() < end:
        if not vm.alive():
            raise RuntimeError("VM process exited during reboot")
        r = subprocess.run(vm.ssh_args() + ["cat /proc/sys/kernel/random/boot_id"], capture_output=True, text=True)
        if r.returncode == 0 and r.stdout.strip() and r.stdout.strip() != prev_boot_id:
            return r.stdout.strip()
        time.sleep(2)
    raise TimeoutError("VM did not finish rebooting into a new boot_id")


def main():
    keep = "--keep" in sys.argv
    subprocess.run([sys.executable, os.path.join(HERE, "build_btrfs_base.py")], check=True)
    L.stop_leftovers()
    res = Results()
    disk = L.new_overlay(BASE_BTRFS, "btrfs")
    vm = L.VM("btrfs", disk, ssh_port=SSH_PORT, graphics=False)
    vm.start()
    try:
        vm.wait_ssh(300)

        # ---- 1. Verify flat btrfs layout & initial UKI boot ----
        _, layout_out = vm.ssh(
            "findmnt -no FSTYPE,FSROOT /; findmnt -no FSROOT /.snapshots; findmnt -no FSROOT /home; "
            "findmnt -no FSROOT /var/cache/pacman/pkg; uname -r; cat /proc/sys/kernel/random/boot_id"
        )
        lines = [x.strip() for x in layout_out.strip().splitlines() if x.strip()]
        fstype_root, snap_fsroot, home_fsroot, pkg_fsroot, uname_old, boot_id0 = lines[:6]
        uki0 = uki_uname(vm)
        res.step(
            "boot_layout",
            fstype_root == "btrfs /@" and snap_fsroot == "/@snapshots" and home_fsroot == "/@home"
            and pkg_fsroot == "/@pkg" and bool(uname_old) and uki0 == uname_old,
            f"layout={lines} uki0={uki0}",
        )

        # ---- 2. Upload repo tools and run real install.sh on btrfs ----
        tar = subprocess.run(["tar", "-C", REPO, "-c", "tools/snapshot", "tools/lib"], capture_output=True, check=True).stdout
        subprocess.run(vm.ssh_args() + [f"mkdir -p {QS} && tar -x -C {QS}"], input=tar, check=True, capture_output=True)
        vm.ssh(
            "mkdir -p /home/vmuser/.config/quickshell/config && "
            'printf \'{"minFreeGB": 1, "keep": 3, "keepImportant": 3}\\n\' > /home/vmuser/.config/quickshell/config/snapshots.jsonc && '
            "chown -R vmuser:vmuser /home/vmuser/.config /home/vmuser/qs"
        )
        rc, inst_out = vm.ssh(f"cd {QS}/tools/snapshot/root && printf 'yes\\n' | SUDO_USER=vmuser bash install.sh", check=False, timeout=300)
        rc_st, st0, _ = root_json(vm, "status")
        hooks_ok = (
            vm.ssh(
                "test -f /etc/pacman.d/hooks/00-lares-snapshot.hook && "
                "test -f /etc/pacman.d/hooks/zzz-lares-snapshot-done.hook && "
                "test ! -e /etc/pacman.d/hooks/zz-sc-bootbackup.hook && "
                "test ! -e /etc/grub.d/45_lares_rescue && "
                "test ! -e /.lares-snapshots",
                check=False,
            )[0]
            == 0
        )
        excl = set((st0 or {}).get("excludedSubvolumes") or [])
        res.step(
            "install",
            rc == 0 and "Installed (btrfs backend" in inst_out and hooks_ok and rc_st == 0
            and (st0 or {}).get("backend") == "btrfs" and (st0 or {}).get("repo") is True
            and {"@home", "@var_log", "@pkg", "@ollama"}.issubset(excl),
            f"rc={rc} hooks_ok={hooks_ok} st0={st0}",
        )

        # ---- 3. Real two-transaction yay-like update (repo upgrade incl. linux + second package in one run) ----
        yay_script = """#!/bin/bash
set -euo pipefail
cp /root/new-core.db /var/lib/pacman/sync/core.db
cp /root/new-extra.db /var/lib/pacman/sync/extra.db
pacman -Su --noconfirm
cp /root/old-extra.db /var/lib/pacman/sync/extra.db
pacman -S --noconfirm tree
cp /root/new-extra.db /var/lib/pacman/sync/extra.db
"""
        vm.ssh(f"cat > /usr/local/bin/yay <<'EOF'\n{yay_script}EOF\nchmod 755 /usr/local/bin/yay")
        rc_up, up_out = vm.ssh("/usr/local/bin/yay > /tmp/yay.log 2>&1; r=$?; tail -25 /tmp/yay.log; exit $r", check=False, timeout=1800)
        _, yay_log = vm.ssh("cat /tmp/yay.log", check=False)
        done_matches = re.findall(r"lares-snapshot: done (\d+) added=0 seconds=\d+", yay_log)
        skip_run_seen = "lares-snapshot: skip run" in yay_log
        _, ls1, _ = root_json(vm, "list")
        recs1 = (ls1 or {}).get("records") or []
        snap_short = recs1[0]["short"] if recs1 else ""
        changed_names = {c["name"] for c in (recs1[0].get("changed") or [])} if recs1 else set()
        uki_new = uki_uname(vm, "/boot/EFI/Linux/arch-linux.efi")
        uki_live_backup = uki_uname(vm, "/.bootbackup/EFI/Linux/arch-linux.efi")
        uki_snap_backup = uki_uname(vm, f"/.snapshots/{snap_short}/snapshot/.bootbackup/EFI/Linux/arch-linux.efi") if snap_short else ""

        _, snap_log = vm.ssh("cat /var/log/lares-snapshot.log 2>/dev/null || true", check=False)
        rc_user_snap, user_snap_out = vm.ssh("snapper --jsonout -c root list", check=False)
        r0_summary = {k: recs1[0].get(k) for k in ("short", "post", "state", "important", "critical", "count")} if recs1 else {}
        res.step(
            "yay_one_pair_and_esp_sync",
            rc_up == 0 and len(done_matches) == 1 and skip_run_seen and len(recs1) == 1
            and recs1[0].get("state") == "done" and recs1[0].get("important") is True
            and "linux" in (recs1[0].get("critical") or [])
            and {"linux", "tree"}.issubset(changed_names)
            and bool(uki_new) and uki_new != uname_old
            and uki_live_backup == uki_new and uki_snap_backup == uname_old
            and rc_user_snap == 0 and '"lares": "update"' in user_snap_out,
            f"rc={rc_up} done={done_matches} skip={skip_run_seen} r0={r0_summary} has_lt={( 'linux' in changed_names, 'tree' in changed_names )} "
            f"uki_old={uname_old} uki_new={uki_new} live_bk={uki_live_backup} snap_bk={uki_snap_backup} log={snap_log}",
        )

        # Plant post-update markers inside @ and inside @home, then reboot into the new kernel
        vm.ssh(
            "echo after-update > /etc/after-update-marker && "
            "echo keep-me-in-home > /home/vmuser/after-update-home && "
            "chown vmuser:vmuser /home/vmuser/after-update-home && sync"
        )
        boot_id1 = reboot_and_wait(vm, boot_id0)
        _, uname_after_up = vm.ssh("uname -r")
        uname_after_up = uname_after_up.strip()
        mod_new_ok = vm.ssh("test -d /usr/lib/modules/$(uname -r)/kernel", check=False)[0] == 0
        res.step(
            "reboot_into_updated_kernel",
            uname_after_up == uki_new and uname_after_up != uname_old and mod_new_ok,
            f"uname={uname_after_up} expected={uki_new}",
        )

        # ---- 4. Failure injections at steps 3, 4 and 5 ----
        # 4a. Crash right after step 3 (`mv @ @lares-previous-...`, leaving `@` missing): status names `--cancel`, and `--cancel` recovers `@`
        vm.ssh(
            "mkdir -p /run/lares/t5 && mount -o subvolid=5 /dev/vda2 /run/lares/t5 && "
            "mv /run/lares/t5/@ /run/lares/t5/@lares-previous-20261213-010203 && umount /run/lares/t5 && rmdir /run/lares/t5"
        )
        _, st_miss, _ = root_json(vm, "status")
        miss_prob = " ".join((st_miss or {}).get("problems") or [])
        rc_fixmiss, fixmiss_obj, fixmiss_raw = root_json(vm, "rollback", "--cancel")
        _, st_after_miss, _ = root_json(vm, "status")
        res.step(
            "fail_step3_missing_at_recovered",
            (st_miss or {}).get("rollback", {}).get("pending") is True
            and "@ missing" in miss_prob and "--cancel" in miss_prob
            and rc_fixmiss == 0 and (fixmiss_obj or {}).get("ok") is True
            and (st_after_miss or {}).get("rollback", {}).get("pending") is False,
            f"st_miss={st_miss} fix={rc_fixmiss}:{fixmiss_raw} after={st_after_miss}",
        )

        # 4b. Failure at step 4 (`btrfs subvolume snapshot` fails after `@` was renamed): unwinds `@` back cleanly
        vm.ssh(
            "cp -p /usr/bin/btrfs /usr/bin/btrfs.real && "
            "cat > /usr/bin/btrfs <<'EOF'\n"
            "#!/bin/sh\n"
            '[ "$1" = subvolume ] && [ "$2" = snapshot ] && { echo "injected snapshot failure" >&2; exit 1; }\n'
            'exec /usr/bin/btrfs.real "$@"\n'
            "EOF\nchmod 755 /usr/bin/btrfs"
        )
        rc_f4, f4_obj, f4_raw = root_json(vm, "rollback", snap_short)
        vm.ssh("mv -f /usr/bin/btrfs.real /usr/bin/btrfs")
        _, st_f4, _ = root_json(vm, "status")
        _, subvols_f4 = vm.ssh("btrfs subvolume list /")
        res.step(
            "fail_step4_snapshot_unwound",
            rc_f4 != 0 and (f4_obj or {}).get("ok") is False
            and (st_f4 or {}).get("rollback", {}).get("pending") is False
            and "@lares-previous-" not in subvols_f4
            and uki_uname(vm) == uki_new,
            f"rc={rc_f4} f4={f4_raw} subvols={subvols_f4}",
        )

        # 4c. Failure at step 5 (ESP `rsync` fails after new `@` was snapshotted): deletes unbooted `@`, restores old `@` and `/boot`
        vm.ssh(
            "rm -f /tmp/rsync_failed_once && cp -p /usr/bin/rsync /usr/bin/rsync.real && "
            "cat > /usr/bin/rsync <<'EOF'\n"
            "#!/bin/sh\n"
            'if [ ! -f /tmp/rsync_failed_once ]; then\n'
            '    touch /tmp/rsync_failed_once\n'
            '    echo corrupt > /boot/corrupt-marker\n'
            '    echo "injected esp rsync failure" >&2\n'
            '    exit 1\n'
            'fi\n'
            'exec /usr/bin/rsync.real "$@"\n'
            "EOF\nchmod 755 /usr/bin/rsync"
        )
        rc_f5, f5_obj, f5_raw = root_json(vm, "rollback", snap_short)
        vm.ssh("mv -f /usr/bin/rsync.real /usr/bin/rsync && rm -f /tmp/rsync_failed_once")
        _, st_f5, _ = root_json(vm, "status")
        _, subvols_f5 = vm.ssh("btrfs subvolume list /")
        no_corrupt = vm.ssh("test ! -e /boot/corrupt-marker", check=False)[0] == 0
        res.step(
            "fail_step5_esp_unwound",
            rc_f5 != 0 and (f5_obj or {}).get("ok") is False
            and (st_f5 or {}).get("rollback", {}).get("pending") is False
            and "@lares-previous-" not in subvols_f5
            and no_corrupt and uki_uname(vm) == uki_new,
            f"rc={rc_f5} f5={f5_raw} no_corrupt={no_corrupt} subvols={subvols_f5}",
        )

        # ---- 5. Real rollback + `--cancel` before reboot ----
        rc_pl, plan_obj, _ = root_json(vm, "plan", snap_short)
        rc_rb1, rb1_obj, rb1_raw = root_json(vm, "rollback", snap_short)
        _, st_pend1, _ = root_json(vm, "status")
        uki_while_pend = uki_uname(vm)
        rc_can, can_obj, can_raw = root_json(vm, "rollback", "--cancel")
        _, st_after_can, _ = root_json(vm, "status")
        _, subvols_can = vm.ssh("btrfs subvolume list /")
        uki_after_can = uki_uname(vm)
        res.step(
            "rollback_and_cancel",
            rc_pl == 0 and (plan_obj or {}).get("ok") is True and (plan_obj or {}).get("kernelCross") is True
            and rc_rb1 == 0 and (rb1_obj or {}).get("espRestored") is True
            and (st_pend1 or {}).get("rollback", {}).get("pending") is True and uki_while_pend == uname_old
            and rc_can == 0 and (can_obj or {}).get("ok") is True
            and (st_after_can or {}).get("rollback", {}).get("pending") is False
            and "@lares-previous-" not in subvols_can and uki_after_can == uki_new,
            f"rb1={rb1_raw} uki_pend={uki_while_pend} can={can_raw} uki_can={uki_after_can}",
        )

        # ---- 6. Real rollback + REAL REBOOT + post-boot verification + tidy cleanup ----
        _, running_id_before = vm.ssh("btrfs inspect-internal rootid /")
        running_id_before = int(running_id_before.strip())
        rc_rb2, rb2_obj, rb2_raw = root_json(vm, "rollback", snap_short)
        res.step(
            "rollback_staged_for_reboot",
            rc_rb2 == 0 and (rb2_obj or {}).get("ok") is True and (rb2_obj or {}).get("espRestored") is True,
            rb2_raw,
        )

        reboot_and_wait(vm, boot_id1)

        _, post_out = vm.ssh(
            "findmnt -no FSROOT /; btrfs inspect-internal rootid /; uname -r; "
            "test -d /usr/lib/modules/$(uname -r)/kernel && echo MOD_OK || echo MOD_BAD; "
            "test ! -e /etc/after-update-marker && echo ETC_REVERTED || echo ETC_STALE; "
            "! pacman -Q tree >/dev/null 2>&1 && echo PKG_REVERTED || echo PKG_STALE; "
            "test -f /home/vmuser/after-update-home && grep -q 'btrfs thesis' /home/vmuser/Documents/thesis.txt && "
            "test $(stat -c %s /var/lib/ollama/models/huge.gguf) = 4194304 && echo OUTSIDE_OK || echo OUTSIDE_BAD"
        )
        plines = [x.strip() for x in post_out.strip().splitlines() if x.strip()]
        fsroot_post, rootid_post_s, uname_post, mod_post, etc_post, pkg_post, outside_post = plines[:7]
        rootid_post = int(rootid_post_s)
        _, st_post, _ = root_json(vm, "status")
        res.step(
            "booted_new_at_and_modules_match",
            fsroot_post == "/@" and rootid_post != running_id_before
            and uname_post == uname_old and mod_post == "MOD_OK"
            and etc_post == "ETC_REVERTED" and pkg_post == "PKG_REVERTED" and outside_post == "OUTSIDE_OK"
            and (st_post or {}).get("rollback", {}).get("pending") is False
            and (st_post or {}).get("rollback", {}).get("runningOnRollback") is True,
            f"plines={plines} old_id={running_id_before} st_post={st_post}",
        )

        # Run `tidy` and verify `@lares-previous-*` is removed now that we booted into the rolled-back `@`
        rc_tidy, tidy_out = vm.ssh(f"python3 -I {LIB}/lares-snapshot-root tidy", check=False)
        _, subvols_final = vm.ssh("btrfs subvolume list /")
        _, st_final, _ = root_json(vm, "status")
        res.step(
            "tidy_removes_previous_root",
            rc_tidy == 0 and "@lares-previous-" not in subvols_final
            and (st_final or {}).get("rollback", {}).get("runningOnRollback") is False,
            f"rc_tidy={rc_tidy} out={tidy_out} subvols={subvols_final}",
        )

        # ---- 7. Standalone boot-time rescue UKI (`/boot/EFI/Linux/lares-rescue.efi`) recovers a bricked `@` ----
        rc_rbld, rbld_out = vm.ssh(f"python3 -I {LIB}/lares-snapshot-root rescue-build --serial", check=False, timeout=600)
        _, st_resc, _ = root_json(vm, "status")
        rc_mk, mk_out = vm.ssh(f"python3 -I {LIB}/lares-snapshot-root create --note 'Before bricking root'", check=False)
        _, ls_pre_brick, _ = root_json(vm, "list")
        good_short = ((ls_pre_brick or {}).get("records") or [{}])[0].get("short", "")
        _, boot_id_pre_brick = vm.ssh("cat /proc/sys/kernel/random/boot_id")
        boot_id_pre_brick = boot_id_pre_brick.strip()

        # Verify systemd-boot sees `lares-rescue.efi`, arm oneshot boot into it, then brick `@` by deleting systemd init!
        rc_bc, bc_out = vm.ssh(
            "bootctl list | grep -q 'lares-rescue.efi' && bootctl set-oneshot lares-rescue.efi && "
            "echo bricked > /etc/bricked-marker && rm -f /sbin/init /usr/lib/systemd/systemd && sync",
            check=False,
        )
        m_serial = vm.mark()
        vm.ssh("nohup sh -c 'sleep 0.3; echo b > /proc/sysrq-trigger' >/dev/null 2>&1 &", check=False)
        vm.expect(r"Lares Btrfs Rescue\s+--\s+offline @ subvolume rollback", 240, since=m_serial)
        m_sel = vm.mark()
        vm.send("\r")
        vm.expect(r"Type yes and press Enter to roll back", 60, since=m_sel)
        m_yes = vm.mark()
        vm.send("yes\r")
        vm.expect(r"Press Enter to restart into the rolled-back system", 120, since=m_yes)
        vm.send("\r")

        vm.wait_ssh(300)
        _, resc_post = vm.ssh(
            "cat /proc/sys/kernel/random/boot_id; "
            "test -x /usr/lib/systemd/systemd && echo INIT_OK || echo INIT_BAD; "
            "test ! -e /etc/bricked-marker && echo UNBRICKED || echo STILL_BRICKED; "
            "test -f /boot/EFI/Linux/lares-rescue.efi && echo UKI_KEPT || echo UKI_GONE; "
            "test -f /home/vmuser/after-update-home && echo HOME_KEPT || echo HOME_GONE"
        )
        rlines = [x.strip() for x in resc_post.strip().splitlines() if x.strip()]
        _, ls_after_resc, _ = root_json(vm, "list")
        resc_reasons = [r.get("reason") for r in ((ls_after_resc or {}).get("records") or [])]
        res.step(
            "uki_rescue_recovers_unbootable_at",
            rc_rbld == 0 and (st_resc or {}).get("rescue", {}).get("entry") is True
            and rc_mk == 0 and bool(good_short) and rc_bc == 0
            and len(rlines) >= 5 and rlines[0] != boot_id_pre_brick
            and rlines[1:5] == ["INIT_OK", "UNBRICKED", "UKI_KEPT", "HOME_KEPT"]
            and "rollback" in resc_reasons,
            f"rc_rbld={rc_rbld} out={rbld_out[-400:]} st_resc={st_resc} rc_bc={rc_bc}:{bc_out} rlines={rlines} reasons={resc_reasons}",
        )

    finally:
        vm.kill()
        if not keep and os.path.exists(disk):
            os.unlink(disk)

    bad = res.failed()
    ok = not bad
    dt = int(time.time() - res.t0)
    print(f"SNAPSHOT_VM btrfs RESULT {'PASS' if ok else 'FAIL'} ({dt} s){'' if ok else ' failed: ' + ', '.join(bad)}", flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

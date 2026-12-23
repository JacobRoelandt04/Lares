"""rollback.py: btrfs rollback planning, execution, cancellation and previous-root cleanup (docs/contracts/snapshots.md section 10).

Kept separate and small: every step logs one line to /var/log/lares-snapshot.log, verifies the running root subvolume ID before any
subvolume deletion, restores /boot only when the kernel crosses (verifying / signing EFI binaries via sbctl when enrolled), and unwinds
in reverse order on any error after renaming `@`.
"""
import contextlib
import glob
import io
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import backend_btrfs  # noqa: E402
import common  # noqa: E402
import snaprules  # noqa: E402
from common import (  # noqa: E402
    MOUNT_BIN,
    UMOUNT_BIN,
    Busy,
    Failure,
    Lines,
    need_root,
    pacman_transaction_running,
)

CLONE_NEWNS = getattr(os, "CLONE_NEWNS", 0x00020000)
KERNEL_PKGS = ("linux", "linux-lts", "linux-zen", "linux-hardened", "intel-ucode", "amd-ucode")


def _direct_rootid(ctx, abs_path):
    try:
        r = subprocess.run([ctx.btrfs, "inspect-internal", "rootid", abs_path], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=15)
    except (OSError, subprocess.TimeoutExpired):
        return None
    s = (r.stdout or "").strip()
    return int(s) if r.returncode == 0 and s.isdigit() else None


def _nested_child_subvolumes(ctx, subvol_abs_path):
    """Find nested child subvolumes under <subvol_abs_path> via `btrfs subvolume list`, deepest path first."""
    sub_name = os.path.basename(subvol_abs_path)
    prefix = sub_name + "/"
    target = ctx.p("/") or "/"
    try:
        r = subprocess.run([ctx.btrfs, "subvolume", "list", target], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return []
    if r.returncode != 0:
        return []
    children = []
    for line in (r.stdout or "").splitlines():
        m = backend_btrfs.SUBVOL_LINE_RE.match(line)
        if not m:
            continue
        cid = int(m.group(1))
        rel = m.group(3)
        if rel.startswith(prefix):
            child_rel = rel[len(prefix):]
            children.append((cid, os.path.join(subvol_abs_path, child_rel)))
    children.sort(key=lambda item: (item[1].count("/"), len(item[1])), reverse=True)
    return children


def _safe_delete_subvolume(ctx, subvol_abs_path, running_id):
    """Delete a btrfs subvolume (and any nested child subvolumes inside it, deepest first), refusing if its ID cannot be read or matches the running root's ID."""
    sub_id = _direct_rootid(ctx, subvol_abs_path)
    if running_id is None or sub_id is None or sub_id == running_id:
        raise Failure("layout", "refusing to delete the running root subvolume (%s, id=%s)" % (os.path.basename(subvol_abs_path), sub_id))
    children = _nested_child_subvolumes(ctx, subvol_abs_path)
    for cid, child_path in children:
        if cid == running_id or _direct_rootid(ctx, child_path) == running_id:
            raise Failure("layout", "refusing to delete a nested subvolume in use by the running root (%s)" % child_path)
    for _, child_path in children:
        if not os.path.lexists(child_path):
            continue
        cr = subprocess.run([ctx.btrfs, "subvolume", "delete", child_path], stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60)
        if cr.returncode != 0:
            raise Failure("layout", "btrfs subvolume delete %s failed: %s"
                          % (child_path, (cr.stderr or "").strip()[:160] or "status %d" % cr.returncode))
    r = subprocess.run([ctx.btrfs, "subvolume", "delete", subvol_abs_path], stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60)
    if r.returncode != 0:
        raise Failure("layout", "btrfs subvolume delete %s failed: %s"
                      % (os.path.basename(subvol_abs_path), (r.stderr or "").strip()[:160] or "status %d" % r.returncode))


@contextlib.contextmanager
def top_level_mount(ctx, device):
    """Yield a directory holding btrfs top-level subvolid=5 in a private mount namespace (or ctx.mount_top in offline probes)."""
    if ctx.mount_top:
        yield ctx.mount_top
        return
    if not device:
        raise Failure("layout", "could not determine the btrfs root device from mountinfo")
    # Trigger any systemd automount on /boot in the parent namespace before unsharing
    with contextlib.suppress(OSError):
        os.listdir(ctx.p("/boot"))
    os.makedirs(ctx.rundir, mode=0o755, exist_ok=True)
    mnt = "%s/top.%d" % (ctx.rundir, os.getpid())
    os.makedirs(mnt, mode=0o700, exist_ok=True)
    mounted = False
    try:
        try:
            os.unshare(CLONE_NEWNS)
            subprocess.run([MOUNT_BIN, "--make-rprivate", "/"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=15, check=True)
        except (AttributeError, OSError, subprocess.SubprocessError) as e:
            raise Failure("layout", "could not enter a private mount namespace: %s" % e)
        r = subprocess.run([MOUNT_BIN, "-t", "btrfs", "-o", "subvolid=5", device, mnt], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=30)
        if r.returncode != 0:
            raise Failure("layout", "mount subvolid=5 failed: %s" % ((r.stderr or "").strip()[:160] or "status %d" % r.returncode))
        mounted = True
        yield mnt
    finally:
        if mounted:
            subprocess.run([UMOUNT_BIN, "-l", mnt], stdin=subprocess.DEVNULL, capture_output=True, env=ctx.btrfs_env(), timeout=15)
        with contextlib.suppress(OSError):
            os.rmdir(mnt)


def _uki_uname(ctx, efi_path):
    """Read `.uname.text` from a UKI using `ukify inspect <efi> --json=short` (positional FILE before --json=short)."""
    if not os.access(ctx.ukify, os.X_OK):
        return ""
    try:
        r = subprocess.run([ctx.ukify, "inspect", efi_path, "--json=short"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    if r.returncode != 0:
        return ""
    try:
        data = json.loads(r.stdout or "{}")
    except ValueError:
        return ""
    uname = data.get(".uname") if isinstance(data, dict) else None
    return str(uname.get("text", "")).strip() if isinstance(uname, dict) else ""


def inspect_esp_and_kernel_cross(ctx, snap_dir, before_pkgs, now_pkgs):
    """Return (kernel_cross, esp_copy) comparing live /boot against <snap_dir>."""
    live_boot = ctx.p("/boot")
    snap_boot = snap_dir + "/.bootbackup"
    live_ukis = [p for p in sorted(glob.glob(live_boot + "/EFI/Linux/*.efi")) if os.path.basename(p) != "lares-rescue.efi"]
    snap_ukis = [p for p in sorted(glob.glob(snap_boot + "/EFI/Linux/*.efi")) if os.path.basename(p) != "lares-rescue.efi"]

    if live_ukis or snap_ukis:
        esp_copy = bool(snap_ukis)
    elif os.path.isdir(live_boot + "/loader/entries"):
        esp_copy = bool(glob.glob(snap_boot + "/loader/entries/*.conf")) and bool(glob.glob(snap_boot + "/vmlinuz-*"))
    else:
        esp_copy = os.path.isdir(snap_boot) and bool(os.listdir(snap_boot))

    kernel_cross = False
    for kpkg in KERNEL_PKGS:
        if before_pkgs.get(kpkg) != now_pkgs.get(kpkg):
            kernel_cross = True

    if live_ukis:
        for efi in live_ukis:
            kver = _uki_uname(ctx, efi)
            if not kver or not os.path.isdir("%s/usr/lib/modules/%s" % (snap_dir, kver)):
                kernel_cross = True
    else:
        # Non-UKI fallback: compare installed module trees under /usr/lib/modules
        try:
            live_mods = {e for e in os.listdir(ctx.p("/usr/lib/modules")) if os.path.isdir(ctx.p("/usr/lib/modules/" + e))}
        except OSError:
            live_mods = set()
        try:
            snap_mods = {e for e in os.listdir(snap_dir + "/usr/lib/modules") if os.path.isdir(snap_dir + "/usr/lib/modules/" + e)}
        except OSError:
            snap_mods = set()
        if live_mods != snap_mods:
            kernel_cross = True

    return kernel_cross, esp_copy


def _resolve_target_snapshot(ctx, short):
    """Return (short_str, time_unix, title_str, snap_dir) for a valid snapper `root` snapshot, or None."""
    s = str(short).strip()
    if not s.isdigit() or int(s) <= 0:
        return None
    num = int(s)
    rows = backend_btrfs.snapper_list_raw(ctx)
    row = next((r for r in rows if isinstance(r, dict) and r.get("number") == num), None)
    if row is None or row.get("type") == "post":
        return None
    snap_dir = ctx.p("/.snapshots/%d/snapshot" % num)
    if not os.path.isdir(snap_dir):
        return None
    rec = backend_btrfs.find_record(ctx, s)
    if rec:
        return s, rec["time"], snaprules.title(rec), snap_dir
    t = backend_btrfs.parse_snapper_utc(row.get("date", ""))
    desc = (row.get("description") or "").strip() or ("Snapshot #%s" % s)
    return s, t, desc, snap_dir


def plan_rollback(ctx, short):
    """Build the contract section 10 rollback plan JSON for <short>. Returns None if <short> does not exist."""
    lay = backend_btrfs.layout_state(ctx)
    if not (lay["hasConfig"] and lay["fstype"] == "btrfs" and os.access(ctx.snapper, os.X_OK)):
        return None
    resolved = _resolve_target_snapshot(ctx, short)
    if resolved is None:
        return None
    s, snap_time, snap_title, snap_dir = resolved

    before = backend_btrfs.installed_fast(snap_dir)
    now = backend_btrfs.installed_fast(ctx.p(""))
    packages_back = []
    removed_since = []
    for name in sorted(before):
        to_ver = before[name]
        cur_ver = now.get(name)
        if cur_ver is None:
            removed_since.append({"name": name, "to": to_ver})
        elif cur_ver != to_ver:
            packages_back.append({"name": name, "now": cur_ver, "to": to_ver})
    new_since = [name for name in sorted(now) if name not in before]

    kernel_cross, esp_copy = inspect_esp_and_kernel_cross(ctx, snap_dir, before, now)

    touched_names = [p["name"] for p in packages_back] + new_since + [p["name"] for p in removed_since]
    qs_changed = sorted({n for n in touched_names if snaprules.glob_match("quickshell*", n) or snaprules.glob_match("qt6-*", n)})

    blocked = []
    if not lay["ok"]:
        blocked.append(lay["reason"] or "btrfs layout is not ready")
    if lay["missingAt"] and lay["reason"] and lay["reason"] not in blocked:
        blocked.append(lay["reason"])
    if lay["rollback"]["pending"]:
        blocked.append("a rollback is already pending; restart or cancel it first")
    if pacman_transaction_running(ctx):
        blocked.append("a package transaction is running")
    if kernel_cross and not esp_copy:
        blocked.append("kernel crosses, but snapshot #%s has no /.bootbackup ESP copy" % s)

    return {
        "ok": len(blocked) == 0,
        "backend": "btrfs",
        "short": s,
        "time": snap_time,
        "title": snap_title,
        "packagesBack": packages_back,
        "newSince": new_since,
        "removedSince": removed_since,
        "kernelCross": kernel_cross,
        "espCopy": esp_copy,
        "quickshell": qs_changed,
        "blockedBy": blocked,
    }


def _sbctl_enrolled(ctx):
    if not os.access(ctx.sbctl, os.X_OK):
        return False
    try:
        r = subprocess.run([ctx.sbctl, "--json", "status"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=15)
    except (OSError, subprocess.TimeoutExpired):
        return False
    if r.returncode != 0:
        return False
    try:
        st = json.loads(r.stdout or "{}")
    except ValueError:
        return False
    return bool(isinstance(st, dict) and st.get("installed"))


def _efi_files_under_boot(ctx):
    efi_root = ctx.p("/boot/EFI")
    out = []
    if not os.path.isdir(efi_root):
        return out
    for dirpath, _, filenames in os.walk(efi_root):
        for fn in sorted(filenames):
            if fn.lower().endswith(".efi"):
                out.append(os.path.join(dirpath, fn))
    out.sort()
    return out


def _is_efi_signed(ctx, efi_path):
    try:
        r = subprocess.run([ctx.sbctl, "--json", "verify", efi_path], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return False
    if r.returncode != 0:
        return False
    try:
        rows = json.loads(r.stdout or "[]")
    except ValueError:
        return False
    if not isinstance(rows, list) or not rows:
        return False
    return all(isinstance(e, dict) and bool(e.get("is_signed")) for e in rows)


def _restore_and_verify_esp(ctx, src_bootbackup):
    """Copy <src_bootbackup>/ to /boot/ via rsync, then verify/sign all /boot/EFI/**/*.efi when sbctl is enrolled."""
    if not os.path.isdir(src_bootbackup):
        raise Failure("esp", "%s does not exist" % src_bootbackup)
    if not os.access(ctx.rsync, os.X_OK):
        raise Failure("esp", "rsync (%s) is not installed" % ctx.rsync)
    boot = ctx.p("/boot")
    os.makedirs(boot, mode=0o755, exist_ok=True)
    r = subprocess.run(
        [ctx.rsync, "-rtc", "--delete", "--exclude=/EFI/Linux/lares-rescue.efi", src_bootbackup.rstrip("/") + "/", boot.rstrip("/") + "/"],
        stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=120,
    )
    if r.returncode != 0:
        raise Failure("esp", "rsync to /boot failed: %s" % ((r.stderr or "").strip()[:160] or "status %d" % r.returncode))

    if _sbctl_enrolled(ctx):
        for efi in _efi_files_under_boot(ctx):
            if not _is_efi_signed(ctx, efi):
                sr = subprocess.run([ctx.sbctl, "sign", efi], stdin=subprocess.DEVNULL,
                                    capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60)
                if sr.returncode != 0 or not _is_efi_signed(ctx, efi):
                    raise Failure("esp", "Secure Boot signature failed for %s" % efi)


def _test_fault_point(ctx, step_num):
    if not ctx.test:
        return
    if os.environ.get("SNAPSHOT_ROLLBACK_KILL_AFTER") == str(step_num):
        os._exit(99)
    if os.environ.get("SNAPSHOT_ROLLBACK_FAIL_AFTER") == str(step_num):
        raise Failure("internal", "injected failure after step %d" % step_num)


def _snapshots_subvol_name(ctx):
    for m in ctx.mounts():
        if m["target"] == "/.snapshots" and m["fstype"] == "btrfs":
            sub = m["root"].lstrip("/")
            if sub:
                return sub
    return "@snapshots"


def execute_rollback(ctx, short):
    need_root(ctx)
    plan = plan_rollback(ctx, short)
    if plan is None:
        print(json.dumps({"ok": False, "error": "no such snapshot"}))
        return 3
    if not plan["ok"]:
        print(json.dumps({"ok": False, "error": "; ".join(plan["blockedBy"])}))
        return 4

    settings, _ = ctx.settings()
    # Step 1: take a snapper safety snapshot ("Before rolling back to <date>", lares=rollback,note=<short>)
    ctx.log_line("rollback #%s step 1: creating safety snapshot" % plan["short"], backend="btrfs")
    try:
        safety = backend_btrfs.create_snapshot(ctx, settings, Lines(io.StringIO()), "rollback", plan["short"], [], None)
    except Busy as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1

    try:
        with backend_btrfs.operation(ctx, "rollback"):
            lay = backend_btrfs.layout_state(ctx)
            if not lay["ok"] or lay["missingAt"] or lay["rollback"]["pending"]:
                print(json.dumps({"ok": False, "error": lay["reason"] or "a rollback is already pending"}))
                return 4
            if pacman_transaction_running(ctx):
                print(json.dumps({"ok": False, "error": "a package transaction is running"}))
                return 4

            running_id = lay["runningId"]
            stamp = time.strftime("%Y%m%d-%H%M%S", time.gmtime())
            prev_name = "@lares-previous-%s-%s" % (stamp, plan["short"])

            ctx.log_line("rollback #%s step 2: mounting subvolid=5" % plan["short"], backend="btrfs")
            with top_level_mount(ctx, lay["device"]) as top:
                at_path = os.path.join(top, "@")
                prev_path = os.path.join(top, prev_name)
                snap_sub = _snapshots_subvol_name(ctx)
                snap_src = os.path.join(top, snap_sub, plan["short"], "snapshot")
                if not os.path.isdir(snap_src):
                    snap_src = ctx.p("/.snapshots/%s/snapshot" % plan["short"])
                if not os.path.isdir(at_path):
                    raise Failure("layout", "top-level @ was not found under subvolid=5")
                if not os.path.isdir(snap_src):
                    raise Failure("layout", "snapshot source %s was not found" % snap_src)

                renamed = False
                created_at = False
                esp_touched = False
                try:
                    # Step 3: rename @ -> @lares-previous-<stamp>-<short>
                    ctx.log_line("rollback #%s step 3: rename @ -> %s" % (plan["short"], prev_name), backend="btrfs")
                    os.rename(at_path, prev_path)
                    renamed = True
                    _test_fault_point(ctx, 3)

                    # Step 4: writable snapshot of target -> @
                    ctx.log_line("rollback #%s step 4: snapshot %s -> @" % (plan["short"], snap_src), backend="btrfs")
                    r = subprocess.run([ctx.btrfs, "subvolume", "snapshot", snap_src, at_path], stdin=subprocess.DEVNULL,
                                       capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60)
                    if r.returncode != 0:
                        raise Failure("layout", "btrfs subvolume snapshot failed: %s"
                                      % ((r.stderr or "").strip()[:160] or "status %d" % r.returncode))
                    created_at = True
                    _test_fault_point(ctx, 4)

                    # Step 5: ESP restore (ONLY when kernelCross is true)
                    if plan["kernelCross"]:
                        ctx.log_line("rollback #%s step 5: restoring ESP from new @/.bootbackup" % plan["short"], backend="btrfs")
                        esp_touched = True
                        _restore_and_verify_esp(ctx, os.path.join(at_path, ".bootbackup"))
                    else:
                        ctx.log_line("rollback #%s step 5: skipped ESP restore (no kernel crossing)" % plan["short"], backend="btrfs")
                    _test_fault_point(ctx, 5)
                except BaseException as err:
                    # Step 6: unwind in reverse order
                    ctx.log_line("rollback #%s step 6: unwinding after error (%s)" % (plan["short"], err), backend="btrfs")
                    if esp_touched:
                        prev_bb = os.path.join(prev_path, ".bootbackup")
                        if not os.path.isdir(prev_bb):
                            prev_bb = ctx.p("/.bootbackup")
                        if os.path.isdir(prev_bb):
                            with contextlib.suppress(Exception):
                                _restore_and_verify_esp(ctx, prev_bb)
                    if created_at and os.path.lexists(at_path):
                        with contextlib.suppress(Exception):
                            _safe_delete_subvolume(ctx, at_path, running_id)
                    if renamed and os.path.lexists(prev_path) and not os.path.lexists(at_path):
                        os.rename(prev_path, at_path)
                    ctx.touch_stamp()
                    if isinstance(err, Failure):
                        raise
                    raise Failure("internal", str(err))

            ctx.log_line("rollback #%s ready (previous=%s, espRestored=%s)" % (plan["short"], prev_name, plan["kernelCross"]), backend="btrfs")
            ctx.touch_stamp()
            print(json.dumps({
                "ok": True,
                "short": plan["short"],
                "safetyShort": safety["short"],
                "previous": prev_name,
                "espRestored": bool(plan["kernelCross"]),
            }))
            return 0
    except Busy as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1


def cancel_rollback(ctx):
    need_root(ctx)
    try:
        with backend_btrfs.operation(ctx, "rollback"):
            lay = backend_btrfs.layout_state(ctx)
            if not lay["ok"] or not lay["rollback"]["pending"]:
                print(json.dumps({"ok": False, "error": "no rollback is pending"}))
                return 4
            if pacman_transaction_running(ctx):
                print(json.dumps({"ok": False, "error": "a package transaction is running"}))
                return 4
            running_id = lay["runningId"]
            prev_name = lay["rollback"]["previous"]
            if not prev_name:
                print(json.dumps({"ok": False, "error": "could not find the previous @ subvolume"}))
                return 1

            ctx.log_line("rollback --cancel: restoring %s -> @" % prev_name, backend="btrfs")
            with top_level_mount(ctx, lay["device"]) as top:
                at_path = os.path.join(top, "@")
                prev_path = os.path.join(top, prev_name)
                if not os.path.isdir(prev_path):
                    raise Failure("layout", "%s was not found under subvolid=5" % prev_name)
                prev_id = _direct_rootid(ctx, prev_path)
                if prev_id != running_id:
                    raise Failure("layout", "%s (id=%s) is not the running root (id=%s)" % (prev_name, prev_id, running_id))

                # Restore /boot from the running system's /.bootbackup when /boot has files and /.bootbackup exists
                prev_bb = os.path.join(prev_path, ".bootbackup")
                if not os.path.isdir(prev_bb):
                    prev_bb = ctx.p("/.bootbackup")
                boot_dir = ctx.p("/boot")
                if os.path.isdir(prev_bb) and os.listdir(prev_bb) and os.path.isdir(boot_dir) and os.listdir(boot_dir):
                    _restore_and_verify_esp(ctx, prev_bb)

                if os.path.lexists(at_path):
                    _safe_delete_subvolume(ctx, at_path, running_id)
                os.rename(prev_path, at_path)

            ctx.log_line("rollback --cancel: @ restored from %s" % prev_name, backend="btrfs")
            ctx.touch_stamp()
            print(json.dumps({"ok": True}))
            return 0
    except Busy as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1


def delete_previous_subvolume(ctx, prev_name, expected_id, running_id):
    """Called by `tidy` AFTER the machine has booted into the rolled-back `@` (`atId == runningId`)."""
    if not prev_name.startswith("@lares-previous-"):
        return False
    if running_id is None or expected_id == running_id:
        raise Failure("layout", "refusing to delete the running root subvolume (%s)" % prev_name)
    lay = backend_btrfs.layout_state(ctx)
    if not lay["ok"] or lay["rollback"]["pending"] or lay["runningId"] != running_id:
        return False
    with top_level_mount(ctx, lay["device"]) as top:
        prev_path = os.path.join(top, prev_name)
        if not os.path.lexists(prev_path):
            return False
        _safe_delete_subvolume(ctx, prev_path, running_id)
    ctx.log_line("tidy deleted previous root subvolume %s (id=%s)" % (prev_name, expected_id), backend="btrfs")
    return True


def cmd_plan(ctx, args):
    try:
        plan = plan_rollback(ctx, args.short)
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1
    if plan is None:
        print(json.dumps({"ok": False, "error": "no such snapshot"}))
        return 3
    print(json.dumps(plan))
    return 0


def cmd_rollback(ctx, args):
    if getattr(args, "cancel", False):
        if getattr(args, "short", None):
            print(json.dumps({"ok": False, "error": "--cancel takes no snapshot number"}))
            return 2
        return cancel_rollback(ctx)
    if not getattr(args, "short", None):
        print(json.dumps({"ok": False, "error": "a snapshot number or --cancel is required"}))
        return 2
    return execute_rollback(ctx, args.short)

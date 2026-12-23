"""offsite_btrfs.py: Option 1 Proton Drive off-site staging for the btrfs backend (docs/contracts/snapshots.md section 9).

Packs frozen read-only snapshots of `@home` (excluding caches, Steam, Trash, and by default Music/Videos) + `/etc` + a persistent
machine blueprint into an encrypted format-2 `restic` repository in a dedicated top-level subvolume (`@lares_offsite`, mounted at
`/.lares-offsite`, outside `@` so OS snapshots and rollbacks never duplicate or revert it). Sources are bind-mounted at fixed paths
(`/run/lares/offsite-src/{home,etc,blueprint}`) in a private mount namespace and backed up relative to that directory so restic
always matches its parent snapshot, skips unchanged files, and restores clean `home/`, `etc/`, `blueprint/` trees.
`lares-offsite` then syncs `/.lares-offsite/repo` to Proton Drive as ciphertext without ever reading `/.lares-offsite/key` (0600 root:root).
"""
import contextlib
import ctypes
import fcntl
import json
import os
import secrets
import select
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time

import backend_btrfs
import home_history
import rollback
from common import (
    Busy,
    Failure,
    Interrupted,
    free_bytes,
    handle_offsite_key,
    human,
    key_saved as _key_saved_in,
    make_pdeathsig_preexec,
    need_root,
    pid_alive,
    repo_id_of,
    stop_group,
    write_atomic,
)

OFFSITE_REL = "/.lares-offsite"
OFFSITE_SRC_REL = "/run/lares/offsite-src"
RECENT_SNAP_SECONDS = 300
PRUNE_EVERY = 7 * 86400
PRUNE_MAX_UNUSED = "40%"
PACMAN_BIN = "/usr/bin/pacman"

CLONE_NEWNS = getattr(os, "CLONE_NEWNS", 0x00020000)
CLONE_NEWUSER = getattr(os, "CLONE_NEWUSER", 0x10000000)
MS_RDONLY = 1
MS_REMOUNT = 32
MS_BIND = 4096
MS_REC = 16384
MS_PRIVATE = 1 << 18
MNT_DETACH = 2

_active_child = None
_in_private_ns = False


def offsite_dir(ctx):
    return ctx.p(OFFSITE_REL)


def key_saved(ctx):
    return _key_saved_in(offsite_dir(ctx))


def key_exists(ctx):
    return os.path.isfile(os.path.join(offsite_dir(ctx), "key"))


def _on_term(_signum, _frame):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    proc = _active_child
    if proc is not None and proc.poll() is None:
        stop_group(proc)
    raise Interrupted()


def _stdout_pipe_fd():
    """Return stdout's fd when stdout is a pipe (e.g. from `lares-offsite` across `pkexec`), else None."""
    try:
        fd = sys.stdout.fileno()
        if stat.S_ISFIFO(os.fstat(fd).st_mode):
            return fd
    except (OSError, ValueError):
        pass
    return None


def _print_json(obj):
    data = (json.dumps(obj) + "\n").encode("utf-8")
    try:
        sys.stdout.flush()
        os.write(sys.stdout.fileno(), data)
    except (BrokenPipeError, OSError, ValueError):
        pass


def _create_offsite_subvolume(ctx, device):
    """Create top-level `@lares_offsite` in a forked child so the parent stays in the host mount namespace."""
    r_fd, w_fd = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.close(r_fd)
        err_msg = ""
        rc = 0
        try:
            with rollback.top_level_mount(ctx, device) as top:
                sub_path = os.path.join(top, "@lares_offsite")
                if not os.path.isdir(sub_path):
                    r = subprocess.run(
                        [ctx.btrfs, "subvolume", "create", sub_path],
                        stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=30,
                    )
                    if r.returncode != 0:
                        err_msg = "could not create @lares_offsite subvolume: %s" % (r.stderr.strip()[:160] or r.returncode)
                        rc = 1
        except Exception as e:
            err_msg = str(e)
            rc = 1
        if err_msg:
            with contextlib.suppress(OSError):
                os.write(w_fd, err_msg.encode("utf-8", "replace"))
        os.close(w_fd)
        os._exit(rc)
    os.close(w_fd)
    chunks = []
    while True:
        chunk = os.read(r_fd, 4096)
        if not chunk:
            break
        chunks.append(chunk)
    os.close(r_fd)
    _, status = os.waitpid(pid, 0)
    if not os.WIFEXITED(status) or os.WEXITSTATUS(status) != 0:
        msg = b"".join(chunks).decode("utf-8", "replace").strip() or "could not create @lares_offsite subvolume"
        raise Failure("btrfs", msg)


def ensure_offsite_compartment(ctx):
    """Ensure `@lares_offsite` exists outside `@` and is mounted at `/.lares-offsite` in the host mount namespace."""
    odir = offsite_dir(ctx)
    os.makedirs(odir, mode=0o755, exist_ok=True)
    if ctx.test:
        if ctx.mount_top:
            os.makedirs(os.path.join(ctx.mount_top, "@lares_offsite"), mode=0o755, exist_ok=True)
        return odir

    lay = backend_btrfs.layout_state(ctx)
    if not lay["ok"]:
        raise Failure("layout", lay["reason"] or "btrfs layout is not ready")
    root_id = lay["runningId"]
    odir_id = backend_btrfs.btrfs_rootid(ctx, OFFSITE_REL)
    if odir_id is not None and odir_id != root_id:
        return odir

    # Format-2 restic packs are already compressed & encrypted; omit compress=zstd.
    mnt_cmd = ["/usr/bin/mount", "-t", "btrfs", "-o", "subvol=/@lares_offsite,noatime", lay["device"], odir]
    r_mnt = subprocess.run(mnt_cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=30)
    if r_mnt.returncode != 0:
        # First run: create `@lares_offsite` in a child mount namespace so this process stays in the host mount namespace.
        _create_offsite_subvolume(ctx, lay["device"])
        r_mnt = subprocess.run(mnt_cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=30)
        if r_mnt.returncode != 0:
            raise Failure("btrfs", "could not mount @lares_offsite at /.lares-offsite: %s" % (r_mnt.stderr.strip()[:160] or r_mnt.returncode))

    odir_id = backend_btrfs.btrfs_rootid(ctx, OFFSITE_REL)
    if odir_id is None or odir_id == root_id:
        raise Failure("btrfs", "/.lares-offsite did not mount as a separate subvolume outside @")
    return odir


def _repo_modes_ok(repo_dir, gid):
    """O(1) check that repo root is setgid `2750` and `config` is `0440` with the user's group.

    Restic >=0.14 mirrors `config`'s group-read bits onto every new file it writes, and `restic init` pre-creates all 256 `data/00..ff`
    subdirs; once initialized with setgid directories and `0440 config`, per-pack repo walks are unnecessary.
    """
    is_root = os.geteuid() == 0
    try:
        st_d = os.lstat(repo_dir)
        st_c = os.lstat(os.path.join(repo_dir, "config"))
    except OSError:
        return False
    if (st_d.st_mode & 0o7777) != 0o2750 or (st_c.st_mode & 0o7777) != 0o0440:
        return False
    if is_root and (st_d.st_gid != gid or st_c.st_gid != gid):
        return False
    return True


def fix_offsite_modes(repo_dir, gid):
    """One-time setup (at init or migration): set `root:<gid>`, dirs `2750` (setgid), files `0440`."""
    is_root = os.geteuid() == 0
    total = 0
    for dirpath, dirnames, filenames in os.walk(repo_dir):
        for name, want in [(".", 0o2750)] + [(f, 0o0440) for f in filenames] + [(d, 0o2750) for d in dirnames]:
            p = dirpath if name == "." else os.path.join(dirpath, name)
            try:
                st = os.lstat(p)
                if stat.S_ISLNK(st.st_mode):
                    continue
                if name != "." and want == 0o0440:
                    total += st.st_size
                if is_root and st.st_gid != gid:
                    os.chown(p, 0, gid)
                if (st.st_mode & 0o7777) != want:
                    os.chmod(p, want)
            except OSError:
                pass
    return total


def _offsite_restic_env(ctx, key_path, extra=None):
    env = {
        "PATH": "/usr/local/sbin:/usr/local/bin:/usr/bin:/bin",
        "HOME": "/root",
        "LC_ALL": "C",
        "LANG": "C",
        "RESTIC_PASSWORD_FILE": key_path,
    }
    if extra:
        env.update(extra)
    return env


def _generate_recovery_key():
    return "-".join(secrets.token_hex(4) for _ in range(4))


def _run_restic(ctx, repo_dir, key_path, args, cwd=None, timeout=None, extra_env=None, watch_pipe=True):
    """Run restic in its own process group with PR_SET_PDEATHSIG(SIGTERM) and caller-pipe monitoring."""
    global _active_child
    proc = subprocess.Popen(
        [ctx.restic, "-r", repo_dir] + list(args),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        cwd=cwd,
        env=_offsite_restic_env(ctx, key_path, extra_env),
        start_new_session=True,
        preexec_fn=make_pdeathsig_preexec(),
    )
    _active_child = proc
    out_fd = proc.stdout.fileno()
    err_fd = proc.stderr.fileno()
    pipe_fd = _stdout_pipe_fd() if watch_pipe else None
    poller = select.poll()
    poller.register(out_fd, select.POLLIN)
    poller.register(err_fd, select.POLLIN)
    if pipe_fd is not None:
        poller.register(pipe_fd, 0)
    open_fds = {out_fd, err_fd}
    out_chunks = []
    err_chunks = []
    deadline = (time.monotonic() + timeout) if timeout is not None else None
    try:
        while open_fds:
            wait_ms = 500
            if deadline is not None:
                rem = deadline - time.monotonic()
                if rem <= 0:
                    stop_group(proc)
                    return 124, "", "restic timed out"
                wait_ms = max(10, min(500, int(rem * 1000)))
            for fd, ev in poller.poll(wait_ms):
                if fd == pipe_fd:
                    if ev & (select.POLLERR | select.POLLHUP | select.POLLNVAL):
                        stop_group(proc)
                        raise Interrupted("caller closed output pipe")
                    continue
                if ev & (select.POLLIN | select.POLLHUP | select.POLLERR):
                    chunk = os.read(fd, 65536)
                    if not chunk:
                        poller.unregister(fd)
                        open_fds.discard(fd)
                    elif fd == out_fd:
                        out_chunks.append(chunk)
                    else:
                        err_chunks.append(chunk)
        proc.wait()
    except BaseException:
        stop_group(proc)
        raise
    finally:
        _active_child = None
        with contextlib.suppress(OSError):
            proc.stdout.close()
        with contextlib.suppress(OSError):
            proc.stderr.close()
    return (
        proc.returncode,
        b"".join(out_chunks).decode("utf-8", "replace"),
        b"".join(err_chunks).decode("utf-8", "replace"),
    )


def _restic_repo_bytes(ctx, repo_dir, key_path):
    """Query `restic stats --mode raw-data --json --no-cache` for packed size referenced by snapshots.

    Note: `raw-data` walks every snapshot's trees (decrypting tree blobs from packs under `--no-cache`) and excludes
    unreferenced/unpruned pack data, so this is called only on the first pack or after a weekly prune.
    """
    rc, out, _ = _run_restic(ctx, repo_dir, key_path, ["stats", "--mode", "raw-data", "--json", "--no-cache"], timeout=300)
    if rc != 0:
        return 0
    try:
        obj = json.loads(out)
        if isinstance(obj, dict):
            return int(obj.get("total_size") or 0)
    except (ValueError, TypeError):
        pass
    return 0


def ensure_offsite_repo(ctx, user):
    """Ensure `/.lares-offsite/{key,lock,repo}` exist and `repo` is initialized with setgid group-readable permissions."""
    if not os.access(ctx.restic, os.X_OK):
        raise Failure("restic", "restic (%s) is not installed (sudo pacman -S restic)" % ctx.restic)
    odir = ensure_offsite_compartment(ctx)
    os.chmod(odir, 0o755)
    key_path = os.path.join(odir, "key")
    if not os.path.isfile(key_path):
        fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
        try:
            os.write(fd, (_generate_recovery_key() + "\n").encode("ascii"))
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
    else:
        os.chmod(key_path, 0o600)

    lock_path = os.path.join(odir, "lock")
    if not os.path.exists(lock_path):
        fd_l = os.open(lock_path, os.O_WRONLY | os.O_CREAT | os.O_CLOEXEC, 0o644)
        os.fchmod(fd_l, 0o644)
        os.close(fd_l)

    repo_dir = os.path.join(odir, "repo")
    fresh_init = not os.path.isfile(os.path.join(repo_dir, "config"))
    if fresh_init:
        os.makedirs(repo_dir, mode=0o2750, exist_ok=True)
        if os.geteuid() == 0:
            os.chown(repo_dir, 0, user.pw_gid)
        rc, out, err = _run_restic(ctx, repo_dir, key_path, ["init", "--repository-version", "2"], timeout=120)
        if rc != 0:
            raise Failure("restic", "restic init failed: %s" % ((err or out).strip()[:160] or rc))
        fix_offsite_modes(repo_dir, user.pw_gid)
    elif not _repo_modes_ok(repo_dir, user.pw_gid):
        fix_offsite_modes(repo_dir, user.pw_gid)
    return odir, repo_dir, key_path, lock_path


@contextlib.contextmanager
def _exclusive_offsite_lock(lock_path, timeout=30):
    fd = os.open(lock_path, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o644)
    deadline = time.monotonic() + timeout
    try:
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise Busy("Proton Drive upload holds the off-site repository lock")
                time.sleep(0.2)
        yield
    finally:
        with contextlib.suppress(OSError):
            fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)


def compute_home_excludes(home_src, settings, defaults):
    """Build full `--exclude-file` lines for `home_src`, respecting `includeMedia`, `excludeHome`, and `includeHome`."""
    off_cfg = settings.get("offsite") or {}
    pats = []
    if not off_cfg.get("includeMedia", False):
        pats.extend(["Music", "Videos"])
    pats.extend(defaults.get("offsiteHomeExcludes") or [])
    for extra in off_cfg.get("excludeHome") or []:
        clean = str(extra).strip("/")
        if clean and clean not in pats:
            pats.append(clean)

    includes = [str(inc).strip("/") for inc in (off_cfg.get("includeHome") or []) if str(inc).strip("/")]
    filtered = []
    for p in pats:
        # Drop an exclude rule if `includeHome` explicitly asks for `p` or a path inside `p` (unless `p` has a wildcard)
        if any(inc == p or ("*" not in p and inc.startswith(p + "/")) for inc in includes):
            continue
        if p not in filtered:
            filtered.append(p)

    prefix = home_src.rstrip("/")
    return [prefix + "/" + p for p in filtered]


def _pacman_query(ctx, dbpath, conf_path, flag):
    """Query a snapshot's pacman database directly via `pacman --dbpath`."""
    cmd = [PACMAN_BIN, "--dbpath", dbpath]
    if conf_path and os.path.isfile(conf_path):
        cmd += ["--config", conf_path]
    cmd.append(flag)
    try:
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        ctx.log_line("offsite pacman %s failed: %s" % (flag, e), backend="btrfs")
        return None
    if r.returncode == 0:
        return [ln.strip() for ln in (r.stdout or "").splitlines() if ln.strip()]
    # pacman returns exit 1 with no error line when a filter (e.g. -Qqem) matches 0 packages
    if r.returncode == 1 and "error:" not in (r.stderr or "").lower():
        return []
    ctx.log_line("offsite pacman %s exited %d: %s" % (flag, r.returncode, (r.stderr or "").strip()[:160]), backend="btrfs")
    return None


def _snapshot_packages(ctx, root_snap_dir):
    """Return `(all_lines, native_lines, foreign_lines)` from the snapshot's own pacman database."""
    dbpath = os.path.join(root_snap_dir, "var/lib/pacman")
    if not os.path.isdir(os.path.join(dbpath, "local")) or not os.access(PACMAN_BIN, os.X_OK):
        return [], [], []
    conf = os.path.join(root_snap_dir, "etc/pacman.conf")
    all_lines = _pacman_query(ctx, dbpath, conf, "-Q")
    native = _pacman_query(ctx, dbpath, conf, "-Qqen")
    foreign = _pacman_query(ctx, dbpath, conf, "-Qqem")
    return all_lines or [], native or [], foreign or []


def _write_if_changed(path, data, mode=0o644):
    """Write `path` only when its content differs, preserving inode/ctime/mtime when unchanged."""
    if isinstance(data, str):
        data = data.encode("utf-8")
    try:
        st = os.lstat(path)
        if stat.S_ISREG(st.st_mode) and st.st_size == len(data):
            with open(path, "rb") as f:
                if f.read() == data:
                    return False
    except OSError:
        pass
    write_atomic(path, data, mode=mode)
    return True


def _write_blueprint(ctx, bp_dir, root_snap_dir):
    """Sync the persistent blueprint directory (`/.lares-offsite/blueprint`), touching only files whose content changed."""
    os.makedirs(bp_dir, mode=0o755, exist_ok=True)
    all_pkgs, native, foreign = _snapshot_packages(ctx, root_snap_dir)

    desired = {
        "packages-all.txt": ("\n".join(all_pkgs) + ("\n" if all_pkgs else "")).encode("utf-8"),
        "packages-native.txt": ("\n".join(native) + ("\n" if native else "")).encode("utf-8"),
        "packages-foreign.txt": ("\n".join(foreign) + ("\n" if foreign else "")).encode("utf-8"),
    }

    subs = backend_btrfs.btrfs_top_subvolumes(ctx) or []
    desired["btrfs-subvolumes.txt"] = "".join("%d\t%s\n" % (sid, spath) for sid, spath in subs).encode("utf-8")

    # Keep only stable btrfs/system mounts (no volatile mount IDs or transient USB/FUSE/sshfs mounts that break --skip-if-unchanged).
    stable_mounts = []
    for m in ctx.mounts():
        tgt = m.get("target") or ""
        if any(tgt == p or tgt.startswith(p + "/") for p in ("/run", "/tmp", "/media", "/mnt")):
            continue
        if m.get("fstype") == "btrfs" or tgt in ("/", "/boot", "/efi", "/home"):
            stable_mounts.append((tgt, m.get("root", ""), m.get("fstype", ""), m.get("source", ""), m.get("superOpts", "")))
    if stable_mounts:
        stable_mounts.sort()
        desired["mountinfo.txt"] = "".join(
            "%s\t%s\t%s\t%s\t%s\n" % (tgt, fstype, src, root, sopts)
            for tgt, root, fstype, src, sopts in stable_mounts
        ).encode("utf-8")

    for src_rel, out_name in (
        ("/etc/fstab", "fstab"),
        ("/etc/snapper/configs/root", "snapper-root.conf"),
        ("/etc/snapper/configs/home", "snapper-home.conf"),
    ):
        sp = os.path.join(root_snap_dir, src_rel.lstrip("/"))
        if os.path.isfile(sp) and not os.path.islink(sp):
            try:
                with open(sp, "rb") as sf:
                    desired[out_name] = sf.read()
            except OSError:
                pass

    desired["RESTORE.md"] = (
        "# Lares Btrfs Proton Drive Recovery Blueprint\n\n"
        "Snapshots hold three clean top-level trees: `home/`, `etc/`, and `blueprint/`.\n\n"
        "1. Install Arch Linux with your flat btrfs subvolumes (`@`, `@home`, `@snapshots`, `@home_snapshots`, `@var_log`, `@pkg`, `@ollama`, `@swap`).\n"
        "2. Sign in to `proton-drive auth login` and download the encrypted repository:\n"
        "   `lares snapshot offsite fetch /tmp/offsite-repo`\n"
        "3. Inspect or restore using the recovery key saved in Proton Pass:\n"
        "   `restic -r /tmp/offsite-repo snapshots`\n"
        "   `restic -r /tmp/offsite-repo restore latest --target /tmp/recovered`\n"
        "   Restored files land cleanly under `/tmp/recovered/home/`, `/tmp/recovered/etc/`, and `/tmp/recovered/blueprint/`.\n"
        "4. Reinstall explicit packages:\n"
        "   `sudo pacman -S --needed - < /tmp/recovered/blueprint/packages-native.txt`\n"
        "   `yay -S --needed - < /tmp/recovered/blueprint/packages-foreign.txt`\n"
    ).encode("utf-8")

    for name, content in desired.items():
        _write_if_changed(os.path.join(bp_dir, name), content, mode=0o644)

    for existing in list(os.listdir(bp_dir)):
        if existing not in desired:
            ep = os.path.join(bp_dir, existing)
            with contextlib.suppress(OSError):
                if os.path.isdir(ep) and not os.path.islink(ep):
                    shutil.rmtree(ep, ignore_errors=True)
                else:
                    os.unlink(ep)


def cleanup_stale_root_snaps(ctx, odir=None):
    """Remove any leftover transient `.root-snap.<pid>` subvolumes whose owning process is no longer alive.

    Safe to call both from `offsite pack` and from `backend_btrfs.cmd_tidy` (even if offsite was switched off after a crash).
    """
    if ctx.test:
        return
    base = odir or offsite_dir(ctx)
    try:
        entries = os.listdir(base)
    except OSError:
        return
    for name in entries:
        if not name.startswith(".root-snap."):
            continue
        suffix = name[len(".root-snap."):]
        if suffix.isdigit() and pid_alive(int(suffix)):
            continue
        p = os.path.join(base, name)
        if os.path.isdir(p):
            subprocess.run(
                [ctx.btrfs, "subvolume", "delete", p],
                stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60,
            )


def _newest_snapper_root(ctx):
    """Return `(snum, unix_time, snap_dir)` of the newest `snapper -c root` snapshot, or `('', 0, '')`."""
    rows = [r for r in backend_btrfs.snapper_list_raw(ctx) if isinstance(r, dict) and isinstance(r.get("number"), int) and r["number"] > 0]
    if not rows:
        return "", 0, ""
    rows.sort(key=lambda r: (backend_btrfs.parse_snapper_utc(r.get("date", "")), r["number"]), reverse=True)
    for r in rows:
        snum = str(r["number"])
        sdir = ctx.p("/.snapshots/%s/snapshot" % snum)
        if os.path.isdir(sdir):
            return snum, backend_btrfs.parse_snapper_utc(r.get("date", "")), sdir
    return "", 0, ""


def _create_baseline_root_snap(ctx):
    rc, out, err = backend_btrfs.snapper_call(
        ctx,
        ["create", "--type", "single", "--print-number", "--cleanup-algorithm", "",
         "--description", "Manual: offsite baseline", "--userdata", "lares=manual,note=offsite"],
    )
    if rc != 0:
        raise Failure("snapper", "could not create baseline root snapshot: %s" % (err.strip()[:160] or rc))
    snum = str(backend_btrfs._parse_created_number(out))
    return snum, ctx.p("/.snapshots/%s/snapshot" % snum)


@contextlib.contextmanager
def _frozen_root_source(ctx, odir, now_ts, newest_root):
    """Yield `(root_snum, root_snap_dir)` that is at most `RECENT_SNAP_SECONDS` old on btrfs.

    Reuses a fresh `snapper -c root` snapshot when <=5 min old; otherwise takes a transient read-only btrfs snapshot of `/` inside
    `/.lares-offsite/.root-snap.<pid>` so `/etc` and `/var/lib/pacman` match `/home`'s freshness without adding rows to snapper.
    """
    newest_snum, newest_ts, newest_dir = newest_root
    if newest_dir and now_ts - newest_ts <= RECENT_SNAP_SECONDS:
        yield newest_snum, newest_dir
        return

    if not ctx.test:
        tmp_snap = os.path.join(odir, ".root-snap.%d" % os.getpid())
        r = subprocess.run(
            [ctx.btrfs, "subvolume", "snapshot", "-r", "/", tmp_snap],
            stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60,
        )
        if r.returncode == 0 and os.path.isdir(tmp_snap):
            try:
                yield newest_snum or "live-ro", tmp_snap
            finally:
                subprocess.run(
                    [ctx.btrfs, "subvolume", "delete", tmp_snap],
                    stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=60,
                )
            return

    if newest_dir:
        yield newest_snum, newest_dir
        return
    yield _create_baseline_root_snap(ctx)


def _select_frozen_home(ctx, user, now_ts):
    """Return `(home_snum, home_user_dir)` from a fresh or <=5-min-old `snapper -c home` snapshot, else live home."""
    subvol = home_history._read_home_subvolume(ctx)
    user_dir = user.pw_dir.rstrip("/")
    if subvol and os.access(ctx.snapper, os.X_OK) and (user_dir == subvol or user_dir.startswith(subvol + "/")):
        user_rel = "" if user_dir == subvol else user_dir[len(subvol) + 1:]
        rows = home_history._snapper_home_rows(ctx)
        if rows:
            newest = rows[0]
            ntime = backend_btrfs.parse_snapper_utc(newest.get("date", ""))
            if now_ts - ntime <= RECENT_SNAP_SECONDS:
                snum = str(newest["number"])
                cand = home_history._snap_user_home(ctx, subvol, user_rel, snum)
                if os.path.isdir(cand):
                    return snum, cand
        rc, out, err = home_history._snapper_home_call(
            ctx,
            ["create", "--type", "single", "--print-number", "--cleanup-algorithm", "number",
             "--description", "Lares offsite sync", "--userdata", "lares=offsite"],
        )
        if rc == 0:
            snum = str(backend_btrfs._parse_created_number(out))
            cand = home_history._snap_user_home(ctx, subvol, user_rel, snum)
            if os.path.isdir(cand):
                return snum, cand
    live = ctx.p(user_dir)
    if not os.path.isdir(live):
        raise Failure("layout", "user home directory %s is missing" % user_dir)
    return "", live


def _enter_private_mount_ns(ctx):
    """Enter a private mount namespace so bind mounts are invisible to the host and auto-cleaned on exit/crash.

    Returns True when kernel bind mounts are available, False only as a non-root test fallback when user namespaces are disabled.
    """
    global _in_private_ns
    if _in_private_ns:
        return True
    libc = ctypes.CDLL(None, use_errno=True)
    if os.geteuid() == 0:
        try:
            os.unshare(CLONE_NEWNS)
        except (AttributeError, OSError) as e:
            raise Failure("layout", "could not enter a private mount namespace: %s" % e)
        if libc.mount(None, b"/", None, MS_REC | MS_PRIVATE, None) != 0:
            raise Failure("layout", "could not mark mounts private (errno %d)" % ctypes.get_errno())
        _in_private_ns = True
        return True

    # Unprivileged test mode: identity-mapped user+mount namespace gives real kernel bind mounts preserving inode/ctime.
    uid, gid = os.getuid(), os.getgid()
    try:
        os.unshare(CLONE_NEWUSER | CLONE_NEWNS)
        with open("/proc/self/setgroups", "w", encoding="ascii") as f:
            f.write("deny\n")
        with open("/proc/self/uid_map", "w", encoding="ascii") as f:
            f.write("%d %d 1\n" % (uid, uid))
        with open("/proc/self/gid_map", "w", encoding="ascii") as f:
            f.write("%d %d 1\n" % (gid, gid))
        libc.mount(None, b"/", None, MS_REC | MS_PRIVATE, None)
        _in_private_ns = True
        return True
    except (AttributeError, OSError):
        return False


@contextlib.contextmanager
def _staged_sources(ctx, home_src, etc_src, bp_dir):
    """Expose frozen sources at fixed paths `/run/lares/offsite-src/{home,etc,blueprint}` via private bind mounts."""
    src_root = ctx.p(OFFSITE_SRC_REL)
    sources = [(name, path) for name, path in (("home", home_src), ("etc", etc_src), ("blueprint", bp_dir)) if path and os.path.isdir(path)]
    os.makedirs(src_root, mode=0o700, exist_ok=True)
    use_bind = _enter_private_mount_ns(ctx)

    if use_bind:
        libc = ctypes.CDLL(None, use_errno=True)
        mounted = []
        created_dirs = []
        try:
            for name, src_path in sources:
                dst = os.path.join(src_root, name)
                os.makedirs(dst, mode=0o700, exist_ok=True)
                created_dirs.append(dst)
                if libc.mount(os.fsencode(src_path), os.fsencode(dst), None, MS_BIND, None) != 0:
                    raise Failure("layout", "bind mount %s -> %s failed (errno %d)" % (src_path, dst, ctypes.get_errno()))
                mounted.append(dst)
                if os.geteuid() == 0:
                    # Best-effort read-only bind remount (snapshots are already read-only).
                    libc.mount(None, os.fsencode(dst), None, MS_REMOUNT | MS_BIND | MS_RDONLY, None)
            yield src_root, [name for name, _ in sources]
        finally:
            for dst in reversed(mounted):
                libc.umount2(os.fsencode(dst), MNT_DETACH)
            for dst in reversed(created_dirs):
                with contextlib.suppress(OSError):
                    os.rmdir(dst)
            with contextlib.suppress(OSError):
                os.rmdir(src_root)
        return

    # Fallback only in unprivileged tests on kernels without user namespaces
    try:
        for name, src_path in sources:
            dst = os.path.join(src_root, name)
            if os.path.exists(dst):
                shutil.rmtree(dst, ignore_errors=True)
            shutil.copytree(src_path, dst, symlinks=True)
        yield src_root, [name for name, _ in sources]
    finally:
        shutil.rmtree(src_root, ignore_errors=True)


def _pack_state_path(ctx):
    return os.path.join(offsite_dir(ctx), "pack-state.json")


def read_pack_state(ctx):
    path = _pack_state_path(ctx)
    try:
        with open(path, encoding="utf-8") as f:
            v = json.load(f)
        return v if isinstance(v, dict) else {}
    except (OSError, ValueError):
        return {}


def write_pack_state(ctx, **changes):
    st = read_pack_state(ctx)
    st.update(changes)
    write_atomic(_pack_state_path(ctx), json.dumps(st, indent=2) + "\n", mode=0o644)
    return st


def _emit_progress(obj):
    _print_json(obj)


def _ready_offsite_repo(ctx, repo_dir, key_path):
    """Clear stale restic locks and repair the index if a previous backup was cut."""
    _run_restic(ctx, repo_dir, key_path, ["unlock", "--no-cache"], timeout=60)
    if read_pack_state(ctx).get("unindexed"):
        _emit_progress({"progress": True, "phase": "repair"})
        rc, out, err = _run_restic(ctx, repo_dir, key_path, ["repair", "index", "--no-cache"], timeout=None)
        if rc != 0:
            raise Failure("restic", "restic repair index failed (%d): %s" % (rc, (err or out).strip()[:200]))
        write_pack_state(ctx, unindexed=False, interrupted=False, unprunedRemovals=True)
        ctx.log_line("offsite repaired index after interrupted backup", backend="btrfs")


def _run_backup_streaming(ctx, repo_dir, key_path, args, cwd, settings):
    """Stream `restic backup --json` with no arbitrary timeout, periodic free-space checks, and live progress output."""
    global _active_child
    proc = subprocess.Popen(
        [ctx.restic, "-r", repo_dir] + list(args),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        cwd=cwd,
        env=_offsite_restic_env(ctx, key_path, {"RESTIC_PROGRESS_FPS": "1"}),
        start_new_session=True,
        preexec_fn=make_pdeathsig_preexec(),
    )
    _active_child = proc
    out_fd = proc.stdout.fileno()
    err_fd = proc.stderr.fileno()
    pipe_fd = _stdout_pipe_fd()
    poller = select.poll()
    poller.register(out_fd, select.POLLIN)
    poller.register(err_fd, select.POLLIN)
    if pipe_fd is not None:
        poller.register(pipe_fd, 0)
    open_fds = {out_fd, err_fd}
    out_buf = b""
    err_chunks = []
    summary = None
    last_free = time.monotonic()
    last_prog = 0.0
    space_err = None

    def handle_line(raw):
        nonlocal summary, last_prog
        try:
            obj = json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            return
        if not isinstance(obj, dict):
            return
        kind = obj.get("message_type")
        if kind == "status":
            now_m = time.monotonic()
            if now_m - last_prog >= 0.8:
                last_prog = now_m
                _emit_progress({
                    "progress": True,
                    "phase": "packing",
                    "percent": float(obj.get("percent_done") or 0.0),
                    "bytesDone": int(obj.get("bytes_done") or 0),
                    "totalBytes": int(obj.get("total_bytes") or 0),
                    "filesDone": int(obj.get("files_done") or 0),
                    "totalFiles": int(obj.get("total_files") or 0),
                })
        elif kind == "summary":
            summary = obj

    try:
        while open_fds:
            for fd, ev in poller.poll(1000):
                if fd == pipe_fd:
                    if ev & (select.POLLERR | select.POLLHUP | select.POLLNVAL):
                        stop_group(proc)
                        raise Interrupted("caller closed output pipe")
                    continue
                if ev & (select.POLLIN | select.POLLHUP | select.POLLERR):
                    chunk = os.read(fd, 65536)
                    if not chunk:
                        poller.unregister(fd)
                        open_fds.discard(fd)
                        continue
                    if fd == out_fd:
                        out_buf += chunk
                        parts = out_buf.split(b"\n")
                        out_buf = parts.pop()
                        for raw in parts:
                            if raw.strip():
                                handle_line(raw)
                    else:
                        if sum(len(c) for c in err_chunks) < 65536:
                            err_chunks.append(chunk)
            now_m = time.monotonic()
            if now_m - last_free >= 5.0:
                last_free = now_m
                free_now = free_bytes(ctx.p("/") or "/")
                if free_now < settings["minFreeGB"] * ctx.unit:
                    space_err = Failure(
                        "space",
                        "%s free; %d GB must stay free while staging Proton Drive packs" % (human(free_now), settings["minFreeGB"]),
                    )
                    break
        if out_buf.strip():
            handle_line(out_buf)
    except BaseException:
        stop_group(proc)
        raise
    finally:
        _active_child = None
        with contextlib.suppress(OSError):
            proc.stdout.close()
        with contextlib.suppress(OSError):
            proc.stderr.close()

    if space_err is not None:
        stop_group(proc)
        _run_restic(ctx, repo_dir, key_path, ["unlock", "--no-cache"], timeout=30, watch_pipe=False)
        raise space_err

    proc.wait()
    stderr_txt = b"".join(err_chunks).decode("utf-8", "replace").strip()
    if proc.returncode == 11:
        raise Failure("lock", "The off-site repository is locked by another restic process.")
    if proc.returncode not in (0, 3) or summary is None:
        raise Failure("restic", "restic backup failed (%d): %s" % (proc.returncode, stderr_txt[:200] or "no summary"))
    return summary


def _forget_policy_args(settings):
    """Build restic forget retention arguments from `offsite.keep` (`daily`, `weekly`, `monthly`)."""
    keep_cfg = (settings.get("offsite") or {}).get("keep") or {}
    daily = max(1, int(keep_cfg.get("daily", 7)))
    weekly = max(0, int(keep_cfg.get("weekly", 4)))
    monthly = max(0, int(keep_cfg.get("monthly", 6)))
    args = ["--keep-daily", str(daily)]
    if weekly > 0:
        args += ["--keep-weekly", str(weekly)]
    if monthly > 0:
        args += ["--keep-monthly", str(monthly)]
    return args


def _forget_removed_any(out_text):
    try:
        groups = json.loads(out_text or "[]")
    except ValueError:
        return False
    if not isinstance(groups, list):
        return False
    return any(isinstance(g, dict) and bool(g.get("remove")) for g in groups)


def cmd_offsite(ctx, args):
    need_root(ctx)
    sub = args.offsite_verb
    odir = offsite_dir(ctx)
    repo_dir = os.path.join(odir, "repo")
    st = read_pack_state(ctx)
    if sub == "status":
        print(json.dumps({
            "ok": True,
            "initialized": os.path.isfile(os.path.join(repo_dir, "config")),
            "repo": OFFSITE_REL + "/repo",
            "repoId": repo_id_of(repo_dir),
            "keyExists": key_exists(ctx),
            "keySaved": key_saved(ctx),
            "lastPack": st.get("lastPack", 0),
            "lastShort": st.get("lastShort", ""),
            "rootSnap": st.get("rootSnap", ""),
            "homeSnap": st.get("homeSnap", ""),
            "repoBytes": st.get("repoBytes", 0),
            "unindexed": bool(st.get("unindexed", False)),
            "interrupted": bool(st.get("interrupted", False)),
            "lastPrune": st.get("lastPrune", 0),
            "forgetError": st.get("forgetError", ""),
            "pruneError": st.get("pruneError", ""),
        }))
        return 0

    if sub != "pack":
        print(json.dumps({"ok": False, "error": "unknown offsite verb %r" % sub}))
        return 2

    settings, _ = ctx.settings()
    defaults = ctx.defaults()
    force = bool(getattr(args, "force", False))
    force_prune = bool(getattr(args, "prune", False))
    user = ctx.user()

    prev_term = signal.signal(signal.SIGTERM, _on_term)
    prev_int = signal.signal(signal.SIGINT, _on_term)
    repo_dir_ready = ""
    key_path_ready = ""
    try:
        with backend_btrfs.operation(ctx, "tidy", preemptible=True):
            try:
                free_now = free_bytes(ctx.p("/") or "/")
                if free_now < settings["minFreeGB"] * ctx.unit:
                    raise Failure("space", "%s free; %d GB must stay free before staging Proton Drive packs" % (human(free_now), settings["minFreeGB"]))

                odir, repo_dir, key_path, lock_path = ensure_offsite_repo(ctx, user)
                repo_dir_ready, key_path_ready = repo_dir, key_path
                cleanup_stale_root_snaps(ctx, odir)

                now_ts = int(time.time())
                newest_root = _newest_snapper_root(ctx)
                newest_root_snum = newest_root[0]
                st = read_pack_state(ctx)

                if (
                    not force and not force_prune
                    and not st.get("unindexed")
                    and not st.get("forgetError")
                    and not st.get("pruneError")
                    and st.get("lastShort")
                    and now_ts - int(st.get("lastPack", 0)) < RECENT_SNAP_SECONDS
                    and st.get("rootSnap") == newest_root_snum
                ):
                    _print_json({
                        "ok": True,
                        "skipped": True,
                        "reason": "recent",
                        "short": st["lastShort"],
                        "repoId": repo_id_of(repo_dir),
                        "rootSnap": newest_root_snum,
                        "homeSnap": st.get("homeSnap", ""),
                        "repoBytes": st.get("repoBytes", 0),
                    })
                    return 0

                _ready_offsite_repo(ctx, repo_dir, key_path)
                home_snum, home_src = _select_frozen_home(ctx, user, now_ts)

                with _frozen_root_source(ctx, odir, now_ts, newest_root) as (root_snum, root_snap_dir):
                    etc_src = os.path.join(root_snap_dir, "etc")
                    bp_dir = os.path.join(odir, "blueprint")
                    # Build/update persistent blueprint BEFORE entering private mount namespace so mountinfo reflects host mounts.
                    _write_blueprint(ctx, bp_dir, root_snap_dir)

                    excl_dir = ctx.p("/run/lares") if os.path.isdir(ctx.p("/run/lares")) else None
                    excl_fd, excl_file = tempfile.mkstemp(prefix="offsite-excl.", dir=excl_dir)
                    os.close(excl_fd)
                    try:
                        with _staged_sources(ctx, home_src, etc_src, bp_dir) as (src_root, backup_names):
                            excl_lines = compute_home_excludes(os.path.join(src_root, "home"), settings, defaults)
                            with open(excl_file, "w", encoding="utf-8") as ef:
                                for pat in excl_lines:
                                    ef.write(pat + "\n")

                            host = os.environ.get("LARES_OFFSITE_HOST") or socket.gethostname() or "lares"
                            cmd_bk = [
                                "backup",
                                "--no-cache", "--pack-size", "64", "--one-file-system",
                                "--skip-if-unchanged", "--json",
                                "--tag", "lares", "--tag", "btrfs-offsite",
                                "--host", host, "--group-by", "host",
                                "--exclude-file", excl_file,
                            ] + backup_names

                            # Mark unindexed BEFORE starting backup so any crash/preemption triggers `repair index` next run.
                            write_pack_state(ctx, unindexed=True, interrupted=False)
                            summary = _run_backup_streaming(ctx, repo_dir, key_path, cmd_bk, cwd=src_root, settings=settings)
                    finally:
                        with contextlib.suppress(OSError):
                            os.unlink(excl_file)

                snap_short = str(summary.get("snapshot_id") or "")[:8]
                unchanged = not snap_short
                cur_st = read_pack_state(ctx)
                final_short = snap_short or cur_st.get("lastShort", "")
                write_pack_state(ctx, unindexed=False, interrupted=False)

                forget_err = cur_st.get("forgetError", "")
                prune_err = cur_st.get("pruneError", "")
                last_prune = int(cur_st.get("lastPrune") or 0)
                unpruned = bool(cur_st.get("unprunedRemovals", False))
                did_prune = False
                now_after = int(time.time())
                if last_prune == 0:
                    last_prune = now_after

                should_forget = (not unchanged) or bool(forget_err) or force_prune or (unpruned and now_after - last_prune >= PRUNE_EVERY) or bool(prune_err)
                if should_forget and final_short:
                    with _exclusive_offsite_lock(lock_path):
                        _run_restic(ctx, repo_dir, key_path, ["unlock", "--no-cache"], timeout=60)
                        fg_args = ["forget", "--no-cache", "--json", "--tag", "lares", "--group-by", "host"] + _forget_policy_args(settings)
                        rc_fg, out_fg, err_fg = _run_restic(ctx, repo_dir, key_path, fg_args, timeout=1800)
                        if rc_fg != 0:
                            forget_err = (err_fg or out_fg).strip()[:200] or ("restic forget exited %d" % rc_fg)
                            ctx.log_line("offsite forget failed (%d): %s" % (rc_fg, forget_err), backend="btrfs")
                        else:
                            forget_err = ""
                            if _forget_removed_any(out_fg):
                                unpruned = True

                        due_prune = force_prune or bool(prune_err) or (unpruned and (now_after - last_prune >= PRUNE_EVERY))
                        if due_prune:
                            _emit_progress({"progress": True, "phase": "prune"})
                            rc_pr, out_pr, err_pr = _run_restic(
                                ctx, repo_dir, key_path,
                                ["prune", "--no-cache", "--max-unused", PRUNE_MAX_UNUSED],
                                timeout=None,
                            )
                            if rc_pr != 0:
                                prune_err = (err_pr or out_pr).strip()[:200] or ("restic prune exited %d" % rc_pr)
                                ctx.log_line("offsite prune failed (%d): %s" % (rc_pr, prune_err), backend="btrfs")
                            else:
                                prune_err = ""
                                last_prune = int(time.time())
                                unpruned = False
                                did_prune = True
                                ctx.log_line("offsite pruned unused packs (max-unused %s)" % PRUNE_MAX_UNUSED, backend="btrfs")

                prev_bytes = int(cur_st.get("repoBytes") or 0)
                added_packed = int(summary.get("data_added_packed") or 0)
                if did_prune or prev_bytes <= 0:
                    repo_bytes = _restic_repo_bytes(ctx, repo_dir, key_path) or (prev_bytes + added_packed)
                else:
                    repo_bytes = prev_bytes + added_packed

                write_pack_state(
                    ctx,
                    lastPack=int(time.time()),
                    lastShort=final_short,
                    rootSnap=root_snum,
                    homeSnap=home_snum,
                    repoBytes=repo_bytes,
                    unindexed=False,
                    interrupted=False,
                    lastPrune=last_prune,
                    unprunedRemovals=unpruned,
                    forgetError=forget_err,
                    pruneError=prune_err,
                )
                if unchanged:
                    ctx.log_line("offsite unchanged (root #%s, home #%s, %s)" % (root_snum, home_snum or "live", human(repo_bytes)), backend="btrfs")
                else:
                    ctx.log_line("offsite packed %s (root #%s, home #%s, %s)" % (final_short or "ok", root_snum, home_snum or "live", human(repo_bytes)), backend="btrfs")
                ctx.touch_stamp()
                _print_json({
                    "ok": True,
                    "skipped": unchanged,
                    "reason": "unchanged" if unchanged else "",
                    "short": final_short,
                    "repoId": repo_id_of(repo_dir),
                    "rootSnap": root_snum,
                    "homeSnap": home_snum,
                    "repoBytes": repo_bytes,
                    "pruned": did_prune,
                    "forgetError": forget_err,
                    "pruneError": prune_err,
                    "filesNew": int(summary.get("files_new") or 0),
                    "filesChanged": int(summary.get("files_changed") or 0),
                    "filesUnmodified": int(summary.get("files_unmodified") or 0),
                })
                return 0
            except Interrupted:
                signal.signal(signal.SIGTERM, signal.SIG_IGN)
                signal.signal(signal.SIGINT, signal.SIG_IGN)
                if repo_dir_ready:
                    with contextlib.suppress(Exception):
                        write_pack_state(ctx, interrupted=True)
                raise
    except Interrupted as intr:
        # Preempted by a higher-priority snapshot job, SIGTERM, or closed caller pipe: oplock released and mounts/temp files cleaned.
        if repo_dir_ready and key_path_ready:
            with contextlib.suppress(Exception):
                _run_restic(ctx, repo_dir_ready, key_path_ready, ["unlock", "--no-cache"], timeout=15, watch_pipe=False)
        why_stop = str(intr) or "preempted"
        ctx.log_line("offsite pack stopped (%s; marked interrupted)" % why_stop, backend="btrfs")
        _print_json({"ok": False, "interrupted": True, "error": "Another snapshot job is running; off-site pack was paused."})
        return 4
    except Busy as b:
        _print_json({"ok": False, "error": str(b)})
        return 4
    except Failure as f:
        ctx.log_line("offsite pack failed (%s): %s" % (f.code, f.text), backend="btrfs")
        _print_json({"ok": False, "error": f.text})
        return 1
    finally:
        signal.signal(signal.SIGTERM, prev_term)
        signal.signal(signal.SIGINT, prev_int)


def cmd_offsite_key(ctx, args):
    need_root(ctx)
    user = ctx.user()
    try:
        odir, repo_dir, key_path, _ = ensure_offsite_repo(ctx, user)
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1
    return handle_offsite_key(
        ctx, odir, repo_dir, key_path, OFFSITE_REL + "/repo",
        confirm_saved=getattr(args, "confirm_saved", False),
        touch_stamp=True,
    )

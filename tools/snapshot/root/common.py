"""common.py: shared types, settings, lines, oplock and process helpers for lares-snapshot-root (docs/contracts/snapshots.md)."""
import contextlib
import ctypes
import datetime
import fcntl
import hashlib
import json
import os
import pwd
import re
import signal
import stat
import subprocess
import sys
import tarfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import snaprules  # noqa: E402

LIB_DIR = "/usr/local/lib/lares/snapshot"
STATE_DIR = "/.lares-snapshots"
RUN_DIR = "/run/lares"
BTRFS_LOG = "/var/log/lares-snapshot.log"
RESTIC = "/usr/bin/restic"
SNAPPER = "/usr/bin/snapper"
BTRFS_BIN = "/usr/bin/btrfs"
RSYNC_BIN = "/usr/bin/rsync"
SBCTL_BIN = "/usr/bin/sbctl"
UKIFY_BIN = "/usr/bin/ukify"
MOUNT_BIN = "/usr/bin/mount"
UMOUNT_BIN = "/usr/bin/umount"
RECORD_IN_SNAPSHOT = "/var/lib/lares/snapshot-record.json"
REASONS = ("update", "undo", "manual", "rescue", "rollback")
HOOK_CRASH = 70
FIRST_MINUTES = 60
WAIT_OTHER = 120      # seconds a create waits for a delete or another create
PRIME_TAG = "lares-prime"
SKIP_TOKEN_MAX_AGE = 2 * 3600
CHECK_EVERY = 30 * 86400
LOG_MAX = 1 << 20
GB = 1000 ** 3


class Failure(Exception):
    """A snapshot that did not happen: `code` is one of the contract's failed codes."""

    def __init__(self, code, text):
        super().__init__(text)
        self.code, self.text = code, text


class Skip(Exception):
    def __init__(self, code, text):
        super().__init__(text)
        self.code, self.text = code, text


class Busy(Exception):
    pass


class Interrupted(Exception):
    """A tidy told to stop: the hook of a new update wants the repository."""


def human(n):
    for unit, size in (("GB", GB), ("MB", 1000 ** 2), ("KB", 1000)):
        if n >= size:
            return "%.1f %s" % (n / size, unit)
    return "%d bytes" % n


def packages(n):
    return "1 package" if n == 1 else "%d packages" % n


def write_atomic(path, data, mode):
    if isinstance(data, str):
        data = data.encode("utf-8")
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, mode)
    try:
        os.write(fd, data)
        os.fchmod(fd, mode)
    finally:
        os.close(fd)
    os.replace(tmp, path)


def free_bytes(path):
    st = os.statvfs(path)
    return st.f_bavail * st.f_frsize


def unix_of(iso):
    try:
        return int(datetime.datetime.fromisoformat(iso).timestamp())
    except (ValueError, TypeError):
        return int(time.time())


def pid_alive(pid):
    try:
        with open("/proc/%d/stat" % pid, encoding="utf-8", errors="replace") as f:
            return f.read().rsplit(")", 1)[1].split()[0] != "Z"
    except (OSError, IndexError, TypeError):
        return False


def stop_group(proc, wait=10):
    """TERM to a child's whole process group, wait up to `wait` seconds, then KILL."""
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=wait)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(proc.pid, signal.SIGKILL)
        with contextlib.suppress(OSError):
            proc.wait()
    except (ProcessLookupError, PermissionError):
        with contextlib.suppress(OSError):
            proc.wait()


def make_pdeathsig_preexec(parent_pid=None, sig=signal.SIGTERM):
    """Return a preexec_fn setting PR_SET_PDEATHSIG(sig) so even SIGKILL of parent cannot orphan the child."""
    ppid = os.getpid() if parent_pid is None else parent_pid
    libc = ctypes.CDLL(None, use_errno=True)
    pr_set_pdeathsig = 1

    def _preexec():
        libc.prctl(pr_set_pdeathsig, int(sig), 0, 0, 0)
        if os.getppid() != ppid:
            os.kill(os.getpid(), sig)

    return _preexec


def repo_id_of(repo_dir):
    """Eight hex digits of SHA-256 of `<repo_dir>/config`, or '' when absent."""
    try:
        with open(os.path.join(repo_dir, "config"), "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()[:8]
    except OSError:
        return ""


def key_saved(state_dir):
    return os.path.isfile(os.path.join(state_dir, "key.saved"))


def handle_offsite_key(ctx, state_dir, repo_dir, key_path, repo_label, confirm_saved=False, touch_stamp=False):
    """Shared implementation for `lares-snapshot-root offsite-key [--confirm-saved]` across backends."""
    saved_path = os.path.join(state_dir, "key.saved")
    rid = repo_id_of(repo_dir)
    if confirm_saved:
        write_atomic(saved_path, json.dumps({"savedAt": int(time.time()), "repoId": rid}) + "\n", mode=0o644)
        if touch_stamp:
            ctx.touch_stamp()
        print(json.dumps({"ok": True, "saved": True, "repoId": rid}))
        return 0
    with open(key_path, encoding="utf-8") as kf:
        secret = kf.read().strip()
    print(json.dumps({
        "ok": True,
        "key": secret,
        "saved": os.path.isfile(saved_path),
        "repoId": rid,
        "repo": repo_label,
    }))
    return 0


def parse_mountinfo(text):
    """Parse /proc/self/mountinfo lines into dicts."""
    mounts = []
    for raw in text.splitlines():
        if " - " not in raw:
            continue
        left, right = raw.split(" - ", 1)
        lf = left.split()
        rf = right.split()
        if len(lf) < 5 or len(rf) < 3:
            continue
        mounts.append({
            "devno": lf[2],
            "root": lf[3],
            "target": lf[4],
            "vfsOpts": lf[5],
            "fstype": rf[0],
            "source": rf[1],
            "superOpts": rf[2],
        })
    return mounts


class Ctx:
    def __init__(self, root="", restic=None, backend_override=None, snapper=None, btrfs=None, rsync=None, sbctl=None, ukify=None, mount_top=None):
        self.root = root.rstrip("/")
        self.test = bool(root or restic or backend_override or snapper or btrfs or rsync or sbctl or ukify or mount_top)
        self.restic = restic or RESTIC
        self.snapper = snapper or SNAPPER
        self.btrfs = btrfs or BTRFS_BIN
        self.rsync = rsync or RSYNC_BIN
        self.sbctl = sbctl or SBCTL_BIN
        self.ukify = ukify or UKIFY_BIN
        self.mount_top = mount_top
        self._backend_override = backend_override
        # a test can make the guards' "GB" a megabyte (the config's lowest value is 1); a root run has no such switch
        self.unit = int(os.environ.get("LARES_SNAPSHOT_TEST_UNIT", GB)) if self.test else GB
        self.lib = self.root + LIB_DIR
        self.state = self.root + STATE_DIR
        self.repo = self.state + "/repo"
        self.key = self.state + "/key"
        self.lock = self.state + "/lock"
        self.oplock = self.state + "/oplock"
        self.records = self.state + "/records"
        self.index = self.state + "/index.tsv"
        self.statefile = self.state + "/state.json"
        self.log = self.state + "/log"
        # btrfs runtime paths (never inside @'s snapshot metadata)
        self.rundir = self.root + RUN_DIR
        self.btrfs_oplock = self.rundir + "/snapshot.oplock"
        self.btrfs_busy = self.rundir + "/snapshot.busy"
        self.stamp = self.rundir + "/snapshot.stamp"
        self.btrfs_log = self.root + BTRFS_LOG
        self._defaults = None

    def p(self, path):
        return self.root + path

    def is_root(self):
        return os.geteuid() == 0 or self.test

    def env(self):
        """Nothing from the caller's environment reaches restic."""
        return {"PATH": "/usr/bin:/bin", "HOME": self.state, "LC_ALL": "C", "RESTIC_PASSWORD_FILE": self.key}

    def btrfs_env(self):
        """Clean environment for snapper/btrfs/rsync/sbctl/ukify."""
        e = {"PATH": "/usr/bin:/bin", "HOME": self.p("/root"), "LC_ALL": "C"}
        if self.test:
            e["LARES_FAKE_ROOT"] = self.root
            if self.mount_top:
                e["LARES_FAKE_TOP"] = self.mount_top
            for k in ("SNAPSHOT_ROLLBACK_FAIL_AFTER", "SNAPSHOT_ROLLBACK_KILL_AFTER"):
                if k in os.environ:
                    e[k] = os.environ[k]
        return e

    def user(self):
        try:
            with open(self.lib + "/user", encoding="utf-8") as f:
                return pwd.getpwnam(f.read().strip())
        except (OSError, KeyError):
            if self.test:
                return pwd.getpwuid(os.getuid())
            raise Failure("internal", "the user's name is missing from %s/user" % LIB_DIR)

    def defaults(self):
        if self._defaults is None:
            self._defaults = snaprules.load_defaults(os.path.join(HERE, "defaults.json"))
        return self._defaults

    def mounts(self):
        mi = self.p("/proc/self/mountinfo") if self.test else "/proc/self/mountinfo"
        try:
            with open(mi, encoding="utf-8", errors="replace") as f:
                return parse_mountinfo(f.read())
        except OSError:
            return []

    def root_fstype(self):
        if self.test and os.environ.get("LARES_SNAPSHOT_TEST_FSTYPE"):
            return os.environ["LARES_SNAPSHOT_TEST_FSTYPE"]
        for m in self.mounts():
            if m["target"] == "/":
                return m["fstype"]
        if self.test:
            ft_file = self.p("/.fstype")
            if os.path.isfile(ft_file):
                try:
                    return open(ft_file, encoding="utf-8").read().strip() or "ext4"
                except OSError:
                    pass
            return "ext4"
        try:
            r = subprocess.run(["stat", "-f", "-c", "%T", "/"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=5)
            if r.returncode == 0 and r.stdout.strip():
                return r.stdout.strip()
        except (OSError, subprocess.TimeoutExpired):
            pass
        return "unknown"

    def _raw_config(self):
        u = self.user()
        home = self.root + u.pw_dir
        cands = snaprules.jsonc.candidates(home + "/.config/quickshell/config/snapshots.jsonc")
        return snaprules.read_config(cands, u.pw_uid)

    def detect_backend(self, configured="auto"):
        """(backend, why) where backend is 'btrfs' or 'restic'."""
        choice = self._backend_override or configured or "auto"
        fstype = self.root_fstype()
        has_snapper_cfg = os.path.isfile(self.p("/etc/snapper/configs/root"))
        if choice == "btrfs":
            return "btrfs", "config: btrfs"
        if choice == "restic":
            return "restic", "config: restic"
        if fstype == "btrfs":
            if has_snapper_cfg:
                return "btrfs", "auto: / is btrfs with snapper config root"
            if os.path.isfile(self.repo + "/config"):
                return "restic", "auto: / is btrfs without snapper config root, restic repository exists"
            return "btrfs", "auto: / is btrfs"
        return "restic", "auto: / is %s" % fstype

    def backend(self):
        try:
            raw, _ = self._raw_config()
            s, _ = snaprules.settings_from(raw, self.defaults())
            cfg = s.get("backend", "auto")
        except Failure:
            cfg = "auto"
        return self.detect_backend(cfg)[0]

    def settings_and_why(self):
        raw, problems = self._raw_config()
        s, more = snaprules.settings_from(raw, self.defaults())
        resolved, why = self.detect_backend(s.get("backend", "auto"))
        extra = snaprules.backend_problems(raw, resolved)
        s["backend"] = resolved
        return s, problems + more + extra, why

    def settings(self):
        """(settings in force, problems): defaults.json, then the user's file as data."""
        s, probs, _ = self.settings_and_why()
        return s, probs

    def active_log(self, backend=None):
        b = backend or self._cached_or_guess_backend()
        return self.btrfs_log if b == "btrfs" else self.log

    def _cached_or_guess_backend(self):
        if self._backend_override in ("btrfs", "restic"):
            return self._backend_override
        return "btrfs" if self.root_fstype() == "btrfs" and not os.path.isfile(self.repo + "/config") else "restic"

    def log_line(self, text, backend=None):
        target = self.active_log(backend)
        try:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "a", encoding="utf-8") as f:
                f.write("%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), text))
        except OSError:
            pass

    def trim_log(self, backend=None):
        target = self.active_log(backend)
        try:
            if os.path.getsize(target) > LOG_MAX:
                with open(target, "rb") as f:
                    f.seek(-LOG_MAX // 4, os.SEEK_END)
                    f.readline()
                    tail = f.read()
                write_atomic(target, tail, 0o644)
        except OSError:
            pass

    def touch_stamp(self):
        try:
            os.makedirs(self.rundir, mode=0o755, exist_ok=True)
            write_atomic(self.stamp, "%d\n" % time.time_ns(), 0o644)
        except OSError:
            pass


# ---- the hook's lines (section 7) -------------------------------------------------------------------------------------------------

class Lines:
    """At most 25 lines a run, the last one always room; progress rises only, in steps of 5, one a second at most."""

    def __init__(self, out=None, limit=25, clock=time.monotonic):
        self.out, self.limit, self.clock = out or sys.stdout, limit, clock
        self.count = 0
        self.pct = 0
        self.last_at = None

    def emit(self, kind, text="", final=False):
        if self.count >= self.limit - (0 if final else 1):
            return
        line = "lares-snapshot: %s %s" % (kind, " ".join(str(text).split()))
        self.out.write(line.rstrip() + "\n")
        self.out.flush()
        self.count += 1

    def progress(self, pct):
        step = int(min(95, pct)) // 5 * 5
        now = self.clock()
        if step <= self.pct or (self.last_at is not None and now - self.last_at < 1.0):
            return
        self.pct, self.last_at = step, now
        self.emit("progress", step)


def with_undone(recs):
    """An undo's or rollback's record knows the snapshot it targeted by its note (the short); the title wants that snapshot's date."""
    times = {r["short"]: r["time"] for r in recs}
    return [dict(r, undoneTime=times.get(r.get("note"), 0)) if r["reason"] in ("undo", "rollback") else r for r in recs]


def read_targets():
    return sorted({n.strip() for n in sys.stdin if n.strip()})[:20000]


def skip_token(ctx, user):
    path = ctx.p("/run/user/%d/lares/snapshot-skip" % user.pw_uid)
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except OSError:
        return False
    try:
        st = os.fstat(fd)
        return stat.S_ISREG(st.st_mode) and st.st_uid == user.pw_uid and time.time() - st.st_mtime <= SKIP_TOKEN_MAX_AGE
    finally:
        os.close(fd)


def is_remove_transaction(pid, proc="/proc"):
    """True when the package-manager ancestor running this hook was invoked for removal (-R / --remove, without -S / -U)."""
    seen = set()
    while pid > 1 and pid not in seen and len(seen) < 64:
        seen.add(pid)
        try:
            comm, ppid, _ = snaprules._stat_fields(proc, pid)
        except (OSError, ValueError, IndexError):
            break
        if comm in snaprules.RUN_PROGRAMS:
            argv = [a for a in snaprules._cmdline(proc, pid)[1:] if a]
            has_remove = any(a == "--remove" or (a.startswith("-") and not a.startswith("--") and "R" in a[1:]) for a in argv)
            has_install = any(a in ("--sync", "--upgrade") or (a.startswith("-") and not a.startswith("--") and ("S" in a[1:] or "U" in a[1:])) for a in argv)
            if has_remove and not has_install:
                return True
            if has_install:
                return False
        pid = ppid
    return False


def pacman_transaction_running(ctx):
    """True when /var/lib/pacman/db.lck exists or a package-manager transaction (-S non-query, -U, -R) runs in /proc."""
    if os.path.exists(ctx.p("/var/lib/pacman/db.lck")):
        return True
    proc = ctx.p("/proc")
    try:
        entries = os.listdir(proc)
    except OSError:
        return False
    for e in entries:
        if not e.isdigit():
            continue
        pid = int(e)
        if pid == os.getpid():
            continue
        try:
            comm, _, _ = snaprules._stat_fields(proc, pid)
        except (OSError, ValueError, IndexError):
            continue
        if comm not in ("pacman", "yay", "paru", "pikaur", "aura", "pamac"):
            continue
        argv = [a for a in snaprules._cmdline(proc, pid)[1:] if a]
        if "--dbpath" in argv or any(a.startswith("--dbpath=") for a in argv):
            continue
        for a in argv:
            if a in ("--upgrade", "--remove"):
                return True
            if a == "--sync" and not any(q in argv for q in ("--search", "--info", "--list", "--groups", "--print")):
                return True
            if a.startswith("-") and not a.startswith("--"):
                flags = a[1:]
                if "U" in flags or "R" in flags:
                    return True
                if "S" in flags and not any(q in flags for q in ("s", "i", "l", "g", "p")):
                    return True
    return False


def transaction_need(ctx, names):
    """What the transaction itself will write on the disk: the packages' downloads plus what they grow by. 0 when it cannot be told."""
    wanted = set(names)
    total = 0
    try:
        old = {}
        for d in os.listdir(ctx.p("/var/lib/pacman/local")):
            n = d.rsplit("-", 2)[0]
            if n in wanted:
                with open(os.path.join(ctx.p("/var/lib/pacman/local"), d, "desc"), encoding="utf-8", errors="replace") as f:
                    m = re.search(r"%SIZE%\n(\d+)", f.read())
                old[n] = int(m.group(1)) if m else 0
        sync = ctx.p("/var/lib/pacman/sync")
        for db in os.listdir(sync):
            if not db.endswith(".db"):
                continue
            with tarfile.open(os.path.join(sync, db)) as tf:
                for m in tf:
                    if not m.name.endswith("/desc"):
                        continue
                    text = tf.extractfile(m).read().decode("utf-8", "replace")
                    name = re.search(r"%NAME%\n(.+)", text)
                    if name and name.group(1) in wanted:
                        c = re.search(r"%CSIZE%\n(\d+)", text)
                        i = re.search(r"%ISIZE%\n(\d+)", text)
                        total += (int(c.group(1)) if c else 0) + max(0, (int(i.group(1)) if i else 0) - old.get(name.group(1), 0))
    except (OSError, tarfile.TarError, ValueError):
        return 0
    return total


def wait_for_lock(fd, seconds, on_wait=None):
    deadline = time.monotonic() + seconds
    said = False
    while time.monotonic() < deadline:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return True
        except BlockingIOError:
            if on_wait and not said:
                said = True
                on_wait()
            time.sleep(0.2)
    return False


def spawn_tidy(ctx, tool_path=None):
    """Tidy runs as a unit of its own, never as a child of pacman's hook."""
    exe = ctx.p("/usr/bin/systemd-run")
    if not os.access(exe, os.X_OK):
        return
    cmd = [exe, "--no-block", "--quiet", "--collect", "--unit=lares-snapshot-tidy",
           "-p", "CPUSchedulingPolicy=idle", "-p", "IOSchedulingClass=idle", ctx.p("/usr/bin/python3"), "-I",
           tool_path or os.path.join(HERE, "lares-snapshot-root")]
    if ctx.test:
        if ctx.root:
            cmd += ["--root", ctx.root]
        if ctx.restic != RESTIC:
            cmd += ["--restic", ctx.restic]
        if ctx._backend_override:
            cmd += ["--backend", ctx._backend_override]
        if ctx.snapper != SNAPPER:
            cmd += ["--snapper", ctx.snapper]
        if ctx.btrfs != BTRFS_BIN:
            cmd += ["--btrfs", ctx.btrfs]
        if ctx.mount_top:
            cmd += ["--mount-top", ctx.mount_top]
    env = ctx.btrfs_env() if ctx._cached_or_guess_backend() == "btrfs" else ctx.env()
    subprocess.run(cmd + ["tidy"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env, timeout=30)


def need_root(ctx):
    if not ctx.is_root():
        print("this verb needs root", file=sys.stderr)
        raise SystemExit(5)

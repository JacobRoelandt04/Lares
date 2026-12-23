"""backend_btrfs.py: the btrfs snapshot backend via snapper as root (docs/contracts/snapshots.md)."""
import contextlib
import datetime
import difflib
import fcntl
import glob
import hashlib
import json
import os
import re
import signal
import stat
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import common  # noqa: E402
import snaprules  # noqa: E402
from common import (  # noqa: E402
    Busy,
    Failure,
    Interrupted,
    Lines,
    Skip,
    free_bytes,
    human,
    key_saved,
    need_root,
    packages,
    pid_alive,
    read_targets,
    skip_token,
    spawn_tidy,
    transaction_need,
    wait_for_lock,
    with_undone,
    write_atomic,
)

LARES_REASONS = ("update", "undo", "manual", "rollback")
SUBVOL_LINE_RE = re.compile(r"^ID\s+(\d+)\s+gen\s+\d+\s+top level\s+(\d+)\s+path\s+(.+?)\s*$")
PREV_NAME_RE = re.compile(r"^@lares-previous-(\d{8}-\d{6})(?:-([0-9]+))?$")


def _clean_ascii(text, limit=snaprules.TITLE_MAX):
    s = " ".join(str(text or "").split())
    return s.encode("ascii", "replace").decode("ascii")[:limit]


def _clean_ud(val, limit=120):
    """Snapper userdata separates pairs by ',' and keys/values by '=': scrub both."""
    s = " ".join(str(val or "").split())
    s = s.replace(",", ";").replace("=", ":")
    return s.encode("ascii", "replace").decode("ascii")[:limit]


def format_userdata(mapping):
    return ",".join("%s=%s" % (k, _clean_ud(v, 200)) for k, v in mapping.items() if k)


def parse_snapper_utc(text):
    s = (text or "").strip()
    if not s:
        return int(time.time())
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            dt = datetime.datetime.strptime(s[:19], fmt).replace(tzinfo=datetime.timezone.utc)
            return int(dt.timestamp())
        except ValueError:
            pass
    return int(time.time())


def parse_prev_name(name):
    """Parse '@lares-previous-YYYYMMDD-HHMMSS[-<to>]' -> (since_unix, to_short)."""
    m = PREV_NAME_RE.match(name)
    if not m:
        return 0, ""
    stamp, to_short = m.group(1), m.group(2) or ""
    try:
        dt = datetime.datetime.strptime(stamp, "%Y%m%d-%H%M%S").replace(tzinfo=datetime.timezone.utc)
        return int(dt.timestamp()), to_short
    except ValueError:
        return 0, to_short


def installed_fast(root_dir):
    return snaprules.installed(root_dir)


# ---- runtime busy / oplock in /run/lares (never inside @) ------------------------------------------------------------------------

def read_busy(ctx):
    try:
        with open(ctx.btrfs_busy, encoding="utf-8") as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def busy_now(ctx):
    b = read_busy(ctx)
    return b.get("busy", "") if b.get("busy") and pid_alive(b.get("pid", 0)) else ""


def _preempt_tidy(ctx, fd, wait=30):
    b = read_busy(ctx)
    if not (b.get("preemptible") and busy_now(ctx)):
        return False
    with contextlib.suppress(OSError):
        os.kill(b["pid"], signal.SIGTERM)
    return wait_for_lock(fd, wait)


@contextlib.contextmanager
def operation(ctx, name, preempt=False, preemptible=False, on_wait=None):
    """Exclusive job lock on /run/lares/snapshot.oplock (root 0600)."""
    os.makedirs(ctx.rundir, mode=0o755, exist_ok=True)
    fd = os.open(ctx.btrfs_oplock, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if not (preempt and (_preempt_tidy(ctx, fd) or wait_for_lock(fd, common.WAIT_OTHER, on_wait))):
                raise Busy("Another snapshot job (%s) is running." % (busy_now(ctx) or "unknown"))
        write_atomic(ctx.btrfs_busy, json.dumps({"busy": name, "pid": os.getpid(), "preemptible": preemptible}), 0o644)
        try:
            yield
        finally:
            write_atomic(ctx.btrfs_busy, json.dumps({"busy": "", "pid": 0, "preemptible": False}), 0o644)
    finally:
        os.close(fd)


# ---- snapper & btrfs calls -------------------------------------------------------------------------------------------------------

def snapper_version(ctx):
    if not os.access(ctx.snapper, os.X_OK):
        return ""
    try:
        r = subprocess.run([ctx.snapper, "--version"], stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=15)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    m = re.match(r"snapper (\S+)", r.stdout or "")
    return m.group(1) if r.returncode == 0 and m else ""


def snapper_call(ctx, args, jsonout=True, timeout=120):
    """Run `/usr/bin/snapper --no-dbus --utc [--jsonout] -c root ...` with a clean environment.

    `--no-dbus` avoids waking `snapperd` on every popup read and avoids `snapperd`'s `BACKGROUND_COMPARISON` thread holding
    `"Snapshot is in use."` on an intermediate `post` snapshot when a multi-transaction `yay` run replaces its `post` snapshot.
    """
    if not os.access(ctx.snapper, os.X_OK):
        raise Failure("snapper", "snapper (%s) is not installed" % ctx.snapper)
    cmd = [ctx.snapper, "--no-dbus", "--utc"] + (["--jsonout"] if jsonout else []) + ["-c", "root"] + list(args)
    last_rc, last_out, last_err = 1, "", ""
    for attempt in range(12):
        try:
            r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=timeout)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise Failure("snapper", "snapper %s failed: %s" % (args[0] if args else "", e))
        last_rc, last_out, last_err = r.returncode, r.stdout or "", r.stderr or ""
        if last_rc == 0:
            return last_rc, last_out, last_err
        low = last_err.lower()
        if ("in use" in low or "locked" in low) and attempt < 11:
            time.sleep(0.3)
            continue
        break
    if last_err.strip():
        ctx.log_line("snapper %s (rc %d): %s" % (" ".join(args), last_rc, last_err.strip()[:200]), backend="btrfs")
    return last_rc, last_out, last_err


def snapper_list_raw(ctx):
    rc, out, err = snapper_call(ctx, ["list"], jsonout=True)
    if rc != 0:
        raise Failure("snapper", "snapper list failed: %s" % (err.strip()[:160] or "status %d" % rc))
    try:
        data = json.loads(out or "{}")
    except ValueError as e:
        raise Failure("snapper", "snapper list returned invalid JSON: %s" % e)
    rows = data.get("root") if isinstance(data, dict) else None
    if not isinstance(rows, list):
        raise Failure("snapper", "snapper list had no 'root' array")
    return rows


def btrfs_rootid(ctx, path):
    target = ctx.p(path) or "/"
    try:
        r = subprocess.run([ctx.btrfs, "inspect-internal", "rootid", target], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=15)
    except (OSError, subprocess.TimeoutExpired):
        return None
    s = (r.stdout or "").strip()
    return int(s) if r.returncode == 0 and s.isdigit() else None


def btrfs_top_subvolumes(ctx):
    """List top-level (parent/top level 5) subvolumes as [(id, path), ...]."""
    target = ctx.p("/") or "/"
    try:
        r = subprocess.run([ctx.btrfs, "subvolume", "list", target], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, env=ctx.btrfs_env(), timeout=20)
    except (OSError, subprocess.TimeoutExpired):
        return None
    if r.returncode != 0:
        return None
    out = []
    for line in (r.stdout or "").splitlines():
        m = SUBVOL_LINE_RE.match(line)
        if m and int(m.group(2)) == 5:
            out.append((int(m.group(1)), m.group(3)))
    return out


def layout_state(ctx):
    """Inspect root fstype, snapper config, flat @ layout, excluded sibling subvolumes, and pending rollback state."""
    fstype = ctx.root_fstype()
    has_cfg = os.path.isfile(ctx.p("/etc/snapper/configs/root"))
    mounts = ctx.mounts()
    root_mnt = next((m for m in mounts if m["target"] == "/"), None)
    device = root_mnt["source"] if root_mnt else ""
    devno = root_mnt["devno"] if root_mnt else ""

    excluded = []
    seen_ex = set()
    preferred_order = {"@home": 0, "@var_log": 1, "@pkg": 2, "@ollama": 3, "@swap": 4}
    for m in mounts:
        if m["fstype"] != "btrfs":
            continue
        if devno and m["devno"] != devno:
            continue
        sub = m["root"].lstrip("/")
        if not sub or sub in ("@", "@snapshots", "@home_snapshots", "@lares_offsite") or sub.startswith("@lares-previous-") or "/" in sub:
            continue
        if sub not in seen_ex:
            seen_ex.add(sub)
            excluded.append(sub)
    excluded.sort(key=lambda s: (preferred_order.get(s, 99), s))

    base = {
        "ok": False,
        "reason": "",
        "fstype": fstype,
        "hasConfig": has_cfg,
        "device": device,
        "excludedSubvolumes": excluded,
        "runningId": None,
        "atId": None,
        "missingAt": False,
        "previousList": [],
        "rollback": {"pending": False, "runningOnRollback": False, "to": "", "since": 0, "previous": ""},
    }
    if fstype != "btrfs":
        base["reason"] = 'backend is "btrfs", but / is %s (not btrfs)' % fstype
        return base
    if not has_cfg:
        base["reason"] = "snapper config 'root' (/etc/snapper/configs/root) is missing"
        return base
    if not os.access(ctx.snapper, os.X_OK):
        base["reason"] = "snapper (%s) is not installed" % ctx.snapper
        return base
    if not os.access(ctx.btrfs, os.X_OK):
        base["reason"] = "btrfs-progs (%s) is not installed" % ctx.btrfs
        return base

    running_id = btrfs_rootid(ctx, "/")
    top_subs = btrfs_top_subvolumes(ctx)
    if running_id is None or top_subs is None:
        base["reason"] = "could not inspect btrfs subvolumes of /"
        return base

    at_id = next((sid for sid, p in top_subs if p == "@"), None)
    prev_list = []
    for sid, p in top_subs:
        if p.startswith("@lares-previous-"):
            since_ts, to_short = parse_prev_name(p)
            prev_list.append({"id": sid, "name": p, "since": since_ts, "to": to_short})
    prev_list.sort(key=lambda x: (x["since"], x["name"]), reverse=True)

    base["runningId"] = running_id
    base["atId"] = at_id
    base["previousList"] = prev_list

    running_prev = next((p for p in prev_list if p["id"] == running_id), None)
    if at_id is not None and running_id == at_id:
        if root_mnt and root_mnt["root"] not in ("/@", "/"):
            if not root_mnt["root"].startswith("/@"):
                base["reason"] = "root (/) is mounted from %s, not subvolume /@" % root_mnt["root"]
                return base
        base["ok"] = True
        if prev_list:
            latest_prev = prev_list[0]
            base["rollback"] = {
                "pending": False,
                "runningOnRollback": True,
                "to": latest_prev["to"],
                "since": latest_prev["since"],
                "previous": latest_prev["name"],
            }
        return base

    if running_prev is not None:
        base["ok"] = True
        base["missingAt"] = at_id is None
        base["rollback"] = {
            "pending": True,
            "runningOnRollback": False,
            "to": running_prev["to"],
            "since": running_prev["since"],
            "previous": running_prev["name"],
        }
        if at_id is None:
            base["reason"] = "@ missing: run `lares snapshot rollback --cancel`"
        return base

    base["reason"] = "root (/) is not mounted from subvolume @"
    return base


# ---- records from snapper + pacman DBs -------------------------------------------------------------------------------------------

def _run_process_alive(proc_dir, run_str):
    """True when `run_str` ('<pid>:<starttime>') still matches a live process in `proc_dir`, False when gone, None when `proc_dir` has no /proc."""
    if not run_str or ":" not in run_str:
        return None
    pid_s, start_s = run_str.split(":", 1)
    if not (pid_s.isdigit() and start_s.isdigit()):
        return None
    try:
        entries = os.listdir(proc_dir)
    except OSError:
        return None
    if not any(e == "self" or e.isdigit() for e in entries):
        return None
    try:
        with open(os.path.join(proc_dir, pid_s, "stat"), encoding="utf-8", errors="replace") as sf:
            raw = sf.read()
        right = raw.rindex(")")
        fields = raw[right + 2:].split()
        return len(fields) >= 20 and fields[19] == start_s
    except (OSError, ValueError):
        return False


def _is_open_pre_interrupted(ctx, run_str, snap_time, now=None):
    """Deterministic check for an unpaired pre snapshot whose update run crashed or lost power."""
    if os.path.exists(ctx.p("/var/lib/pacman/db.lck")):
        return False
    alive = _run_process_alive(ctx.p("/proc"), run_str)
    if alive is True:
        return False
    if alive is False:
        return True
    now_s = time.time() if now is None else now
    return (now_s - (snap_time or 0)) > 600


def read_records_and_counts(ctx):
    """(lares_records_newest_first, other_count, timeline_count)."""
    rows = snapper_list_raw(ctx)
    posts_by_pre = {}
    other_count = 0
    timeline_count = 0
    lares_rows = []

    for r in rows:
        if not isinstance(r, dict):
            continue
        num = r.get("number")
        if not isinstance(num, int) or num <= 0:
            continue
        ud = r.get("userdata") if isinstance(r.get("userdata"), dict) else {}
        kind = ud.get("lares", "")
        if r.get("type") == "post" and kind == "post":
            pre_n = r.get("pre-number")
            if isinstance(pre_n, int) and pre_n > 0:
                if pre_n not in posts_by_pre or num > posts_by_pre[pre_n]["number"]:
                    posts_by_pre[pre_n] = r
            continue
        if kind in LARES_REASONS:
            lares_rows.append((num, r, ud))
        else:
            other_count += 1
            if r.get("cleanup") == "timeline":
                timeline_count += 1

    recs = []
    for num, r, ud in lares_rows:
        short = str(num)
        reason = ud["lares"]
        snap_type = r.get("type", "single")
        post_row = posts_by_pre.get(num)
        post_num = int(post_row["number"]) if post_row else None
        if snap_type == "pre":
            state = "done" if post_num is not None else "open"
        else:
            state = "done"

        changed = [] if snap_type != "pre" else None
        if snap_type == "pre" and post_num is not None:
            pre_dir = ctx.p("/.snapshots/%d/snapshot" % num)
            post_dir = ctx.p("/.snapshots/%d/snapshot" % post_num)
            if os.path.isdir(pre_dir + "/var/lib/pacman/local") and os.path.isdir(post_dir + "/var/lib/pacman/local"):
                changed = snaprules.changed(installed_fast(pre_dir), installed_fast(post_dir))
            else:
                changed = []

        crit = [c for c in (ud.get("crit") or "").split("+") if c]
        cnt_str = ud.get("count", "")
        cnt = int(cnt_str) if cnt_str.isdigit() else (len(changed) if changed else 0)
        if changed and len(changed) > cnt:
            cnt = len(changed)
        snap_time = parse_snapper_utc(r.get("date", ""))
        run_val = ud.get("run") or None
        interrupted = (state == "open") and _is_open_pre_interrupted(ctx, run_val, snap_time)
        recs.append({
            "version": 1,
            "id": short,
            "short": short,
            "time": snap_time,
            "reason": reason,
            "run": run_val,
            "count": cnt,
            "critical": crit,
            "important": ud.get("important") == "yes" or bool(crit),
            "changed": changed,
            "state": state,
            "interrupted": interrupted,
            "keep": ud.get("keep") == "yes",
            "note": ud.get("note", ""),
            "added": 0,
            "addedPacked": 0,
            "post": post_num,
        })

    recs.sort(key=lambda x: (x["time"], int(x["short"])), reverse=True)
    return with_undone(recs), other_count, timeline_count


def find_record(ctx, short):
    s = str(short).strip()
    if not s.isdigit():
        return None
    recs, _, _ = read_records_and_counts(ctx)
    return next((r for r in recs if r["short"] == s), None)


# ---- snapshot creation & pacman hooks --------------------------------------------------------------------------------------------

def _parse_created_number(out):
    s = (out or "").strip()
    if s.isdigit() and int(s) > 0:
        return int(s)
    m = re.search(r"\b([1-9][0-9]*)\b", s)
    if m:
        return int(m.group(1))
    raise Failure("snapper", "snapper create did not print a snapshot number (%r)" % s[:80])


def create_snapshot(ctx, settings, lines, reason, note, targets, run, clock=time.monotonic):
    lay = layout_state(ctx)
    if not lay["hasConfig"] and lay["fstype"] == "btrfs":
        raise Skip("repo", "there is no snapper config 'root'")
    if not lay["ok"]:
        raise Failure("layout", lay["reason"] or "btrfs layout is not ready")
    if lay["missingAt"]:
        raise Failure("layout", lay["reason"])

    ctx.trim_log(backend="btrfs")
    t0 = clock()
    with operation(ctx, "create", preempt=True, on_wait=lambda: lines.emit("notice", "Another snapshot job is running; waiting for it.")):
        if run:
            existing, _, _ = read_records_and_counts(ctx)
            if any(r.get("run") == run for r in existing):
                raise Skip("run", "this update run already has its snapshot")

        free_now = free_bytes(ctx.p("/") or "/")
        need = 0
        if targets and free_now - settings["minFreeGB"] * ctx.unit < 30 * ctx.unit:
            need = transaction_need(ctx, targets)
        if free_now - need < settings["minFreeGB"] * ctx.unit:
            raise Failure("space", "%s left, the update needs %s and %d GB must stay free."
                          % (human(free_now), human(need), settings["minFreeGB"]))

        wan = snaprules.wants(targets, dict(settings, backend="btrfs"))
        ud = {"lares": reason}
        if reason in ("update", "undo"):
            snap_type = "pre"
            undone_time = 0
            if note:
                ud["note"] = note
                prev_recs, _, _ = read_records_and_counts(ctx)
                hit = next((r for r in prev_recs if r["short"] == str(note)), None)
                undone_time = hit["time"] if hit else 0
            desc = _clean_ascii(snaprules.title({"reason": reason, "count": wan["count"], "critical": wan["critical"], "undoneTime": undone_time}))
            ud["count"] = str(wan["count"])
            if run:
                ud["run"] = run
            if wan["critical"]:
                ud["crit"] = "+".join(wan["critical"])[:180]
                ud["important"] = "yes"
            lines.emit("start", "%s%s" % (packages(wan["count"]), ": " + ", ".join(snaprules.notable(wan["critical"])) if wan["critical"] else ""))
        elif reason == "rollback":
            snap_type = "single"
            target_time = 0
            if note:
                ud["note"] = note
                for r in snapper_list_raw(ctx):
                    if isinstance(r, dict) and str(r.get("number")) == str(note):
                        target_time = parse_snapper_utc(r.get("date", ""))
                        break
            desc = _clean_ascii(snaprules.title({"reason": "rollback", "undoneTime": target_time}))
            lines.emit("start", "a rollback safety snapshot")
        else:
            snap_type = "single"
            desc = _clean_ascii(note) if note else "Manual"
            if note:
                ud["note"] = note
            lines.emit("start", "a manual snapshot")

        rc, out, err = snapper_call(
            ctx,
            ["create", "--type", snap_type, "--print-number", "--cleanup-algorithm", "",
             "--description", desc, "--userdata", format_userdata(ud)],
        )
        if rc != 0:
            raise Failure("snapper", "snapper create failed: %s" % (err.strip()[:160] or "status %d" % rc))
        num = _parse_created_number(out)
        short = str(num)
        ctx.log_line("created %s snapshot #%s (%s)" % (snap_type, short, desc), backend="btrfs")
        ctx.touch_stamp()
        return {"short": short, "added": 0, "seconds": max(0, int(round(clock() - t0)))}


def cmd_hook_pre(ctx, args, lines=None):
    lines = lines or Lines()
    settings, _ = ctx.settings()
    settings = dict(settings, backend="btrfs")
    try:
        if os.path.exists(ctx.p("/etc/lares/snapshot.off")) or not settings["enabled"]:
            raise Skip("off", "snapshots are switched off")
        if skip_token(ctx, ctx.user()):
            raise Skip("asked", "this update was started without a snapshot")
        lay = layout_state(ctx)
        if not lay["hasConfig"] and lay["fstype"] == "btrfs":
            raise Skip("repo", "there is no snapper config 'root'")
        if not lay["ok"]:
            raise Failure("layout", lay["reason"] or "btrfs layout is not ready")
        if lay["missingAt"]:
            raise Failure("layout", lay["reason"])
        run = snaprules.run_id(os.getpid(), ctx.p("/proc"))
        if run:
            recs, _, _ = read_records_and_counts(ctx)
            if any(r.get("run") == run for r in recs):
                raise Skip("run", "this update run already has its snapshot")
        names = read_targets()
        wan = snaprules.wants(names, settings)
        if not wan["want"]:
            raise Skip("small", "nothing to change")
        undone = snaprules.undo_run(os.getpid(), ctx.p("/proc"))
        try:
            rec = create_snapshot(ctx, settings, lines, "update" if undone is None else "undo", undone or "", names, run)
        except Busy as e:
            raise Failure("lock", str(e))
        lines.emit("done", "%s added=0 seconds=%d" % (rec["short"], rec["seconds"]), final=True)
        return 0
    except Skip as s:
        lines.emit("skip", "%s %s" % (s.code, s.text), final=True)
        return 0
    except Failure as f:
        ctx.log_line("failed %s: %s" % (f.code, f.text), backend="btrfs")
        lines.emit("notice", "To update without a snapshot this once, make the file /etc/lares/snapshot.off as root and remove it afterwards.")
        lines.emit("failed", "%s %s" % (f.code, f.text), final=True)
        return 0 if settings["onFail"] == "continue" else 1


def sync_esp_to_bootbackup(ctx):
    """D5: copy /boot/ to /.bootbackup/ right before the post snapshot so the post snapshot holds signed UKIs."""
    boot = ctx.p("/boot")
    backup = ctx.p("/.bootbackup")
    if not os.path.isdir(boot):
        return
    try:
        entries = os.listdir(boot)
    except OSError:
        return
    if not entries:
        return
    if not os.access(ctx.rsync, os.X_OK):
        ctx.log_line("hook done: %s is missing; /.bootbackup not updated" % ctx.rsync, backend="btrfs")
        return
    os.makedirs(backup, mode=0o755, exist_ok=True)
    r = subprocess.run([ctx.rsync, "-rt", "--delete", boot + "/", backup + "/"],
                       stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=120)
    if r.returncode != 0:
        ctx.log_line("hook done: rsync /boot -> /.bootbackup exited %d: %s" % (r.returncode, (r.stderr or "").strip()[:160]), backend="btrfs")


def cmd_hook_done(ctx, args):
    if not os.path.isfile(ctx.p("/etc/snapper/configs/root")) or not os.access(ctx.snapper, os.X_OK):
        return 0
    run = snaprules.run_id(os.getpid(), ctx.p("/proc"))
    settings, _ = ctx.settings()

    with operation(ctx, "create", preempt=True):
        try:
            recs, _, _ = read_records_and_counts(ctx)
        except Failure:
            return 0
        now = time.time()
        mine = [
            r for r in recs
            if r["reason"] in ("update", "undo") and (
                (run and r.get("run") == run)
                or (not run and r.get("run") is None and r["state"] == "open" and now - r["time"] < 12 * 3600)
            )
        ]
        if not mine:
            return 0
        pre = mine[0]

        # 1. Update /.bootbackup BEFORE taking the post snapshot (D5, F4)
        sync_esp_to_bootbackup(ctx)

        # 2. If a previous transaction of the SAME run already made a post snapshot, delete the earlier post and make a new one
        if pre.get("post"):
            snapper_call(ctx, ["delete", str(pre["post"])])
        ud = {"lares": "post"}
        if pre.get("run"):
            ud["run"] = pre["run"]

        # Update pre metadata when a second pass (e.g. yay AUR pass) added more changed or critical packages
        pre_dir = ctx.p("/.snapshots/%s/snapshot" % pre["short"])
        total_count = pre.get("count", 0)
        crit = list(pre.get("critical") or [])
        if os.path.isdir(pre_dir + "/var/lib/pacman/local") and os.path.isdir(ctx.p("/var/lib/pacman/local")):
            ch = snaprules.changed(installed_fast(pre_dir), installed_fast(ctx.p("")))
            if ch:
                total_count = max(total_count, len(ch))
                all_names = sorted(set([c["name"] for c in ch] + crit))
                wan = snaprules.wants(all_names, dict(settings, backend="btrfs"))
                if set(wan["critical"]) - set(crit) or total_count > pre.get("count", 0):
                    crit = wan["critical"]
                    mod_ud = {"count": str(total_count)}
                    if crit:
                        mod_ud["crit"] = "+".join(crit)[:180]
                        mod_ud["important"] = "yes"
                    new_desc = _clean_ascii(snaprules.title({
                        "reason": pre["reason"],
                        "count": total_count,
                        "critical": crit,
                        "undoneTime": pre.get("undoneTime", 0),
                    }))
                    snapper_call(ctx, ["modify", "--description", new_desc, "--userdata", format_userdata(mod_ud), pre["short"]])

        desc = _clean_ascii("After %s" % packages(total_count))
        rc, out, err = snapper_call(
            ctx,
            ["create", "--type", "post", "--pre-number", pre["short"], "--print-number",
             "--cleanup-algorithm", "", "--description", desc, "--userdata", format_userdata(ud)],
        )
        if rc == 0:
            post_num = _parse_created_number(out)
            ctx.log_line("paired post #%d with pre #%s" % (post_num, pre["short"]), backend="btrfs")
        else:
            ctx.log_line("hook done: failed to create post for #%s: %s" % (pre["short"], err.strip()[:160]), backend="btrfs")
        ctx.touch_stamp()

    spawn_tidy(ctx)
    return 0


# ---- verbs -----------------------------------------------------------------------------------------------------------------------

def _pending_esp_mismatch(ctx, to_short):
    """True when a pending rollback targets <to_short>, /boot has UKIs, and a live UKI's modules are absent in snapshot <to_short>."""
    if not to_short or not os.access(ctx.ukify, os.X_OK):
        return False
    snap_dir = ctx.p("/.snapshots/%s/snapshot" % to_short)
    if not os.path.isdir(snap_dir + "/usr/lib/modules"):
        return False
    live_ukis = [p for p in sorted(glob.glob(ctx.p("/boot/EFI/Linux/*.efi"))) if os.path.basename(p) != "lares-rescue.efi"]
    if not live_ukis:
        return False
    import rollback  # noqa: E402
    for efi in live_ukis:
        kver = rollback._uki_uname(ctx, efi)
        if kver and not os.path.isdir("%s/usr/lib/modules/%s" % (snap_dir, kver)):
            return True
    return False


def _btrfs_rescue_status(ctx):
    efi_rel = "/boot/EFI/Linux/lares-rescue.efi"
    efi_p = ctx.p(efi_rel)
    built_p = os.path.join(ctx.lib, "btrfs_rescue/built.json")
    has_efi = os.path.isfile(efi_p)
    info = {}
    if os.path.isfile(built_p):
        try:
            with open(built_p, encoding="utf-8") as f:
                info = json.load(f) or {}
        except (OSError, ValueError):
            info = {}
    if not has_efi and not info:
        return None
    built_ts = int(info.get("built") or 0)
    if not built_ts and has_efi:
        try:
            built_ts = int(os.stat(efi_p).st_mtime)
        except OSError:
            built_ts = 0
    return {
        "built": built_ts,
        "kernel": str(info.get("kernel") or ""),
        "signed": bool(info.get("signed")),
        "entry": has_efi,
        "path": efi_rel,
    }


def cmd_status(ctx, args):
    need_root(ctx)
    try:
        settings, problems, why = ctx.settings_and_why()
    except Failure as f:
        settings, problems = ctx.defaults(), [f.text]
        _, why = ctx.detect_backend("auto")
    settings = dict(settings, backend="btrfs")
    lay = layout_state(ctx)
    probs = list(problems)
    if not lay["ok"] and lay["reason"]:
        probs.append(lay["reason"])
    elif lay["missingAt"] and lay["reason"]:
        probs.append(lay["reason"])
    elif lay["rollback"]["pending"] and _pending_esp_mismatch(ctx, lay["rollback"]["to"]):
        probs.append("pending rollback's ESP does not match @: run `lares snapshot rollback --cancel`")

    recs, other_cnt, timeline_cnt = [], 0, 0
    if lay["hasConfig"] and lay["fstype"] == "btrfs" and os.access(ctx.snapper, os.X_OK):
        try:
            recs, other_cnt, timeline_cnt = read_records_and_counts(ctx)
        except Failure as f:
            probs.append(f.text)

    try:
        free = free_bytes(ctx.p("/") or "/")
    except OSError:
        free = 0

    ver = snapper_version(ctx)
    repo_ready = bool(lay["ok"] and lay["hasConfig"] and ver)
    if repo_ready and not os.path.exists(ctx.stamp):
        ctx.touch_stamp()
    off_enabled = bool((settings.get("offsite") or {}).get("enabled"))
    off_dir = ctx.p("/.lares-offsite")
    off_key_there = os.path.isfile(os.path.join(off_dir, "key"))
    off_key_saved = key_saved(off_dir)
    if off_enabled and off_key_there and not off_key_saved:
        probs.append("save the Proton Drive recovery key in Proton Pass: lares snapshot offsite-key")
    if off_enabled:
        import offsite_btrfs  # noqa: E402
        pack_st = offsite_btrfs.read_pack_state(ctx)
        if pack_st.get("forgetError"):
            probs.append("Proton Drive retention (forget) failed: %s" % pack_st["forgetError"])
        if pack_st.get("pruneError"):
            probs.append("Proton Drive cleanup (prune) failed: %s" % pack_st["pruneError"])
    print(json.dumps({
        "version": 1,
        "backend": "btrfs",
        "backendWhy": why,
        "installed": os.path.isfile(ctx.lib + "/lares-snapshot-root") or ctx.test,
        "repo": repo_ready,
        "off": os.path.exists(ctx.p("/etc/lares/snapshot.off")),
        "enabled": bool(settings["enabled"]),
        "restic": "",
        "snapper": {
            "version": ver,
            "config": "root" if lay["hasConfig"] else "",
            "otherCount": other_cnt,
            "timelineCount": timeline_cnt,
        },
        "rollback": lay["rollback"] if lay["fstype"] == "btrfs" else None,
        "excludedSubvolumes": lay["excludedSubvolumes"],
        "offsiteKeySaved": (not off_enabled) or off_key_saved,
        "count": len(recs),
        "newest": recs[0]["short"] if recs else "",
        "repoBytes": 0,
        "freeBytes": free,
        "busy": busy_now(ctx),
        "check": None,
        "rescue": _btrfs_rescue_status(ctx),
        "settings": settings,
        "problems": probs,
    }))
    return 0


def cmd_list(ctx, args):
    need_root(ctx)
    lay = layout_state(ctx)
    if not (lay["hasConfig"] and lay["fstype"] == "btrfs" and os.access(ctx.snapper, os.X_OK)):
        print(json.dumps({"records": []}))
        return 0
    recs, _, _ = read_records_and_counts(ctx)
    print(json.dumps({"records": recs}))
    return 0


def cmd_create(ctx, args):
    need_root(ctx)
    settings, _ = ctx.settings()
    lines = Lines()
    try:
        rec = create_snapshot(ctx, settings, lines, args.reason, (args.note or "")[:200], [], None)
    except Busy as e:
        lines.emit("failed", "lock %s" % e, final=True)
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    except (Failure, Skip) as e:
        ctx.log_line("create failed %s: %s" % (e.code, e.text), backend="btrfs")
        lines.emit("failed", "%s %s" % (e.code, e.text), final=True)
        print(json.dumps({"ok": False, "error": e.text}))
        return 1
    lines.emit("done", "%s added=0 seconds=%d" % (rec["short"], rec["seconds"]), final=True)
    print(json.dumps({"ok": True, "short": rec["short"]}))
    return 0


def cmd_keep(ctx, args):
    need_root(ctx)
    rec = find_record(ctx, args.short)
    if not rec:
        print(json.dumps({"ok": False, "error": "no such snapshot"}))
        return 3
    want = args.state == "on"
    try:
        with operation(ctx, "tidy"):
            rc, _, err = snapper_call(ctx, ["modify", "--userdata", "keep=yes" if want else "keep=", rec["short"]])
            if rc != 0:
                print(json.dumps({"ok": False, "error": err.strip()[:160] or "snapper modify failed"}))
                return 1
            ctx.touch_stamp()
    except Busy as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    print(json.dumps({"ok": True}))
    return 0


def cmd_delete(ctx, args):
    need_root(ctx)
    rec = find_record(ctx, args.short)
    if not rec:
        print(json.dumps({"ok": False, "error": "no such snapshot"}))
        return 3
    if rec["keep"]:
        print(json.dumps({"ok": False, "error": "this snapshot is kept; turn keep off first"}))
        return 4
    lay = layout_state(ctx)
    if lay["rollback"]["pending"] and lay["rollback"]["to"] == rec["short"]:
        print(json.dumps({"ok": False, "error": "this snapshot is the target of a pending rollback"}))
        return 4
    nums = [rec["short"]] + ([str(rec["post"])] if rec.get("post") else [])
    try:
        with operation(ctx, "delete"):
            rc, _, err = snapper_call(ctx, ["delete"] + nums)
            if rc != 0:
                print(json.dumps({"ok": False, "error": err.strip()[:160] or "snapper delete failed"}))
                return 1
            ctx.log_line("deleted snapshot #%s" % " #".join(nums), backend="btrfs")
            ctx.touch_stamp()
    except Busy as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 4
    print(json.dumps({"ok": True}))
    return 0


def tidy_delete_numbers(recs, settings, protected_shorts=()):
    """Compute snapper numbers (pre/single + paired post) to delete under `keep` + `keepImportant` + `keep=yes`."""
    keep_n = settings["keep"]
    keep_imp = settings.get("keepImportant", 5)
    protected = set(protected_shorts)
    kept_shorts = set()
    for i, r in enumerate(recs):
        if i < keep_n or r["keep"] or r["short"] in protected:
            kept_shorts.add(r["short"])
    imp_kept = 0
    for r in recs[keep_n:]:
        if r["short"] in kept_shorts:
            continue
        if r.get("important") and imp_kept < keep_imp:
            kept_shorts.add(r["short"])
            imp_kept += 1
    to_del = []
    for r in recs:
        if r["short"] not in kept_shorts and r["state"] != "open":
            to_del.append(r["short"])
            if r.get("post"):
                to_del.append(str(r["post"]))
    return to_del


def cmd_tidy(ctx, args):
    need_root(ctx)
    settings, _ = ctx.settings()
    want_json = bool(getattr(args, "json", False))
    deleted_snaps = []
    deleted_prev = []

    def _on_term(signum, frame):
        raise Interrupted()

    signal.signal(signal.SIGTERM, _on_term)
    try:
        with operation(ctx, "tidy", preemptible=True):
            lay = layout_state(ctx)
            if not (lay["ok"] and lay["hasConfig"]):
                if want_json:
                    print(json.dumps({"ok": True, "deletedSnapshots": [], "deletedPrevious": []}))
                return 0
            recs, _, _ = read_records_and_counts(ctx)
            protected = [lay["rollback"]["to"]] if lay["rollback"]["to"] else []
            to_del = tidy_delete_numbers(recs, settings, protected)
            if to_del:
                rc, _, err = snapper_call(ctx, ["delete"] + to_del)
                if rc != 0:
                    ctx.log_line("tidy delete failed: %s" % err.strip()[:160], backend="btrfs")
                else:
                    deleted_snaps = list(to_del)
                    ctx.log_line("tidy deleted #%s" % " #".join(to_del), backend="btrfs")
            # Once booted into the rolled-back @ (atId == runningId), delete old @lares-previous-* subvolumes
            if lay["atId"] is not None and lay["runningId"] == lay["atId"] and lay["previousList"]:
                import rollback  # noqa: E402
                for prev in lay["previousList"]:
                    if prev["id"] == lay["runningId"] or prev["id"] == lay["atId"]:
                        continue
                    rollback.delete_previous_subvolume(ctx, prev["name"], expected_id=prev["id"], running_id=lay["runningId"])
                    deleted_prev.append(prev["name"])
            # Clean any leftover transient `.root-snap.<pid>` subvolumes left by a crashed offsite pack (even if offsite is now off).
            import offsite_btrfs  # noqa: E402
            offsite_btrfs.cleanup_stale_root_snaps(ctx)
            if deleted_snaps or deleted_prev:
                ctx.touch_stamp()
    except (Busy, Interrupted):
        if want_json:
            print(json.dumps({"ok": False, "error": "another snapshot job is running"}))
        return 3
    except Failure as f:
        ctx.log_line("tidy failed: %s" % f.text, backend="btrfs")
        if want_json:
            print(json.dumps({"ok": False, "error": f.text}))
        return 1
    if want_json:
        print(json.dumps({"ok": True, "deletedSnapshots": deleted_snaps, "deletedPrevious": deleted_prev}))
    return 0


def cmd_plan(ctx, args):
    need_root(ctx)
    import rollback  # noqa: E402
    return rollback.cmd_plan(ctx, args)


def cmd_rollback(ctx, args):
    import rollback  # noqa: E402
    return rollback.cmd_rollback(ctx, args)


def cmd_home(ctx, args):
    import home_history  # noqa: E402
    return home_history.cmd_home(ctx, args)


def cmd_home_replace(ctx, args):
    import home_history  # noqa: E402
    return home_history.cmd_home_replace(ctx, args)


def cmd_offsite(ctx, args):
    import offsite_btrfs  # noqa: E402
    return offsite_btrfs.cmd_offsite(ctx, args)


def cmd_offsite_key(ctx, args):
    import offsite_btrfs  # noqa: E402
    return offsite_btrfs.cmd_offsite_key(ctx, args)


ETC_SKIP_REL = frozenset({"ld.so.cache", ".updated", "mtab"})
ETC_DIFF_MAX_BYTES = 65536
ETC_DIFF_MAX_LINES = 200
ETC_LIST_CAP = 500


def _collect_etc_entries(etc_root):
    """Return {rel_path: lstat_result} under `etc_root` without following symlinks."""
    out = {}
    if not os.path.isdir(etc_root) or os.path.islink(etc_root):
        return out
    for dirpath, dirnames, filenames in os.walk(etc_root, followlinks=False):
        rel_dir = os.path.relpath(dirpath, etc_root)
        if rel_dir == ".":
            rel_dir = ""
        # Record symlinked directories as entries and do not descend into them
        keep_dirs = []
        for d in sorted(dirnames):
            full_d = os.path.join(dirpath, d)
            rel_d = (rel_dir + "/" + d).lstrip("/")
            if rel_d in ETC_SKIP_REL:
                continue
            try:
                st = os.lstat(full_d)
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                out[rel_d] = st
            elif stat.S_ISDIR(st.st_mode):
                keep_dirs.append(d)
        dirnames[:] = keep_dirs
        for f in sorted(filenames):
            rel_f = (rel_dir + "/" + f).lstrip("/")
            if rel_f in ETC_SKIP_REL:
                continue
            try:
                out[rel_f] = os.lstat(os.path.join(dirpath, f))
            except OSError:
                continue
    return out


def _file_sha256(path, max_bytes=4 * 1024 * 1024):
    h = hashlib.sha256()
    total = 0
    with open(path, "rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                return None
            h.update(chunk)
    return h.hexdigest()


def _etc_entry_differs(before_etc, after_etc, rel, st_a, st_b):
    fmt_a, fmt_b = stat.S_IFMT(st_a.st_mode), stat.S_IFMT(st_b.st_mode)
    if fmt_a != fmt_b:
        return True
    pa, pb = os.path.join(before_etc, rel), os.path.join(after_etc, rel)
    if stat.S_ISLNK(st_a.st_mode):
        try:
            return os.readlink(pa) != os.readlink(pb)
        except OSError:
            return True
    if stat.S_ISREG(st_a.st_mode):
        if st_a.st_size != st_b.st_size:
            return True
        if st_a.st_size > 4 * 1024 * 1024:
            return int(st_a.st_mtime) != int(st_b.st_mtime)
        try:
            return _file_sha256(pa) != _file_sha256(pb)
        except OSError:
            return True
    return (st_a.st_mode & 0o7777) != (st_b.st_mode & 0o7777)


def _is_world_readable_etc_text(etc_root, rel):
    """Security guard for passwordless `org.lares.snapshot.files`: true ONLY when every parent dir has o+x and the file is regular o+r UTF-8 <= 64 KB."""
    try:
        root_st = os.lstat(etc_root)
    except OSError:
        return False
    if not stat.S_ISDIR(root_st.st_mode) or (root_st.st_mode & 0o001) == 0:
        return False
    cur = etc_root
    parts = [seg for seg in rel.split("/") if seg]
    if not parts or any(seg in (".", "..") for seg in parts):
        return False
    for seg in parts[:-1]:
        cur = os.path.join(cur, seg)
        try:
            dst = os.lstat(cur)
        except OSError:
            return False
        if not stat.S_ISDIR(dst.st_mode) or (dst.st_mode & 0o001) == 0:
            return False
    leaf = os.path.join(cur, parts[-1])
    try:
        fst = os.lstat(leaf)
    except OSError:
        return False
    if not stat.S_ISREG(fst.st_mode) or (fst.st_mode & 0o004) == 0 or fst.st_size > ETC_DIFF_MAX_BYTES:
        return False
    try:
        fd = os.open(leaf, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
        try:
            raw = os.read(fd, ETC_DIFF_MAX_BYTES + 1)
        finally:
            os.close(fd)
    except OSError:
        return False
    if len(raw) > ETC_DIFF_MAX_BYTES or b"\0" in raw:
        return False
    try:
        raw.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return True


def _read_safe_etc_lines(etc_root, rel):
    path = os.path.join(etc_root, rel)
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
    try:
        raw = os.read(fd, ETC_DIFF_MAX_BYTES)
    finally:
        os.close(fd)
    return raw.decode("utf-8").splitlines(keepends=True)


def _norm_etc_rel(raw_path):
    s = str(raw_path or "").strip()
    if s.startswith("/etc/"):
        s = s[5:]
    s = s.lstrip("/")
    parts = [seg for seg in s.split("/") if seg]
    if not parts or any(seg in (".", "..") for seg in parts):
        return None
    return "/".join(parts)


def cmd_files(ctx, args):
    need_root(ctx)
    rec = find_record(ctx, args.short)
    if not rec:
        print(json.dumps({"ok": False, "error": "no such snapshot"}))
        return 3
    before_dir = ctx.p("/.snapshots/%s/snapshot" % rec["short"])
    if not os.path.isdir(before_dir):
        print(json.dumps({"ok": False, "error": "snapshot #%s directory is missing" % rec["short"]}))
        return 1
    vs_now = bool(getattr(args, "vs_now", False))
    if rec.get("post") and not vs_now:
        after_dir = ctx.p("/.snapshots/%s/snapshot" % rec["post"])
        scope = "update"
        to_short = str(rec["post"])
        if not os.path.isdir(after_dir):
            after_dir = ctx.p("") or "/"
            scope = "now"
            to_short = "now"
    else:
        after_dir = ctx.p("") or "/"
        scope = "now"
        to_short = "now"

    before_etc = os.path.join(before_dir, "etc")
    after_etc = os.path.join(after_dir, "etc")
    diff_arg = getattr(args, "diff", None)
    if diff_arg:
        rel = _norm_etc_rel(diff_arg)
        if not rel or rel in ETC_SKIP_REL:
            print(json.dumps({"ok": False, "error": "expected a path inside /etc"}))
            return 2
        in_a = os.path.lexists(os.path.join(before_etc, rel))
        in_b = os.path.lexists(os.path.join(after_etc, rel))
        if not in_a and not in_b:
            print(json.dumps({"ok": False, "error": "/etc/%s is not in either tree" % rel}))
            return 3
        ok_a = (not in_a) or _is_world_readable_etc_text(before_etc, rel)
        ok_b = (not in_b) or _is_world_readable_etc_text(after_etc, rel)
        if not (ok_a and ok_b):
            print(json.dumps({"ok": False, "error": "diff is not shown for root-only or binary file /etc/%s" % rel}))
            return 4
        lines_a = _read_safe_etc_lines(before_etc, rel) if in_a else []
        lines_b = _read_safe_etc_lines(after_etc, rel) if in_b else []
        status = "modified" if (in_a and in_b) else ("added" if in_b else "removed")
        label_a = "a/etc/%s (#%s)" % (rel, rec["short"])
        label_b = "b/etc/%s (%s)" % (rel, "#" + to_short if to_short != "now" else "now")
        udiff = list(difflib.unified_diff(lines_a, lines_b, fromfile=label_a, tofile=label_b))
        truncated = len(udiff) > ETC_DIFF_MAX_LINES
        diff_text = "".join(udiff[:ETC_DIFF_MAX_LINES])
        print(json.dumps({
            "ok": True,
            "backend": "btrfs",
            "short": rec["short"],
            "scope": scope,
            "toShort": to_short,
            "path": "/etc/" + rel,
            "status": status,
            "truncated": truncated,
            "diff": diff_text,
        }))
        return 0

    ent_a = _collect_etc_entries(before_etc)
    ent_b = _collect_etc_entries(after_etc)
    etc_changes = []
    for rel in sorted(set(ent_a.keys()) | set(ent_b.keys())):
        sa, sb = ent_a.get(rel), ent_b.get(rel)
        if sa is None:
            st_kind = "added"
            diffable = _is_world_readable_etc_text(after_etc, rel)
        elif sb is None:
            st_kind = "removed"
            diffable = _is_world_readable_etc_text(before_etc, rel)
        else:
            if not _etc_entry_differs(before_etc, after_etc, rel, sa, sb):
                continue
            st_kind = "modified"
            diffable = _is_world_readable_etc_text(before_etc, rel) and _is_world_readable_etc_text(after_etc, rel)
        etc_changes.append({"path": "/etc/" + rel, "status": st_kind, "diffable": diffable})

    pkg_changes = []
    if os.path.isdir(os.path.join(before_dir, "var/lib/pacman/local")) and os.path.isdir(os.path.join(after_dir, "var/lib/pacman/local")):
        pkg_changes = snaprules.changed(installed_fast(before_dir), installed_fast(after_dir))

    print(json.dumps({
        "ok": True,
        "backend": "btrfs",
        "short": rec["short"],
        "scope": scope,
        "toShort": to_short,
        "etc": etc_changes[:ETC_LIST_CAP],
        "etcTotal": len(etc_changes),
        "packages": pkg_changes,
    }))
    return 0


def _restic_only(verb):
    print("%s is only for the restic backend (active backend: btrfs)" % verb, file=sys.stderr)
    return 4


def cmd_init(ctx, args):
    return _restic_only("init")


def cmd_reindex(ctx, args):
    return _restic_only("reindex")


def cmd_password(ctx, args):
    return _restic_only("password")


def cmd_dump(ctx, args):
    return _restic_only("dump")


def cmd_rescue_build(ctx, args):
    need_root(ctx)
    build = os.path.join(ctx.lib, "btrfs_rescue/build")
    if not os.access(build, os.X_OK):
        print("btrfs rescue builder (%s) is not installed" % build, file=sys.stderr)
        return 1
    rest = list(getattr(args, "rest", []) or [])
    if rest and rest[0] == "--":
        rest = rest[1:]
    os.execv(build, [build] + rest)

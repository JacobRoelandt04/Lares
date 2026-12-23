"""home_history.py: /home file history and selective restore via `snapper -c home` (docs/contracts/snapshots.md section 12).

Runs as root under `python3 -I`. Every path is strictly confined to the configured user's home directory (`/usr/local/lib/lares/snapshot/user`),
with zero symlink traversal in ancestor components and user-owned (`uid:gid`), suid/sgid-stripped restores.
"""
import datetime
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess

import backend_btrfs
from common import Busy, Failure, need_root

BROWSE_SNAP_SCAN = 25
BROWSE_ENTRY_CAP = 400
HASH_MAX_BYTES = 16 * 1024 * 1024


class Refused(Exception):
    def __init__(self, text, code=4):
        super().__init__(text)
        self.text = text
        self.code = code


def _read_home_subvolume(ctx):
    cfg_path = ctx.p("/etc/snapper/configs/home")
    if not os.path.isfile(cfg_path):
        return None
    subvol = "/home"
    try:
        with open(cfg_path, encoding="utf-8", errors="replace") as f:
            for line in f:
                m = re.match(r'^\s*SUBVOLUME\s*=\s*"([^"]+)"', line)
                if m and m.group(1).startswith("/"):
                    subvol = m.group(1).rstrip("/") or "/home"
                    break
    except OSError:
        return None
    return subvol


def _snapper_home_call(ctx, args, timeout=60):
    cmd = [ctx.snapper, "--no-dbus", "--utc", "--jsonout", "-c", "home"] + list(args)
    try:
        r = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, env=ctx.btrfs_env(), timeout=timeout)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Failure("snapper", "snapper -c home %s failed: %s" % (args[0], e))
    return r.returncode, r.stdout, r.stderr


def _snapper_home_rows(ctx):
    rc, out, err = _snapper_home_call(ctx, ["list"])
    if rc != 0:
        raise Failure("snapper", "snapper -c home list failed: %s" % (err.strip()[:160] or "status %d" % rc))
    try:
        data = json.loads(out or "{}")
    except ValueError as e:
        raise Failure("snapper", "snapper -c home list returned invalid JSON: %s" % e)
    rows = data.get("home")
    if not isinstance(rows, list):
        for v in data.values():
            if isinstance(v, list):
                rows = v
                break
    if not isinstance(rows, list):
        return []
    out_rows = []
    for r in rows:
        if not isinstance(r, dict):
            continue
        num = r.get("number")
        if isinstance(num, int) and num > 0:
            out_rows.append(r)
    out_rows.sort(key=lambda r: (backend_btrfs.parse_snapper_utc(r.get("date", "")), r["number"]), reverse=True)
    return out_rows


def _verify_caller_matches_user(ctx, user):
    if ctx.test:
        return
    pk_uid = os.environ.get("PKEXEC_UID", "").strip()
    if pk_uid.isdigit() and int(pk_uid) not in (0, user.pw_uid):
        raise Refused("caller uid does not match configured snapshot user %s" % user.pw_name)


def _home_roots(ctx):
    """Return (user_info, subvol_abs_in_ctx, user_rel_in_subvol, live_user_home_in_ctx) or raise Refused."""
    user = ctx.user()
    _verify_caller_matches_user(ctx, user)
    subvol = _read_home_subvolume(ctx)
    if not subvol:
        return user, None, None, None
    user_dir = user.pw_dir.rstrip("/")
    if not user_dir.startswith("/"):
        raise Refused("invalid user home directory %r" % user.pw_dir)
    if user_dir == subvol:
        user_rel = ""
    elif user_dir.startswith(subvol + "/"):
        user_rel = user_dir[len(subvol) + 1:]
    else:
        raise Refused("user home %s is not inside snapper 'home' subvolume %s" % (user_dir, subvol))
    live_home = ctx.p(user_dir)
    return user, subvol, user_rel, live_home


def _snap_user_home(ctx, subvol, user_rel, snap_num):
    base = os.path.join(ctx.p(subvol), ".snapshots", str(snap_num), "snapshot")
    return os.path.join(base, user_rel) if user_rel else base


def clean_relpath(raw, allow_empty=False):
    """Validate a path relative to ~/: no leading '/', no '.' or '..', no NUL/newline, never '.snapshots'."""
    s = str(raw or "").strip()
    if s in ("", ".", "~"):
        if allow_empty:
            return ""
        raise Refused("a relative path inside your home directory is required", code=2)
    if s.startswith("~/"):
        s = s[2:]
    if "\0" in s or "\n" in s or len(s) > 1000:
        raise Refused("invalid path", code=4)
    if s.startswith("/"):
        raise Refused("path must be relative to your home directory (no leading '/')", code=4)
    s = s.rstrip("/")
    if not s:
        if allow_empty:
            return ""
        raise Refused("a relative path inside your home directory is required", code=2)
    parts = s.split("/")
    if any(not seg or seg in (".", "..") for seg in parts):
        raise Refused("path may not contain '.' or '..' segments", code=4)
    if parts[0] == ".snapshots":
        raise Refused("'.snapshots' is snapper's own metadata directory", code=4)
    return "/".join(parts)


def resolve_confined(base_root, relpath, create_parents=False, uid=None, gid=None):
    """Walk `base_root` + `relpath` component-by-component using `os.lstat`, refusing ANY symlink along the ancestor chain."""
    try:
        bst = os.lstat(base_root)
    except FileNotFoundError:
        if not create_parents:
            return os.path.join(base_root, relpath) if relpath else base_root
        raise Refused("home directory %s does not exist" % base_root, code=4)
    except OSError as e:
        raise Refused("cannot inspect %s: %s" % (base_root, e), code=4)
    if stat.S_ISLNK(bst.st_mode) or not stat.S_ISDIR(bst.st_mode):
        raise Refused("home root %s is not a real directory" % base_root, code=4)

    if not relpath:
        return base_root
    parts = relpath.split("/")
    cur = base_root
    for seg in parts[:-1]:
        cur = os.path.join(cur, seg)
        try:
            st = os.lstat(cur)
        except FileNotFoundError:
            if create_parents:
                os.mkdir(cur, 0o755)
                if uid is not None and gid is not None and os.geteuid() == 0:
                    os.lchown(cur, uid, gid)
                continue
            return os.path.join(base_root, relpath)
        except OSError as e:
            raise Refused("cannot inspect %s: %s" % (cur, e), code=4)
        if stat.S_ISLNK(st.st_mode):
            raise Refused("refusing path traversing symlink %s" % seg, code=4)
        if not stat.S_ISDIR(st.st_mode):
            raise Refused("parent %s is not a directory" % seg, code=4)
    return os.path.join(cur, parts[-1])


def _file_digest(path, size):
    if size > HASH_MAX_BYTES:
        return None
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def _dir_signature(path):
    """Lightweight signature `(entry_count, names_hash, max_mtime)` of a snapshot directory's immediate entries."""
    names = sorted(e for e in os.listdir(path) if e != ".snapshots")
    h = hashlib.sha256()
    max_mt = 0
    for n in names:
        p = os.path.join(path, n)
        try:
            st = os.lstat(p)
        except OSError:
            continue
        mt = int(st.st_mtime)
        if mt > max_mt:
            max_mt = mt
        h.update(("%s|%d|%d|%d\n" % (n, stat.S_IFMT(st.st_mode), st.st_size if stat.S_ISREG(st.st_mode) else 0, mt)).encode("utf-8", "replace"))
    return len(names), h.hexdigest(), max_mt


def _inspect_node(base_root, relpath):
    """Inspect `<base_root>/<relpath>` safely without following parent or leaf symlinks."""
    try:
        target = resolve_confined(base_root, relpath, create_parents=False)
    except Refused:
        return None
    try:
        st = os.lstat(target)
    except OSError:
        return None
    if stat.S_ISREG(st.st_mode):
        return {"kind": "file", "size": st.st_size, "mtime": int(st.st_mtime), "path": target, "mode": st.st_mode}
    if stat.S_ISDIR(st.st_mode):
        cnt, sig, max_mt = _dir_signature(target)
        return {"kind": "dir", "size": 0, "mtime": max(int(st.st_mtime), max_mt), "entryCount": cnt, "dirSig": sig, "path": target, "mode": st.st_mode}
    return None


def _nodes_equal(a, b):
    if a is None or b is None:
        return a is None and b is None
    if a["kind"] != b["kind"]:
        return False
    if a["kind"] == "dir":
        return a["dirSig"] == b["dirSig"]
    if a["size"] != b["size"]:
        return False
    if a["mtime"] == b["mtime"]:
        return True
    da = _file_digest(a["path"], a["size"])
    db = _file_digest(b["path"], b["size"])
    if da is not None and db is not None:
        return da == db
    return False


def _copy_safe_node(src_path, dst_path, live_root, uid, gid, is_root):
    """Copy a regular file or directory tree from a snapshot to `dst_path`, stripping setuid/setgid bits and refusing unsafe nodes."""
    st = os.lstat(src_path)
    if stat.S_ISLNK(st.st_mode):
        link_to = os.readlink(src_path)
        if os.path.isabs(link_to):
            raise Refused("refusing absolute symlink %s -> %s" % (os.path.basename(src_path), link_to), code=4)
        resolved = os.path.normpath(os.path.join(os.path.dirname(dst_path), link_to))
        root_norm = os.path.normpath(live_root)
        if resolved != root_norm and not resolved.startswith(root_norm + os.sep):
            raise Refused("refusing symlink %s escaping home directory" % os.path.basename(src_path), code=4)
        os.symlink(link_to, dst_path)
        if is_root:
            os.lchown(dst_path, uid, gid)
        return
    if stat.S_ISREG(st.st_mode):
        safe_mode = (st.st_mode & 0o0777) or 0o600
        fd_in = os.open(src_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
        try:
            fd_out = os.open(dst_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC, safe_mode)
            try:
                while True:
                    buf = os.read(fd_in, 131072)
                    if not buf:
                        break
                    os.write(fd_out, buf)
                os.fchmod(fd_out, safe_mode)
                if is_root:
                    os.fchown(fd_out, uid, gid)
            finally:
                os.close(fd_out)
        finally:
            os.close(fd_in)
        try:
            os.utime(dst_path, (st.st_atime, st.st_mtime), follow_symlinks=False)
        except OSError:
            pass
        return
    if stat.S_ISDIR(st.st_mode):
        safe_dmode = (st.st_mode & 0o0777) | 0o700
        os.mkdir(dst_path, safe_dmode)
        for child in sorted(os.listdir(src_path)):
            if child == ".snapshots":
                continue
            c_src = os.path.join(src_path, child)
            cst = os.lstat(c_src)
            if not (stat.S_ISREG(cst.st_mode) or stat.S_ISDIR(cst.st_mode) or stat.S_ISLNK(cst.st_mode)):
                continue
            _copy_safe_node(c_src, os.path.join(dst_path, child), live_root, uid, gid, is_root)
        os.chmod(dst_path, safe_dmode)
        if is_root:
            os.lchown(dst_path, uid, gid)
        try:
            os.utime(dst_path, (st.st_atime, st.st_mtime), follow_symlinks=False)
        except OSError:
            pass
        return
    raise Refused("only regular files and directories can be restored", code=4)


def _beside_relpath(live_home, relpath, snap_time):
    parent = os.path.dirname(relpath)
    base = os.path.basename(relpath)
    stamp = datetime.datetime.fromtimestamp(snap_time or 0).strftime("%Y-%m-%d %H%M")
    if "." in base and not base.startswith("."):
        stem, dot_ext = base.rsplit(".", 1)
        ext = "." + dot_ext
    else:
        stem, ext = base, ""
    for idx in range(1, 500):
        suffix = "" if idx == 1 else " %d" % idx
        cand_name = "%s (restored %s%s)%s" % (stem, stamp, suffix, ext)
        cand_rel = os.path.join(parent, cand_name) if parent else cand_name
        if not os.path.lexists(os.path.join(live_home, cand_rel)):
            return cand_rel
    raise Refused("too many restored copies beside %s" % relpath, code=4)


def cmd_home(ctx, args):
    need_root(ctx)
    sub = args.home_verb
    try:
        user, subvol, user_rel, live_home = _home_roots(ctx)
    except Refused as rf:
        print(json.dumps({"ok": False, "error": rf.text}))
        return rf.code

    if sub == "status":
        if not subvol or not os.access(ctx.snapper, os.X_OK):
            why = "snapper config 'home' is not set up" if not subvol else "snapper is not installed"
            print(json.dumps({
                "ok": True, "available": False, "reason": why, "user": user.pw_name,
                "subvolume": subvol or "", "count": 0, "newest": "", "newestTime": 0, "oldest": "", "oldestTime": 0,
            }))
            return 0
        try:
            rows = _snapper_home_rows(ctx)
        except Failure as f:
            print(json.dumps({
                "ok": True, "available": False, "reason": f.text, "user": user.pw_name,
                "subvolume": subvol, "count": 0, "newest": "", "newestTime": 0, "oldest": "", "oldestTime": 0,
            }))
            return 0
        newest = rows[0] if rows else None
        oldest = rows[-1] if rows else None
        print(json.dumps({
            "ok": True,
            "available": True,
            "reason": "",
            "user": user.pw_name,
            "subvolume": subvol,
            "count": len(rows),
            "newest": str(newest["number"]) if newest else "",
            "newestTime": backend_btrfs.parse_snapper_utc(newest.get("date", "")) if newest else 0,
            "oldest": str(oldest["number"]) if oldest else "",
            "oldestTime": backend_btrfs.parse_snapper_utc(oldest.get("date", "")) if oldest else 0,
        }))
        return 0

    if not subvol or not os.access(ctx.snapper, os.X_OK):
        print(json.dumps({"ok": False, "error": "snapper config 'home' is not set up"}))
        return 4

    try:
        rows = _snapper_home_rows(ctx)
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1

    if sub == "browse":
        try:
            rel = clean_relpath(getattr(args, "relpath", ""), allow_empty=True)
            live_dir = resolve_confined(live_home, rel, create_parents=False)
        except Refused as rf:
            print(json.dumps({"ok": False, "error": rf.text}))
            return rf.code

        entries_map = {}
        if os.path.exists(live_dir) and not os.path.islink(live_dir):
            if not os.path.isdir(live_dir):
                print(json.dumps({"ok": False, "error": "%s is a file; use 'versions' to inspect it" % (rel or "~")}))
                return 4
            for name in sorted(os.listdir(live_dir)):
                if name == ".snapshots" and not rel:
                    continue
                p = os.path.join(live_dir, name)
                try:
                    st = os.lstat(p)
                except OSError:
                    continue
                if not (stat.S_ISREG(st.st_mode) or stat.S_ISDIR(st.st_mode)):
                    continue
                child_rel = (rel + "/" + name) if rel else name
                entries_map[name] = {
                    "name": name,
                    "relPath": child_rel,
                    "kind": "dir" if stat.S_ISDIR(st.st_mode) else "file",
                    "existsNow": True,
                    "size": st.st_size if stat.S_ISREG(st.st_mode) else 0,
                    "mtime": int(st.st_mtime),
                    "lastSnap": "",
                    "lastSnapTime": 0,
                }

        for r in rows[:BROWSE_SNAP_SCAN]:
            snum = str(r["number"])
            stime = backend_btrfs.parse_snapper_utc(r.get("date", ""))
            shome = _snap_user_home(ctx, subvol, user_rel, snum)
            if not os.path.isdir(shome) or os.path.islink(shome):
                continue
            try:
                sdir = resolve_confined(shome, rel, create_parents=False)
            except Refused:
                continue
            if not os.path.isdir(sdir) or os.path.islink(sdir):
                continue
            try:
                snames = sorted(os.listdir(sdir))
            except OSError:
                continue
            for name in snames:
                if name == ".snapshots" and not rel:
                    continue
                if name in entries_map:
                    if not entries_map[name]["lastSnap"]:
                        entries_map[name]["lastSnap"] = snum
                        entries_map[name]["lastSnapTime"] = stime
                    continue
                sp = os.path.join(sdir, name)
                try:
                    st = os.lstat(sp)
                except OSError:
                    continue
                if not (stat.S_ISREG(st.st_mode) or stat.S_ISDIR(st.st_mode)):
                    continue
                child_rel = (rel + "/" + name) if rel else name
                entries_map[name] = {
                    "name": name,
                    "relPath": child_rel,
                    "kind": "dir" if stat.S_ISDIR(st.st_mode) else "file",
                    "existsNow": False,
                    "size": st.st_size if stat.S_ISREG(st.st_mode) else 0,
                    "mtime": int(st.st_mtime),
                    "lastSnap": snum,
                    "lastSnapTime": stime,
                }

        ordered = sorted(entries_map.values(), key=lambda e: (0 if e["kind"] == "dir" else 1, e["name"].lower(), e["name"]))
        print(json.dumps({
            "ok": True,
            "relPath": rel,
            "entries": ordered[:BROWSE_ENTRY_CAP],
            "total": len(ordered),
            "truncated": len(ordered) > BROWSE_ENTRY_CAP,
        }))
        return 0

    if sub == "versions":
        try:
            rel = clean_relpath(getattr(args, "relpath", ""), allow_empty=False)
            resolve_confined(live_home, rel, create_parents=False)
        except Refused as rf:
            print(json.dumps({"ok": False, "error": rf.text}))
            return rf.code

        live_node = _inspect_node(live_home, rel)
        versions = []
        prev_node = None
        seen_any = live_node is not None
        for r in rows:
            snum = str(r["number"])
            stime = backend_btrfs.parse_snapper_utc(r.get("date", ""))
            shome = _snap_user_home(ctx, subvol, user_rel, snum)
            if not os.path.isdir(shome) or os.path.islink(shome):
                continue
            node = _inspect_node(shome, rel)
            if node is None:
                if seen_any and (not versions or versions[-1]["kind"] != "deleted"):
                    versions.append({
                        "snap": snum,
                        "firstSnap": snum,
                        "time": stime,
                        "firstTime": stime,
                        "kind": "deleted",
                        "size": 0,
                        "mtime": 0,
                        "entryCount": 0,
                        "matchesLive": live_node is None,
                        "description": str(r.get("description") or ""),
                    })
                    prev_node = None
                continue
            seen_any = True
            if versions and versions[-1]["kind"] != "deleted" and _nodes_equal(prev_node, node):
                versions[-1]["firstSnap"] = snum
                versions[-1]["firstTime"] = stime
                continue
            versions.append({
                "snap": snum,
                "firstSnap": snum,
                "time": stime,
                "firstTime": stime,
                "kind": node["kind"],
                "size": node["size"],
                "mtime": node["mtime"],
                "entryCount": node.get("entryCount", 0),
                "matchesLive": _nodes_equal(live_node, node) if live_node is not None else False,
                "description": str(r.get("description") or ""),
            })
            prev_node = node

        # Drop a trailing "deleted" entry that simply marks snapshots older than when the file was first created
        if versions and versions[-1]["kind"] == "deleted":
            versions.pop()

        print(json.dumps({
            "ok": True,
            "relPath": rel,
            "existsNow": live_node is not None,
            "liveKind": live_node["kind"] if live_node else "",
            "liveSize": live_node["size"] if live_node else 0,
            "liveMtime": live_node["mtime"] if live_node else 0,
            "versions": versions,
        }))
        return 0

    if sub == "restore":
        return _do_restore(ctx, rows, user, subvol, user_rel, live_home, args.snap, args.relpath, replace=False)

    print(json.dumps({"ok": False, "error": "unknown home verb %r" % sub}))
    return 2


def cmd_home_replace(ctx, args):
    need_root(ctx)
    try:
        user, subvol, user_rel, live_home = _home_roots(ctx)
    except Refused as rf:
        print(json.dumps({"ok": False, "error": rf.text}))
        return rf.code
    if not subvol or not os.access(ctx.snapper, os.X_OK):
        print(json.dumps({"ok": False, "error": "snapper config 'home' is not set up"}))
        return 4
    try:
        rows = _snapper_home_rows(ctx)
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1
    return _do_restore(ctx, rows, user, subvol, user_rel, live_home, args.snap, args.relpath, replace=True)


def _do_restore(ctx, rows, user, subvol, user_rel, live_home, raw_snap, raw_rel, replace):
    snum = str(raw_snap or "").strip().lstrip("#")
    if not snum.isdigit():
        print(json.dumps({"ok": False, "error": "snapshot number must be a positive integer"}))
        return 2
    row = next((r for r in rows if str(r["number"]) == snum), None)
    if not row:
        print(json.dumps({"ok": False, "error": "no /home snapshot #%s" % snum}))
        return 3
    try:
        rel = clean_relpath(raw_rel, allow_empty=False)
        shome = _snap_user_home(ctx, subvol, user_rel, snum)
        src_path = resolve_confined(shome, rel, create_parents=False)
    except Refused as rf:
        print(json.dumps({"ok": False, "error": rf.text}))
        return rf.code

    try:
        src_st = os.lstat(src_path)
    except FileNotFoundError:
        print(json.dumps({"ok": False, "error": "%s does not exist in /home snapshot #%s" % (rel, snum)}))
        return 3
    except OSError as e:
        print(json.dumps({"ok": False, "error": "cannot read snapshot file: %s" % e}))
        return 1
    if not (stat.S_ISREG(src_st.st_mode) or stat.S_ISDIR(src_st.st_mode)):
        print(json.dumps({"ok": False, "error": "only regular files and directories can be restored"}))
        return 4

    is_root = os.geteuid() == 0
    snap_time = backend_btrfs.parse_snapper_utc(row.get("date", ""))
    try:
        with backend_btrfs.operation(ctx, "create"):
            if not replace:
                dst_rel = _beside_relpath(live_home, rel, snap_time)
                dst_path = resolve_confined(live_home, dst_rel, create_parents=True, uid=user.pw_uid, gid=user.pw_gid)
                _copy_safe_node(src_path, dst_path, live_home, user.pw_uid, user.pw_gid, is_root)
                ctx.log_line("home restore beside #%s %s -> %s" % (snum, rel, dst_rel), backend="btrfs")
                ctx.touch_stamp()
                print(json.dumps({
                    "ok": True,
                    "mode": "beside",
                    "snap": snum,
                    "relPath": rel,
                    "restoredTo": dst_rel,
                }))
                return 0

            # Replace in-place: verify confinement first, then take a snapper -c home safety snapshot before overwriting
            dst_path = resolve_confined(live_home, rel, create_parents=True, uid=user.pw_uid, gid=user.pw_gid)
            if os.path.lexists(dst_path):
                dst_st = os.lstat(dst_path)
                if not (stat.S_ISREG(dst_st.st_mode) or stat.S_ISDIR(dst_st.st_mode) or stat.S_ISLNK(dst_st.st_mode)):
                    raise Refused("refusing to overwrite special file %s" % rel, code=4)

            desc = backend_btrfs._clean_ascii("Before restoring %s" % os.path.basename(rel))
            rc, out, err = _snapper_home_call(
                ctx,
                ["create", "--type", "single", "--print-number", "--cleanup-algorithm", "number",
                 "--description", desc, "--userdata", "lares=home-restore"],
            )
            if rc != 0:
                raise Failure("snapper", "could not take /home safety snapshot before replace: %s" % (err.strip()[:160] or "status %d" % rc))
            safety_snap = str(backend_btrfs._parse_created_number(out))

            parent_dir = os.path.dirname(dst_path)
            stage_path = os.path.join(parent_dir, ".lares-restore-%d-%s" % (os.getpid(), os.path.basename(dst_path)[:60]))
            backup_old = os.path.join(parent_dir, ".lares-old-%d-%s" % (os.getpid(), os.path.basename(dst_path)[:60]))
            shutil.rmtree(stage_path, ignore_errors=True) if os.path.isdir(stage_path) and not os.path.islink(stage_path) else (os.unlink(stage_path) if os.path.lexists(stage_path) else None)
            try:
                _copy_safe_node(src_path, stage_path, live_home, user.pw_uid, user.pw_gid, is_root)
                if os.path.isdir(dst_path) and not os.path.islink(dst_path):
                    os.rename(dst_path, backup_old)
                    try:
                        os.rename(stage_path, dst_path)
                    except Exception:
                        os.rename(backup_old, dst_path)
                        raise
                    shutil.rmtree(backup_old, ignore_errors=True)
                else:
                    if os.path.isdir(stage_path) and os.path.lexists(dst_path):
                        os.unlink(dst_path)
                    os.replace(stage_path, dst_path)
            finally:
                if os.path.lexists(stage_path):
                    if os.path.isdir(stage_path) and not os.path.islink(stage_path):
                        shutil.rmtree(stage_path, ignore_errors=True)
                    else:
                        os.unlink(stage_path)
            ctx.log_line("home replace #%s -> %s (safety #%s)" % (snum, rel, safety_snap), backend="btrfs")
            ctx.touch_stamp()
            print(json.dumps({
                "ok": True,
                "mode": "replace",
                "snap": snum,
                "safetySnap": safety_snap,
                "relPath": rel,
                "restoredTo": rel,
            }))
            return 0
    except Refused as rf:
        print(json.dumps({"ok": False, "error": rf.text}))
        return rf.code
    except Busy as b:
        print(json.dumps({"ok": False, "error": str(b)}))
        return 4
    except Failure as f:
        print(json.dumps({"ok": False, "error": f.text}))
        return 1

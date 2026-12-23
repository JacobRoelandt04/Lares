#!/usr/bin/env bash
# The btrfs snapshot backend and hook wrapper, proven WITHOUT root on a fake btrfs root with stateful snapper/btrfs/rsync stubs
# whose output shapes are verified against tools/dev/fixtures/btrfs_capture.json (docs/contracts/snapshots.md).
#
#   tools/dev/snapshot_btrfs_probe.sh                last line: SNAPSHOT_BTRFS RESULT PASS|FAIL
#   ARM=<name> tools/dev/snapshot_btrfs_probe.sh     a fault in a COPY of the tool; must end FAIL on the arm's own check
#   ARM=all tools/dev/snapshot_btrfs_probe.sh        every ARM; SNAPSHOT_BTRFS ARMS PASS when each failed as it must
#
# ARMs:
#   onerun       two transactions of one yay run create two pre snapshots     -> `yay.one.run` FAILS
#   nopostmove   a later transaction's post snapshot is not replaced          -> `yay.one.run` FAILS
#   keepcount    tidy deletes a kept or important snapshot                    -> `keep.delete.tidy` FAILS
#   skiptoken    the skip token in $XDG_RUNTIME_DIR/lares is ignored          -> `skiptoken.and.off` FAILS
#   offfile      /etc/lares/snapshot.off is ignored                           -> `skiptoken.and.off` FAILS
#   crashblocks  a crashed root tool blocks pacman in the hook wrapper        -> `wrapper.crash` FAILS
#   removalskip  restic snapshots a package removal                           -> `removal.btrfs.vs.restic` FAILS
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=SNAPSHOT_BTRFS

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in \
        "hookorder hook.order" \
        "onerun yay.one.run" \
        "nopostmove yay.one.run" \
        "keepcount keep.delete.tidy" \
        "skiptoken skiptoken.and.off" \
        "offfile skiptoken.and.off" \
        "crashblocks wrapper.crash" \
        "removalskip removal.btrfs.vs.restic" \
        "interruptedmiss interrupted.and.clean_prev" \
        "confignote config.backend.notes" \
        "shadowleak etc.files.diff.and.security" \
        "dir700leak etc.files.diff.and.security"
    do
        arm=${a% *}; chk=${a#* }
        res=$(ARM=$arm bash "$0" 2>&1)
        if printf '%s\n' "$res" | tail -1 | grep -q 'RESULT PASS'; then
            echo "  ARM $arm: PASSED (it must fail)"; bad=1
        elif ! printf '%s\n' "$res" | grep -qE "^SBP $chk FAIL"; then
            echo "  ARM $arm: failed, but not on its own check ($chk)"; bad=1
        else
            echo "  ARM $arm: failed as it must ($chk)"
        fi
    done
    [ "$bad" = 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
    echo "$NAME ARMS FAIL"; exit 1
fi
ARM=${ARM:-}

SB=${SANDBOX:-/tmp/lares-sbx-snap-b}
mkdir -p "$SB" || exit 1
W=$(mktemp -d "$SB/sbp.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

mkdir -p "$W/tools/shell" "$W/.examples/schema"
cp -a tools/snapshot tools/lib "$W/tools/"
cp -a tools/shell/lares-config-check.py "$W/tools/shell/"
cp -a .examples/schema/snapshots.schema.json "$W/.examples/schema/"
cp -a tools/dev/fixtures "$W/fixtures"
find "$W/tools" -name __pycache__ -prune -exec rm -rf {} +
SRC=$W/tools/snapshot/root

patch_file() {   # patch_file <file> <anchor> <replacement>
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
    hookorder)
        mv "$SRC/zzz-lares-snapshot-done.hook" "$SRC/zz-lares-snapshot-done.hook"
        ;;
    onerun)
        patch_file "$SRC/backend_btrfs.py" '        if run:
            recs, _, _ = read_records_and_counts(ctx)
            if any(r.get("run") == run for r in recs):
                raise Skip("run", "this update run already has its snapshot")' '        if False:
            pass'
        patch_file "$SRC/backend_btrfs.py" '        if run:
            existing, _, _ = read_records_and_counts(ctx)
            if any(r.get("run") == run for r in existing):
                raise Skip("run", "this update run already has its snapshot")' '        if False:
            pass'
        ;;
    nopostmove)
        patch_file "$SRC/backend_btrfs.py" '        if pre.get("post"):
            snapper_call(ctx, ["delete", str(pre["post"])])' '        if pre.get("post"):
            return 0'
        ;;
    keepcount)
        patch_file "$SRC/backend_btrfs.py" '        if i < keep_n or r["keep"] or r["short"] in protected:' '        if i < keep_n or r["short"] in protected:'
        ;;
    skiptoken)
        patch_file "$SRC/backend_btrfs.py" '        if skip_token(ctx, ctx.user()):' '        if False:'
        ;;
    offfile)
        patch_file "$SRC/backend_btrfs.py" '        if os.path.exists(ctx.p("/etc/lares/snapshot.off")) or not settings["enabled"]:' '        if not settings["enabled"]:'
        ;;
    crashblocks)
        patch_file "$SRC/hook" '    *) skip tool' '    *) exit "$rc" ;;
    9) skip tool'
        ;;
    removalskip)
        patch_file "$SRC/backend_restic.py" '        if is_remove_transaction(os.getpid(), ctx.p("/proc")):' '        if False:'
        ;;
    interruptedmiss)
        patch_file "$SRC/backend_btrfs.py" '    if alive is False:
        return True' '    if alive is False:
        return False'
        ;;
    confignote)
        patch_file "$W/tools/shell/lares-config-check.py" '        if name == "snapshots" and not lines:' '        if False:'
        ;;
    shadowleak)
        patch_file "$SRC/backend_btrfs.py" '    if not stat.S_ISREG(fst.st_mode) or (fst.st_mode & 0o004) == 0 or fst.st_size > ETC_DIFF_MAX_BYTES:' '    if not stat.S_ISREG(fst.st_mode) or fst.st_size > ETC_DIFF_MAX_BYTES:'
        ;;
    dir700leak)
        patch_file "$SRC/backend_btrfs.py" '        if not stat.S_ISDIR(dst.st_mode) or (dst.st_mode & 0o001) == 0:' '        if not stat.S_ISDIR(dst.st_mode):'
        ;;
    *)
        echo "unknown ARM $ARM"; exit 2
        ;;
esac

W=$W SRC=$SRC python3 -B - <<'PY'
import io
import json
import os
import pwd
import shutil
import stat
import subprocess
import sys
import time

W = os.environ["W"]
SRC = os.environ["SRC"]
TOOL = os.path.join(SRC, "lares-snapshot-root")
CLI = os.path.join(os.path.dirname(SRC), "lares-snapshot")
HOOK = os.path.join(SRC, "hook")
FIXTURE = os.path.join(W, "fixtures/btrfs_capture.json")
ME = pwd.getpwuid(os.getuid())

fails = []


def check(name, ok, detail=""):
    print("SBP %s %s%s" % (name, "PASS" if ok else "FAIL", "" if ok else "  " + str(detail)[:600]))
    if not ok:
        fails.append(name)


# ---- build stateful stubs matching btrfs_capture.json ----------------------------------------------------------------------------
BIN = os.path.join(W, "bin")
os.makedirs(BIN, exist_ok=True)

SNAPPER_STUB = r'''#!/usr/bin/env python3
import datetime, json, os, shutil, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
STATE_PATH = os.path.join(FR, ".stub_snapper.json")
LOG_PATH = os.path.join(FR, ".stub_calls.log")
ENV_PATH = os.path.join(FR, ".stub_env.json")

if FR:
    json.dump(dict(os.environ), open(ENV_PATH, "w"))
    with open(LOG_PATH, "a") as lf:
        lf.write("snapper " + " ".join(sys.argv[1:]) + "\n")

args = sys.argv[1:]
if "--version" in args:
    sys.stdout.write("snapper 0.13.2\nlibsnapper 8.2.0\nflags btrfs,bcachefs,lvm,ext4,xattrs,rollback,btrfs-quota,no-selinux\n")
    sys.exit(0)

utc = "--utc" in args
jsonout = "--jsonout" in args
# strip global flags
rest = []
i = 0
cfg = "root"
while i < len(args):
    a = args[i]
    if a in ("--no-dbus", "--utc", "--jsonout"):
        i += 1
    elif a in ("-c", "--config"):
        cfg = args[i + 1]
        i += 2
    else:
        rest.append(a)
        i += 1

if cfg != "root" or not os.path.isfile(os.path.join(FR, "etc/snapper/configs/root")):
    sys.stderr.write("Config 'root' not found.\n")
    sys.exit(1)

st = json.load(open(STATE_PATH))
rows = st["rows"]
verb = rest[0] if rest else ""

def copy_root_snapshot(num):
    dst = os.path.join(FR, ".snapshots", str(num), "snapshot")
    os.makedirs(dst, exist_ok=True)
    for sub in ("var/lib/pacman/local", ".bootbackup", "etc"):
        s = os.path.join(FR, sub)
        d = os.path.join(dst, sub)
        if os.path.isdir(s):
            os.makedirs(os.path.dirname(d), exist_ok=True)
            shutil.copytree(s, d, dirs_exist_ok=True)

if verb == "list":
    if jsonout:
        sys.stdout.write(json.dumps({"root": rows}, indent=2) + "\n")
    sys.exit(0)

if verb == "create":
    stype = "single"
    pre_num = None
    print_num = False
    cleanup = ""
    desc = ""
    ud = {}
    j = 1
    while j < len(rest):
        a = rest[j]
        if a in ("-t", "--type"):
            stype = rest[j + 1]; j += 2
        elif a == "--pre-number":
            pre_num = int(rest[j + 1]); j += 2
        elif a in ("-p", "--print-number"):
            print_num = True; j += 1
        elif a in ("-c", "--cleanup-algorithm"):
            cleanup = rest[j + 1]; j += 2
        elif a in ("-d", "--description"):
            desc = rest[j + 1]; j += 2
        elif a in ("-u", "--userdata"):
            raw_ud = rest[j + 1]; j += 2
            for item in raw_ud.split(","):
                if "=" in item:
                    k, v = item.split("=", 1)
                    if k and v:
                        ud[k] = v
        else:
            j += 1
    st["next_num"] += 1
    num = st["next_num"]
    ts = datetime.datetime.fromtimestamp(st["clock"], tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    st["clock"] += 10
    rows.append({
        "subvolume": "/",
        "number": num,
        "default": False,
        "active": False,
        "type": stype,
        "pre-number": pre_num,
        "date": ts,
        "user": "root",
        "used-space": None,
        "cleanup": cleanup,
        "description": desc,
        "userdata": ud if ud else None,
    })
    copy_root_snapshot(num)
    json.dump(st, open(STATE_PATH, "w"))
    if print_num:
        sys.stdout.write("%d\n" % num)
    sys.exit(0)

if verb == "modify":
    new_desc = None
    ud_patch = {}
    nums = []
    j = 1
    while j < len(rest):
        a = rest[j]
        if a in ("-d", "--description"):
            new_desc = rest[j + 1]; j += 2
        elif a in ("-u", "--userdata"):
            raw_ud = rest[j + 1]; j += 2
            for item in raw_ud.split(","):
                if "=" in item:
                    k, v = item.split("=", 1)
                    if k:
                        ud_patch[k] = v
        else:
            nums.append(int(a)); j += 1
    by_num = {r["number"]: r for r in rows}
    for n in nums:
        if n not in by_num or n == 0:
            sys.stderr.write("Snapshot '%d' not found.\n" % n)
            sys.exit(1)
        row = by_num[n]
        if new_desc is not None:
            row["description"] = new_desc
        cur = dict(row["userdata"] or {})
        for k, v in ud_patch.items():
            if v == "":
                cur.pop(k, None)
            else:
                cur[k] = v
        row["userdata"] = cur if cur else None
    json.dump(st, open(STATE_PATH, "w"))
    sys.exit(0)

if verb == "delete":
    nums = [int(x) for x in rest[1:]]
    have = {r["number"] for r in rows}
    for n in nums:
        if n not in have or n == 0:
            sys.stderr.write("Snapshot '%d' not found.\n" % n)
            sys.exit(1)
    st["rows"] = [r for r in rows if r["number"] not in set(nums)]
    for n in nums:
        shutil.rmtree(os.path.join(FR, ".snapshots", str(n)), ignore_errors=True)
    json.dump(st, open(STATE_PATH, "w"))
    sys.exit(0)

sys.stderr.write("unknown snapper verb %r\n" % verb)
sys.exit(2)
'''

BTRFS_STUB = r'''#!/usr/bin/env python3
import json, os, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
STATE_PATH = os.path.join(FR, ".stub_btrfs.json")
args = sys.argv[1:]
if "--format" in args and "subvolume" in args and "list" in args:
    sys.stderr.write("ERROR: output format json is unsupported for this command\n")
    sys.exit(1)
st = json.load(open(STATE_PATH))
if args[:2] == ["inspect-internal", "rootid"]:
    target = args[2] if len(args) > 2 else "/"
    bname = os.path.basename(target.rstrip("/"))
    for s in st["subvolumes"]:
        if s["path"] == bname:
            sys.stdout.write("%d\n" % s["id"])
            sys.exit(0)
    sys.stdout.write("%d\n" % st["running_id"])
    sys.exit(0)
if args[:2] == ["subvolume", "list"]:
    for s in st["subvolumes"]:
        sys.stdout.write("ID %d gen 528 top level 5 path %s\n" % (s["id"], s["path"]))
    sys.exit(0)
if args[:2] == ["subvolume", "delete"]:
    target = args[-1].rstrip("/")
    bname = os.path.basename(target)
    st["subvolumes"] = [s for s in st["subvolumes"] if s["path"] != bname]
    json.dump(st, open(STATE_PATH, "w"))
    import shutil as _sh
    _sh.rmtree(target, ignore_errors=True)
    sys.exit(0)
sys.stderr.write("unsupported btrfs args: %r\n" % (args,))
sys.exit(1)
'''

RSYNC_STUB = r'''#!/usr/bin/env python3
import os, shutil, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
if FR:
    with open(os.path.join(FR, ".stub_calls.log"), "a") as lf:
        lf.write("rsync " + " ".join(sys.argv[1:]) + "\n")
args = [a for a in sys.argv[1:] if not a.startswith("-")]
src, dst = args[0].rstrip("/"), args[1].rstrip("/")
os.makedirs(dst, exist_ok=True)
for name in list(os.listdir(dst)):
    p = os.path.join(dst, name)
    shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.unlink(p)
for name in os.listdir(src):
    sp, dp = os.path.join(src, name), os.path.join(dst, name)
    if os.path.isdir(sp) and not os.path.islink(sp):
        shutil.copytree(sp, dp)
    else:
        shutil.copy2(sp, dp)
'''

for fn, content in (("snapper", SNAPPER_STUB), ("btrfs", BTRFS_STUB), ("rsync", RSYNC_STUB)):
    p = os.path.join(BIN, fn)
    open(p, "w").write(content)
    os.chmod(p, 0o755)


def make_btrfs_world(name, config=None):
    fr = os.path.join(W, name)
    shutil.rmtree(fr, ignore_errors=True)
    for d in (
        "etc/snapper/configs",
        "etc/lares",
        "var/lib/pacman/local",
        "var/log",
        "run/lares",
        "boot/EFI/Linux",
        ".bootbackup/EFI/Linux",
        ".snapshots",
        "usr/bin",
        "usr/local/lib/lares/snapshot",
    ):
        os.makedirs(os.path.join(fr, d), exist_ok=True)
    open(os.path.join(fr, "etc/snapper/configs/root"), "w").write('SUBVOLUME="/"\nFSTYPE="btrfs"\nALLOW_USERS=""\nTIMELINE_CREATE="yes"\n')
    open(os.path.join(fr, "usr/local/lib/lares/snapshot/user"), "w").write(ME.pw_name + "\n")
    open(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), "w").write("#!/bin/sh\n")
    os.chmod(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
    # systemd-run stub inside fake root
    sr = os.path.join(fr, "usr/bin/systemd-run")
    open(sr, "w").write('#!/bin/sh\necho "systemd-run $*" >> "%s/.stub_calls.log"\n' % fr)
    os.chmod(sr, 0o755)
    py_link = os.path.join(fr, "usr/bin/python3")
    if not os.path.exists(py_link):
        os.symlink(sys.executable, py_link)

    # mountinfo matching real machine flat layout from btrfs_capture.json
    mi = (
        "45 1 0:38 /@ / rw,noatime shared:1 - btrfs /dev/mapper/cryptroot rw,subvolid=256,subvol=/@\n"
        "39 45 0:38 /@snapshots /.snapshots rw,noatime shared:2 - btrfs /dev/mapper/cryptroot rw,subvolid=258,subvol=/@snapshots\n"
        "42 45 0:38 /@home /home rw,noatime shared:3 - btrfs /dev/mapper/cryptroot rw,subvolid=257,subvol=/@home\n"
        "167 42 0:38 /@home_snapshots /home/.snapshots rw,noatime shared:4 - btrfs /dev/mapper/cryptroot rw,subvolid=259,subvol=/@home_snapshots\n"
        "163 45 0:38 /@var_log /var/log rw,noatime shared:5 - btrfs /dev/mapper/cryptroot rw,subvolid=260,subvol=/@var_log\n"
        "56 45 0:38 /@pkg /var/cache/pacman/pkg rw,noatime shared:6 - btrfs /dev/mapper/cryptroot rw,subvolid=261,subvol=/@pkg\n"
        "66 45 0:38 /@ollama /var/lib/ollama rw,noatime shared:7 - btrfs /dev/mapper/cryptroot rw,subvolid=262,subvol=/@ollama\n"
        "55 45 0:38 /@swap /swap rw,noatime shared:8 - btrfs /dev/mapper/cryptroot rw,subvolid=263,subvol=/@swap\n"
        "175 45 259:1 / /boot rw,relatime shared:9 - vfat /dev/nvme0n1p1 rw\n"
    )
    os.makedirs(os.path.join(fr, "proc/self"), exist_ok=True)
    open(os.path.join(fr, "proc/self/mountinfo"), "w").write(mi)

    json.dump({
        "running_id": 256,
        "subvolumes": [
            {"id": 256, "path": "@"},
            {"id": 257, "path": "@home"},
            {"id": 258, "path": "@snapshots"},
            {"id": 259, "path": "@home_snapshots"},
            {"id": 260, "path": "@var_log"},
            {"id": 261, "path": "@pkg"},
            {"id": 262, "path": "@ollama"},
            {"id": 263, "path": "@swap"},
        ],
    }, open(os.path.join(fr, ".stub_btrfs.json"), "w"))

    json.dump({
        "next_num": 3,
        "clock": 1796750000,
        "rows": [
            {"subvolume": "/", "number": 0, "default": False, "active": False, "type": "single", "pre-number": None,
             "date": "", "user": "root", "used-space": None, "cleanup": "", "description": "current", "userdata": None},
            {"subvolume": "/", "number": 1, "default": False, "active": False, "type": "single", "pre-number": None,
             "date": "2026-12-08 14:00:00", "user": "root", "used-space": None, "cleanup": "timeline", "description": "timeline", "userdata": None},
            {"subvolume": "/", "number": 2, "default": False, "active": False, "type": "single", "pre-number": None,
             "date": "2026-12-08 15:00:00", "user": "root", "used-space": None, "cleanup": "timeline", "description": "timeline", "userdata": None},
            {"subvolume": "/", "number": 3, "default": False, "active": False, "type": "single", "pre-number": None,
             "date": "2026-12-08 16:00:00", "user": "root", "used-space": None, "cleanup": "number", "description": "manual-cli", "userdata": None},
        ],
    }, open(os.path.join(fr, ".stub_snapper.json"), "w"))

    open(os.path.join(fr, "boot/EFI/Linux/arch-linux.efi"), "w").write("uki-v1")
    open(os.path.join(fr, ".bootbackup/EFI/Linux/arch-linux.efi"), "w").write("uki-v0")

    cfg_dir = os.path.join(fr + ME.pw_dir, ".config/quickshell/config")
    os.makedirs(cfg_dir, exist_ok=True)
    cfg = dict({"minFreeGB": 1}, **(config or {}))
    json.dump(cfg, open(os.path.join(cfg_dir, "snapshots.jsonc"), "w"))
    return fr


def set_pkgs(fr, mapping):
    loc = os.path.join(fr, "var/lib/pacman/local")
    shutil.rmtree(loc, ignore_errors=True)
    os.makedirs(loc, exist_ok=True)
    for n, v in mapping.items():
        d = os.path.join(loc, "%s-%s" % (n, v))
        os.makedirs(d, exist_ok=True)
        open(os.path.join(d, "desc"), "w").write("%%NAME%%\n%s\n\n%%VERSION%%\n%s\n" % (n, v))


def set_proc_chain(fr, chain, cmdlines=None):
    """chain = [(pid, comm, ppid, starttime), ...], linking os.getpid() -> last entry -> ... -> 1."""
    proc = os.path.join(fr, "proc")
    for e in list(os.listdir(proc)):
        if e.isdigit():
            shutil.rmtree(os.path.join(proc, e), ignore_errors=True)
    cmdlines = cmdlines or {}
    for pid, comm, ppid, st in chain:
        d = os.path.join(proc, str(pid))
        os.makedirs(d, exist_ok=True)
        open(os.path.join(d, "stat"), "w").write("%d (%s) S %d %s %d %s\n" % (pid, comm, ppid, " ".join(["0"] * 17), st, " ".join(["0"] * 10)))
        argv = cmdlines.get(pid, [comm])
        open(os.path.join(d, "cmdline"), "wb").write(b"\0".join(a.encode() for a in argv) + b"\0")
    # Note: run_tool spawns a child python whose PID is unknown beforehand; its PPID is os.getpid()!
    # So we give os.getpid() a fake /proc entry parented to chain[-1][0], AND in run_tool we also write child's own /proc entry if needed.
    # Even simpler: snaprules.run_id(os.getpid(), proc) starts at the child's PID; if we run via a wrapper or import in-process for hook_pre/done,
    # os.getpid() IS known! Let's link os.getpid() to chain[-1][0] for in-process calls AND use a tiny python launcher that writes its own pid entry!


LAUNCHER = os.path.join(W, "launch_with_proc.py")
open(LAUNCHER, "w").write(r'''#!/usr/bin/env python3
import os, sys
fr = os.environ.get("FAKE_PROC_ROOT")
parent_pid = os.environ.get("FAKE_PROC_PARENT")
if fr and parent_pid:
    d = os.path.join(fr, "proc", str(os.getpid()))
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "stat"), "w").write("%d (python3) S %s %s 9999 %s\n" % (os.getpid(), parent_pid, " ".join(["0"] * 17), " ".join(["0"] * 10)))
    open(os.path.join(d, "cmdline"), "wb").write(b"python3\0")
os.execv(sys.argv[1], sys.argv[1:])
''')
os.chmod(LAUNCHER, 0o755)


def run_tool(fr, args, stdin_text="", extra_env=None, parent_pid=None):
    cmd = [
        sys.executable, "-B", TOOL,
        "--root", fr,
        "--snapper", os.path.join(BIN, "snapper"),
        "--btrfs", os.path.join(BIN, "btrfs"),
        "--rsync", os.path.join(BIN, "rsync"),
    ] + list(args)
    env = dict(os.environ, LARES_SNAPSHOT_TEST_UNIT="1", LEAK_TEST_VAR="must_not_leak")
    if extra_env:
        env.update(extra_env)
    if parent_pid is not None:
        cmd = [sys.executable, "-B", LAUNCHER] + cmd
        env["FAKE_PROC_ROOT"] = fr
        env["FAKE_PROC_PARENT"] = str(parent_pid)
    r = subprocess.run(cmd, input=stdin_text, capture_output=True, text=True, env=env, timeout=30)
    return r.returncode, r.stdout, r.stderr


# 0. Verify pacman hook filenames and ordering (zzz-lares-snapshot-done.hook sorts after zz-sbctl.hook and zz-sc-bootbackup.hook)
hook_files = sorted(f for f in os.listdir(SRC) if f.endswith(".hook"))
done_hooks = [f for f in hook_files if "done" in f]
pre_text = open(os.path.join(SRC, "00-lares-snapshot.hook")).read()
check("hook.order",
      done_hooks == ["zzz-lares-snapshot-done.hook"]
      and done_hooks[0] > "zz-sbctl.hook"
      and done_hooks[0] > "zz-sc-bootbackup.hook"
      and "Operation = Remove" in pre_text,
      (hook_files, done_hooks))

# 1. Verify capture fixture exists and matches our stub's schema
cap = json.load(open(FIXTURE))
step_by_label = {s["label"]: s for s in cap["steps"]}
cap_list = json.loads(step_by_label["snapper --jsonout list (after modify keep=)"]["stdout"])
want_keys = set(cap_list["root"][0].keys())
fr0 = make_btrfs_world("w0", config={"rule": {"minPackages": 20}, "prime": False, "keep": 2, "keepImportant": 2})
set_pkgs(fr0, {"linux": "7.3.6-arch1-1", "mesa": "25.0.1-1", "ripgrep": "14.1.0-1", "htop": "3.3.0-1"})
stub_rows = json.load(open(os.path.join(fr0, ".stub_snapper.json")))["rows"]
check("capture.fixture", set(stub_rows[0].keys()) == want_keys and "Snapshot '999999' not found." in step_by_label["snapper --jsonout delete 999999 (non-existent error shape)"]["stderr"],
      (set(stub_rows[0].keys()), want_keys))

# 2. Detection & status
rc, out, err = run_tool(fr0, ["status"])
st = json.loads(out)
check("detect.status", rc == 0 and st["backend"] == "btrfs" and st["repo"] is True
      and st["snapper"] == {"version": "0.13.2", "config": "root", "otherCount": 3, "timelineCount": 2}
      and st["excludedSubvolumes"] == ["@home", "@var_log", "@pkg", "@ollama", "@swap"]
      and st["rollback"]["pending"] is False
      and any("minPackages" in p for p in st["problems"]) and any("prime" in p for p in st["problems"]), st)

# Non-btrfs root forced to backend="btrfs" -> repo false + problem
fr_ext4 = make_btrfs_world("w_ext4", config={"backend": "btrfs"})
open(os.path.join(fr_ext4, "proc/self/mountinfo"), "w").write("45 1 8:2 / / rw - ext4 /dev/sda2 rw\n")
_, out_ext4, _ = run_tool(fr_ext4, ["status"])
st_ext4 = json.loads(out_ext4)
check("detect.nonbtrfs.refused", st_ext4["backend"] == "btrfs" and st_ext4["repo"] is False and any("ext4" in p for p in st_ext4["problems"]), st_ext4)

# 3. Clean environment passed to snapper
seen_env = json.load(open(os.path.join(fr0, ".stub_env.json")))
check("env.clean", "LEAK_TEST_VAR" not in seen_env and seen_env.get("LC_ALL") == "C" and seen_env.get("PATH") == "/usr/bin:/bin", seen_env)

# 4. Single non-critical package transaction on btrfs -> pre + post, ESP copied BEFORE post snapshot
set_proc_chain(fr0, [(100, "bash", 1, 1000), (200, "pacman", 100, 2000)], {200: ["pacman", "-S", "ripgrep"]})
open(os.path.join(fr0, ".stub_calls.log"), "w").close()
rc, out, err = run_tool(fr0, ["hook", "pre"], stdin_text="ripgrep\n", parent_pid=200)
pre_lines = out.splitlines()
check("hook.single.pkg", rc == 0 and pre_lines[0] == "lares-snapshot: start 1 package"
      and pre_lines[-1].startswith("lares-snapshot: done 4 added=0 seconds=")
      and not any("progress" in l for l in pre_lines)
      and os.path.isfile(os.path.join(fr0, "run/lares/snapshot.stamp")), pre_lines)

# Simulate pacman upgrading ripgrep and writing a new signed UKI into /boot
set_pkgs(fr0, {"linux": "7.3.6-arch1-1", "mesa": "25.0.1-1", "ripgrep": "14.1.1-1", "htop": "3.3.0-1"})
open(os.path.join(fr0, "boot/EFI/Linux/arch-linux.efi"), "w").write("uki-signed-after-pass1")
rc, out_done, _ = run_tool(fr0, ["hook", "done"], parent_pid=200)
calls = open(os.path.join(fr0, ".stub_calls.log")).read().splitlines()
rsync_idx = next((i for i, c in enumerate(calls) if c.startswith("rsync ")), -1)
post_idx = next((i for i, c in enumerate(calls) if "create" in c and "--type post" in c), -1)
_, list_out, _ = run_tool(fr0, ["list"])
recs = json.loads(list_out)["records"]
post_uki = open(os.path.join(fr0, ".snapshots/5/snapshot/.bootbackup/EFI/Linux/arch-linux.efi")).read()
check("hook.done.esp.order", rc == 0 and out_done == "" and 0 <= rsync_idx < post_idx
      and post_uki == "uki-signed-after-pass1"
      and len(recs) == 1 and recs[0]["short"] == "4" and recs[0]["post"] == 5 and recs[0]["state"] == "done"
      and recs[0]["changed"] == [{"name": "ripgrep", "from": "14.1.0-1", "to": "14.1.1-1"}],
      (calls, recs, post_uki))

# 5. Multi-pass yay run: repo pass + AUR pass -> ONE pre snapshot, post moved to span the whole run
set_proc_chain(
    fr0,
    [(100, "bash", 1, 1000), (300, "yay", 100, 3000), (301, "sudo", 300, 3010), (302, "pacman", 301, 3020)],
    {300: ["yay", "-Syu"], 302: ["pacman", "-S", "--", "mesa"]},
)
rc1, out1, _ = run_tool(fr0, ["hook", "pre"], stdin_text="mesa\n", parent_pid=302)
set_pkgs(fr0, {"linux": "7.3.6-arch1-1", "mesa": "25.0.2-1", "ripgrep": "14.1.1-1", "htop": "3.3.0-1"})
run_tool(fr0, ["hook", "done"], parent_pid=302)

# Second pass of the SAME yay run (300:3000): installs quickshell-git from AUR
set_proc_chain(
    fr0,
    [(100, "bash", 1, 1000), (300, "yay", 100, 3000), (305, "sudo", 300, 3050), (306, "pacman", 305, 3060)],
    {300: ["yay", "-Syu"], 306: ["pacman", "-U", "--", "/tmp/quickshell-git-0.2.1-1-x86_64.pkg.tar.zst"]},
)
rc2, out2, _ = run_tool(fr0, ["hook", "pre"], stdin_text="quickshell-git\n", parent_pid=306)
set_pkgs(fr0, {"linux": "7.3.6-arch1-1", "mesa": "25.0.2-1", "ripgrep": "14.1.1-1", "htop": "3.3.0-1", "quickshell-git": "0.2.1-1"})
open(os.path.join(fr0, "boot/EFI/Linux/arch-linux.efi"), "w").write("uki-after-aur-pass")
run_tool(fr0, ["hook", "done"], parent_pid=306)

_, list_out, _ = run_tool(fr0, ["list"])
recs = json.loads(list_out)["records"]
yay_recs = [r for r in recs if r["run"] == "300:3000"]
raw_nums = [r["number"] for r in json.load(open(os.path.join(fr0, ".stub_snapper.json")))["rows"]]
check("yay.one.run",
      rc1 == 0 and rc2 == 0 and out2.strip().startswith("lares-snapshot: skip run ")
      and len(yay_recs) == 1
      and yay_recs[0]["short"] == "6"
      and yay_recs[0]["post"] == 8
      and 7 not in raw_nums  # earlier post #7 was deleted and replaced by #8!
      and yay_recs[0]["important"] is True
      and set(yay_recs[0]["critical"]) == {"mesa", "quickshell-git"}
      and yay_recs[0]["changed"] == [
          {"name": "mesa", "from": "25.0.1-1", "to": "25.0.2-1"},
          {"name": "quickshell-git", "from": None, "to": "0.2.1-1"},
      ],
      (out2, yay_recs, raw_nums))

# 6. Package removal: btrfs snapshots it; restic skips it (`skip small`)
set_proc_chain(fr0, [(100, "bash", 1, 1000), (400, "pacman", 100, 4000)], {400: ["pacman", "-Rns", "htop"]})
rc_rm, out_rm, _ = run_tool(fr0, ["hook", "pre"], stdin_text="htop\n", parent_pid=400)
set_pkgs(fr0, {"linux": "7.3.6-arch1-1", "mesa": "25.0.2-1", "ripgrep": "14.1.1-1", "quickshell-git": "0.2.1-1"})
run_tool(fr0, ["hook", "done"], parent_pid=400)
_, list_out, _ = run_tool(fr0, ["list"])
rm_rec = json.loads(list_out)["records"][0]

# Now test restic backend on a removal of a CRITICAL package (`linux`) -> must emit `skip small` and not touch restic!
fr_restic = make_btrfs_world("w_restic_rm", config={"backend": "restic"})
os.makedirs(os.path.join(fr_restic, ".lares-snapshots/repo"), exist_ok=True)
open(os.path.join(fr_restic, ".lares-snapshots/repo/config"), "w").write("fake")
set_proc_chain(fr_restic, [(100, "bash", 1, 1000), (410, "pacman", 100, 4100)], {410: ["pacman", "-Rns", "linux"]})
rc_rrm, out_rrm, _ = run_tool(fr_restic, ["hook", "pre"], stdin_text="linux\n", parent_pid=410)
check("removal.btrfs.vs.restic",
      rc_rm == 0 and "lares-snapshot: done " in out_rm
      and rm_rec["changed"] == [{"name": "htop", "from": "3.3.0-1", "to": None}]
      and rc_rrm == 0 and out_rrm.strip().startswith("lares-snapshot: skip small "),
      (out_rm, rm_rec, out_rrm))

# 7. Skip token and /etc/lares/snapshot.off
tok_dir = os.path.join(fr0, "run/user/%d/lares" % ME.pw_uid)
os.makedirs(tok_dir, exist_ok=True)
tok = os.path.join(tok_dir, "snapshot-skip")
open(tok, "w").write("1\n")
set_proc_chain(fr0, [(100, "bash", 1, 1000), (500, "pacman", 100, 5000)], {500: ["pacman", "-S", "ripgrep"]})
rc_sk, out_sk, _ = run_tool(fr0, ["hook", "pre"], stdin_text="ripgrep\n", parent_pid=500)
os.unlink(tok)

off_file = os.path.join(fr0, "etc/lares/snapshot.off")
open(off_file, "w").write("")
rc_off, out_off, _ = run_tool(fr0, ["hook", "pre"], stdin_text="ripgrep\n", parent_pid=500)
os.unlink(off_file)
check("skiptoken.and.off",
      rc_sk == 0 and out_sk.strip().startswith("lares-snapshot: skip asked ")
      and rc_off == 0 and out_off.strip().startswith("lares-snapshot: skip off "),
      (out_sk, out_off))

# 8. Hook wrapper on btrfs: missing snapper -> skip tool, missing config -> skip repo, tool crash -> skip tool (rc=0), exit 1 -> blocks pacman (rc=1)
wrap_dir = os.path.join(W, "wrap")
os.makedirs(wrap_dir, exist_ok=True)


def run_btrfs_wrapper(mode, tool_rc=0, has_snapper=True, has_cfg=True):
    wd = os.path.join(wrap_dir, "case")
    shutil.rmtree(wd, ignore_errors=True)
    for d in ("lib", "etc", "bin"):
        os.makedirs(os.path.join(wd, d))
    t = os.path.join(wd, "lib/lares-snapshot-root")
    open(t, "w").write('#!/bin/sh\ncat > /dev/null\n[ "${TOOL_RC:-0}" = 1 ] && echo "lares-snapshot: failed space full"\nexit "${TOOL_RC:-0}"\n')
    os.chmod(t, 0o755)
    py = os.path.join(wd, "bin/py")
    open(py, "w").write('#!/bin/sh\nshift; exec "$@"\n')
    os.chmod(py, 0o755)
    det = os.path.join(wd, "bin/detect")
    open(det, "w").write('#!/bin/sh\nexit 1\n')
    os.chmod(det, 0o755)
    snp = os.path.join(wd, "bin/snapper")
    if has_snapper:
        open(snp, "w").write('#!/bin/sh\nexit 0\n')
        os.chmod(snp, 0o755)
    cfg = os.path.join(wd, "etc/root")
    if has_cfg:
        open(cfg, "w").write("SUBVOLUME=/\n")
    hw = open(HOOK).read()
    reps = {
        "LIB=/usr/local/lib/lares/snapshot": "LIB=%s/lib" % wd,
        "STATE=/.lares-snapshots": "STATE=%s/nostate" % wd,
        "OFF=/etc/lares/snapshot.off": "OFF=%s/etc/off" % wd,
        "PY=/usr/bin/python3": "PY=%s" % py,
        "SNAPPER=/usr/bin/snapper": "SNAPPER=%s" % snp,
        "SNAPCFG=/etc/snapper/configs/root": "SNAPCFG=%s" % cfg,
        "DETECT=/usr/bin/systemd-detect-virt": "DETECT=%s" % det,
    }
    for k, v in reps.items():
        hw = hw.replace(k, v)
    hp = os.path.join(wd, "hook")
    open(hp, "w").write(hw)
    os.chmod(hp, 0o755)
    r = subprocess.run(["sh", hp, mode], input="linux\nmesa\n", capture_output=True, text=True,
                       env={"PATH": "/usr/bin:/bin", "LARES_HOOK_FSTYPE": "btrfs", "TOOL_RC": str(tool_rc)})
    return r.returncode, r.stdout.strip()


rc_ns, out_ns = run_btrfs_wrapper("pre", has_snapper=False)
rc_nc, out_nc = run_btrfs_wrapper("pre", has_cfg=False)
rc_cr, out_cr = run_btrfs_wrapper("pre", tool_rc=70)
rc_f1, out_f1 = run_btrfs_wrapper("pre", tool_rc=1)
check("wrapper.crash",
      rc_ns == 0 and out_ns.startswith("lares-snapshot: skip tool ")
      and rc_nc == 0 and out_nc.startswith("lares-snapshot: skip repo ")
      and rc_cr == 0 and out_cr.startswith("lares-snapshot: skip tool ")
      and rc_f1 == 1 and "failed space" in out_f1,
      (rc_ns, out_ns, rc_nc, out_nc, rc_cr, out_cr, rc_f1, out_f1))

# 9. Keep, delete & tidy (keep=2, keepImportant=2, keep=yes, timeline untouched)
# Current Lares records in fr0: #4 (plain update, post 5), #6 (important yay update, post 8), #9 (plain removal, post 10).
# Add:
#   - manual #11 (marked keep=yes)
#   - important update #12 (linux, post 13)
#   - important update #14 (systemd, post 15)
#   - plain manual #16
#   - plain manual #17
run_tool(fr0, ["create", "--note", "Before experiment"])  # #11
rc_k, out_k, _ = run_tool(fr0, ["keep", "11", "on"])
rc_dk, out_dk, _ = run_tool(fr0, ["delete", "11"])  # must be refused (4)!

for idx, pkg in enumerate(("linux", "systemd"), start=1):
    pid = 600 + idx
    set_proc_chain(fr0, [(100, "bash", 1, 1000), (pid, "pacman", 100, 6000 + idx)], {pid: ["pacman", "-S", pkg]})
    run_tool(fr0, ["hook", "pre"], stdin_text=pkg + "\n", parent_pid=pid)
    run_tool(fr0, ["hook", "done"], parent_pid=pid)

run_tool(fr0, ["create", "--note", "Newest minus one"])   # #16
run_tool(fr0, ["create", "--note", "Newest manual"])      # #17

# With keep=2, keepImportant=2:
#   newest 2: #17, #16 stay
#   kept (keep=yes): #11 stays
#   older important (up to 2): #14 (+post 15) and #12 (+post 13) stay; older important #6 (+post 8) is the 3rd older important -> deleted!
#   older plain: #9 (+post 10) and #4 (+post 5) -> deleted!
#   timeline/non-Lares (#1, #2, #3) -> untouched!
rc_td, _, _ = run_tool(fr0, ["tidy"])
_, list_after, _ = run_tool(fr0, ["list"])
kept_shorts = [r["short"] for r in json.loads(list_after)["records"]]
raw_after = {r["number"] for r in json.load(open(os.path.join(fr0, ".stub_snapper.json")))["rows"]}

# Also verify keep off + delete deletes pre+post
rc_koff, _, _ = run_tool(fr0, ["keep", "12", "off"])
rc_del12, _, _ = run_tool(fr0, ["delete", "12"])
raw_after_del = {r["number"] for r in json.load(open(os.path.join(fr0, ".stub_snapper.json")))["rows"]}

check("keep.delete.tidy",
      rc_k == 0 and rc_dk == 4 and rc_td == 0
      and kept_shorts == ["17", "16", "14", "12", "11"]
      and {1, 2, 3}.issubset(raw_after)  # timeline/CLI snapshots untouched!
      and not ({4, 5, 6, 8, 9, 10} & raw_after)  # paired posts deleted with their pres!
      and rc_del12 == 0 and 12 not in raw_after_del and 13 not in raw_after_del,
      (rc_k, rc_dk, rc_td, kept_shorts, sorted(raw_after), sorted(raw_after_del)))

# 10. Free space guard (`minFreeGB`)
fr_full = make_btrfs_world("w_full", config={"minFreeGB": 500})
set_proc_chain(fr_full, [(100, "bash", 1, 1000), (700, "pacman", 100, 7000)], {700: ["pacman", "-S", "ripgrep"]})
rc_sp, out_sp, _ = run_tool(fr_full, ["hook", "pre"], stdin_text="ripgrep\n", parent_pid=700,
                            extra_env={"LARES_SNAPSHOT_TEST_UNIT": str(1000 ** 4)})
check("space.guard", rc_sp == 1 and "lares-snapshot: failed space " in out_sp, (rc_sp, out_sp))

# 11. User CLI (`lares-snapshot`) on btrfs: status, list, show, plan/undo-plan, rollback (confirm + --cancel), files (refused 4), rescue, offsite
set_proc_chain(fr0, [])
pkcheck_stub = os.path.join(BIN, "pkcheck")
open(pkcheck_stub, "w").write('#!/bin/sh\necho "pkcheck $*" >> "$LARES_PK_LOG"\nexit "${PKCHECK_RC:-0}"\n')
os.chmod(pkcheck_stub, 0o755)

pkexec_stub = os.path.join(BIN, "pkexec")
open(pkexec_stub, "w").write('#!/bin/sh\necho "pkexec $*" >> "$LARES_PK_LOG"\nshift\nexec "%s" -B "%s" "$@"\n' % (sys.executable, TOOL))
os.chmod(pkexec_stub, 0o755)

# Put real python script at fake root's TOOL path so os.path.exists(TOOL) is True
shutil.copy2(TOOL, os.path.join(fr0, "usr/local/lib/lares/snapshot/lares-snapshot-root"))
os.chmod(os.path.join(fr0, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)

pk_log = os.path.join(fr0, ".pk.log")
open(pk_log, "w").close()
cli_tool_args = "--root %s --snapper %s --btrfs %s --rsync %s" % (
    fr0, os.path.join(BIN, "snapper"), os.path.join(BIN, "btrfs"), os.path.join(BIN, "rsync")
)
cli_env = dict(
    os.environ,
    LARES_SNAPSHOT_ROOT=fr0,
    LARES_SNAPSHOT_PKCHECK=pkcheck_stub,
    LARES_SNAPSHOT_PKEXEC=pkexec_stub,
    LARES_SNAPSHOT_TOOL_ARGS=cli_tool_args,
    LARES_PK_LOG=pk_log,
    LARES_SNAPSHOT_TEST_UNIT="1",
)

def run_cli(argv, stdin_text="", extra=None):
    e = dict(cli_env, **(extra or {}))
    r = subprocess.run([sys.executable, "-B", CLI] + list(argv), input=stdin_text, capture_output=True, text=True, env=e, timeout=20)
    return r.returncode, r.stdout, r.stderr

rc_cs, out_cs, _ = run_cli(["status"])
rc_cl, out_cl, _ = run_cli(["list", "--json"])
rc_csh, out_csh, _ = run_cli(["show", "#17"])
rc_cp, out_cp, _ = run_cli(["plan", "17", "--json"])
rc_cup, out_cup, _ = run_cli(["undo-plan", "17", "--json"])
rc_cf, out_cf, err_cf = run_cli(["files", "17"])
rc_cr, out_cr, _ = run_cli(["rescue", "status"])
rc_co, out_co, err_co = run_cli(["offsite", "status", "--json"], extra={"LARES_OFFSITE_STATE": os.path.join(W, "off_st"), "LARES_OFFSITE_CONFIG": os.path.join(fr0 + ME.pw_dir, ".config/quickshell/config/snapshots.jsonc")})
rc_rno, out_rno, _ = run_cli(["rollback", "17"], stdin_text="no\n")
rc_ccp, out_ccp, _ = run_cli(["clean-previous"])
pk_lines = open(pk_log).read()

check("cli.btrfs.verbs",
      rc_cs == 0 and "btrfs (snapper 0.13.2)" in out_cs and "3 other snapper snapshots" in out_cs
      and rc_cl == 0 and len(json.loads(out_cl)["records"]) == 4
      and rc_csh == 0 and "#17" in out_csh
      and rc_cp == 0 and json.loads(out_cp)["backend"] == "btrfs"
      and rc_cup == 0 and json.loads(out_cup)["backend"] == "btrfs"
      and rc_cf == 0 and "#17 -> now" in out_cf
      and rc_cr == 0 and "btrfs rescue UKI is not built" in out_cr
      and rc_co == 0 and json.loads(out_co)["state"] == "off"
      and rc_rno == 1 and "nothing changed" in out_rno
      and rc_ccp == 0 and "Nothing to clean up." in out_ccp
      and "org.lares.snapshot.status" in pk_lines
      and "org.lares.snapshot.list" in pk_lines
      and "org.lares.snapshot.plan" in pk_lines
      and "org.lares.snapshot.files" in pk_lines
      and "org.lares.snapshot.tidy" in pk_lines,
      (rc_cs, out_cs, rc_cf, out_cf, err_cf, rc_cr, out_cr, rc_co, out_co, err_co, rc_rno, out_rno, rc_ccp, out_ccp))

# 12. Interrupted open pre snapshot (dead run pid vs live run pid) + clean-previous deleting retired @lares-previous-*
fr_intr = make_btrfs_world("w_intr")
set_proc_chain(fr_intr, [(100, "bash", 1, 1000), (888, "pacman", 100, 8880)], {888: ["pacman", "-S", "mesa"]})
rc_ip, out_ip, _ = run_tool(fr_intr, ["hook", "pre"], stdin_text="mesa\n", parent_pid=888)
# While pid 888 (starttime 8880) is still alive in /proc, interrupted must be False
_, out_live_ls, _ = run_tool(fr_intr, ["list"])
rec_live = json.loads(out_live_ls)["records"][0]
# Now pid 888 dies before hook done runs (e.g. power cut / SIGKILL)
set_proc_chain(fr_intr, [(100, "bash", 1, 1000)])
_, out_dead_ls, _ = run_tool(fr_intr, ["list"])
rec_dead = json.loads(out_dead_ls)["records"][0]

# Simulate post-reboot rolled-back state (running root is @ id 256, retired @lares-previous-20261213-120000-1 id 290 exists)
top_intr = os.path.join(fr_intr, ".top5")
os.makedirs(os.path.join(top_intr, "@lares-previous-20261213-120000-1"), exist_ok=True)
st_intr = json.load(open(os.path.join(fr_intr, ".stub_btrfs.json")))
st_intr["subvolumes"].append({"id": 290, "path": "@lares-previous-20261213-120000-1"})
json.dump(st_intr, open(os.path.join(fr_intr, ".stub_btrfs.json"), "w"))
shutil.copy2(TOOL, os.path.join(fr_intr, "usr/local/lib/lares/snapshot/lares-snapshot-root"))
os.chmod(os.path.join(fr_intr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
intr_tool_args = "--root %s --snapper %s --btrfs %s --rsync %s --mount-top %s" % (
    fr_intr, os.path.join(BIN, "snapper"), os.path.join(BIN, "btrfs"), os.path.join(BIN, "rsync"), top_intr
)
rc_cp2, out_cp2, err_cp2 = run_cli(
    ["clean-previous"],
    extra={"LARES_SNAPSHOT_ROOT": fr_intr, "LARES_SNAPSHOT_TOOL_ARGS": intr_tool_args, "LARES_FAKE_ROOT": fr_intr},
)
st_intr_after = json.load(open(os.path.join(fr_intr, ".stub_btrfs.json")))
prev_left = [sv for sv in st_intr_after["subvolumes"] if sv["path"].startswith("@lares-previous-")]

check("interrupted.and.clean_prev",
      rc_ip == 0
      and rec_live["state"] == "open" and rec_live.get("interrupted") is False
      and rec_dead["state"] == "open" and rec_dead.get("interrupted") is True
      and rc_cp2 == 0 and "Removed retired root: @lares-previous-20261213-120000-1" in out_cp2
      and not prev_left,
      (rec_live, rec_dead, rc_cp2, out_cp2, err_cp2, prev_left))

# 13. Backend-aware notes in `lares config snapshots`
cfg_dir = os.path.join(W, "xdg_cfg", "quickshell", "config")
os.makedirs(cfg_dir, exist_ok=True)
open(os.path.join(cfg_dir, "snapshots.jsonc"), "w").write(json.dumps({
    "rule": {"minPackages": 100},
    "prime": True,
    "keepImportant": 7,
    "offsite": {"includeMedia": False, "excludeHome": ["Downloads/ISOs"]},
}))
cfg_tool = os.path.join(W, "tools", "shell", "lares-config-check.py")
r_cb = subprocess.run([sys.executable, "-B", cfg_tool, "snapshots"], capture_output=True, text=True,
                      env=dict(os.environ, XDG_CONFIG_HOME=os.path.join(W, "xdg_cfg"), LARES_ROOT_FSTYPE="btrfs"))
r_cr = subprocess.run([sys.executable, "-B", cfg_tool, "snapshots"], capture_output=True, text=True,
                      env=dict(os.environ, XDG_CONFIG_HOME=os.path.join(W, "xdg_cfg"), LARES_ROOT_FSTYPE="ext4"))
check("config.backend.notes",
      r_cb.returncode == 0 and "note  snapshots.jsonc: ignored on btrfs (restic only): rule.minPackages, prime" in r_cb.stdout
      and "ok    snapshots.jsonc" in r_cb.stdout
      and r_cr.returncode == 0 and "note  snapshots.jsonc: ignored on restic (btrfs only): keepImportant, offsite.includeMedia, offsite.excludeHome" in r_cr.stdout
      and "ok    snapshots.jsonc" in r_cr.stdout,
      (r_cb.returncode, r_cb.stdout, r_cr.returncode, r_cr.stdout))

# 14. Btrfs `files` & `/etc` diff + world-readable security guard (`0600` file and `0700` parent directory never leak)
fr_etc = make_btrfs_world("w_etc")
set_pkgs(fr_etc, {"mesa": "1:24.2.0-1", "ripgrep": "14.1.0-1"})
os.chmod(os.path.join(fr_etc, "etc"), 0o755)
open(os.path.join(fr_etc, "etc/pacman.conf"), "w").write("[options]\nColor\n")
os.chmod(os.path.join(fr_etc, "etc/pacman.conf"), 0o644)
open(os.path.join(fr_etc, "etc/old.conf"), "w").write("old=1\n")
os.chmod(os.path.join(fr_etc, "etc/old.conf"), 0o644)
open(os.path.join(fr_etc, "etc/shadow"), "w").write("root:$6$OLDHASHSECRET:19000::::::\n")
os.chmod(os.path.join(fr_etc, "etc/shadow"), 0o600)
os.makedirs(os.path.join(fr_etc, "etc/wireguard"), exist_ok=True)
open(os.path.join(fr_etc, "etc/wireguard/wg0.conf"), "w").write("PrivateKey = WG_SECRET_OLD\n")
os.chmod(os.path.join(fr_etc, "etc/wireguard/wg0.conf"), 0o644)
os.chmod(os.path.join(fr_etc, "etc/wireguard"), 0o700)

set_proc_chain(fr_etc, [(100, "bash", 1, 1000), (910, "pacman", 100, 9100)], {910: ["pacman", "-Syu"]})
run_tool(fr_etc, ["hook", "pre"], stdin_text="mesa\n", parent_pid=910)

# Mutate /etc and packages during the transaction, then run hook done
set_pkgs(fr_etc, {"mesa": "1:24.3.0-1", "ripgrep": "14.1.0-1"})
open(os.path.join(fr_etc, "etc/pacman.conf"), "w").write("[options]\nColor\nParallelDownloads = 10\n")
os.unlink(os.path.join(fr_etc, "etc/old.conf"))
open(os.path.join(fr_etc, "etc/new.conf"), "w").write("new=1\n")
os.chmod(os.path.join(fr_etc, "etc/new.conf"), 0o644)
open(os.path.join(fr_etc, "etc/shadow"), "w").write("root:$6$NEWHASHSECRET:19001::::::\n")
os.chmod(os.path.join(fr_etc, "etc/shadow"), 0o600)
os.chmod(os.path.join(fr_etc, "etc/wireguard"), 0o755)
open(os.path.join(fr_etc, "etc/wireguard/wg0.conf"), "w").write("PrivateKey = WG_SECRET_NEW\n")
os.chmod(os.path.join(fr_etc, "etc/wireguard/wg0.conf"), 0o644)
os.chmod(os.path.join(fr_etc, "etc/wireguard"), 0o700)
run_tool(fr_etc, ["hook", "done"], stdin_text="mesa\n", parent_pid=910)
# Restore root dir mode in snapshot tree too (shutil.copytree copied 0o700 on wireguard and 0o600 on shadow)
for sd in os.listdir(os.path.join(fr_etc, ".snapshots")):
    wg_d = os.path.join(fr_etc, ".snapshots", sd, "snapshot/etc/wireguard")
    if os.path.isdir(wg_d):
        os.chmod(wg_d, 0o700)
    sh_f = os.path.join(fr_etc, ".snapshots", sd, "snapshot/etc/shadow")
    if os.path.isfile(sh_f):
        os.chmod(sh_f, 0o600)

shutil.copy2(TOOL, os.path.join(fr_etc, "usr/local/lib/lares/snapshot/lares-snapshot-root"))
os.chmod(os.path.join(fr_etc, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
etc_tool_args = "--root %s --snapper %s --btrfs %s --rsync %s" % (
    fr_etc, os.path.join(BIN, "snapper"), os.path.join(BIN, "btrfs"), os.path.join(BIN, "rsync")
)
etc_extra = {"LARES_SNAPSHOT_ROOT": fr_etc, "LARES_SNAPSHOT_TOOL_ARGS": etc_tool_args}
_, ls_etc_out, _ = run_cli(["list", "--json"], extra=etc_extra)
etc_short = json.loads(ls_etc_out)["records"][0]["short"]

rc_ef, out_ef, _ = run_cli(["files", etc_short, "--json"], extra=etc_extra)
ef_obj = json.loads(out_ef) if rc_ef == 0 else {}
etc_by_path = {e["path"]: e for e in ef_obj.get("etc", [])}

rc_dp, out_dp, _ = run_cli(["files", etc_short, "--diff", "/etc/pacman.conf"], extra=etc_extra)
rc_ds, out_ds, err_ds = run_cli(["files", etc_short, "--diff", "/etc/shadow"], extra=etc_extra)
rc_dw, out_dw, err_dw = run_cli(["files", etc_short, "--diff", "/etc/wireguard/wg0.conf"], extra=etc_extra)

# Live modification after post snapshot -> visible under --vs-now
open(os.path.join(fr_etc, "etc/after-post.conf"), "w").write("live=1\n")
os.chmod(os.path.join(fr_etc, "etc/after-post.conf"), 0o644)
rc_vn, out_vn, _ = run_cli(["files", etc_short, "--vs-now", "--json"], extra=etc_extra)
vn_paths = {e["path"] for e in (json.loads(out_vn).get("etc", []) if rc_vn == 0 else [])}

check("etc.files.diff.and.security",
      rc_ef == 0 and ef_obj.get("scope") == "update"
      and etc_by_path.get("/etc/pacman.conf", {}).get("status") == "modified"
      and etc_by_path.get("/etc/pacman.conf", {}).get("diffable") is True
      and etc_by_path.get("/etc/new.conf", {}).get("status") == "added"
      and etc_by_path.get("/etc/old.conf", {}).get("status") == "removed"
      and etc_by_path.get("/etc/shadow", {}).get("status") == "modified"
      and etc_by_path.get("/etc/shadow", {}).get("diffable") is False
      and etc_by_path.get("/etc/wireguard/wg0.conf", {}).get("diffable") is False
      and rc_dp == 0 and "+ParallelDownloads = 10" in out_dp
      and rc_ds == 4 and "HASHSECRET" not in (out_ds + err_ds)
      and rc_dw == 4 and "WG_SECRET" not in (out_dw + err_dw)
      and rc_vn == 0 and "/etc/after-post.conf" in vn_paths,
      (rc_ef, ef_obj, rc_dp, out_dp, rc_ds, out_ds, err_ds, rc_dw, out_dw, err_dw, rc_vn, vn_paths))

if fails:
    print("%s RESULT FAIL (%s)" % (os.environ.get("NAME", "SNAPSHOT_BTRFS"), ", ".join(fails)))
    sys.exit(1)
print("SNAPSHOT_BTRFS RESULT PASS")
PY

#!/usr/bin/env bash
# The btrfs rollback planner, executor, canceller, crash recovery and post-boot cleanup, proven WITHOUT root on a fake
# top-level subvolid=5 tree and fake root with stateful snapper/btrfs/rsync/ukify/sbctl stubs matching btrfs_capture.json.
#
#   tools/dev/snapshot_rollback_probe.sh               last line: SNAPSHOT_ROLLBACK RESULT PASS|FAIL
#   ARM=<name> tools/dev/snapshot_rollback_probe.sh    a fault in a COPY of the tool; must end FAIL on the arm's own check
#   ARM=all tools/dev/snapshot_rollback_probe.sh       every ARM; SNAPSHOT_ROLLBACK ARMS PASS when each failed as it must
#
# ARMs:
#   mountedroot  deleting the running root subvolume is allowed              -> `mounted.root.guard` FAILS
#   nocross      the ESP is restored even though no kernel crosses           -> `rollback.nocross` FAILS
#   crossnoesp   a kernel crossing without a /.bootbackup copy is allowed    -> `cross.no.esp.blocked` FAILS
#   unsigned     an unsigned UKI is left on the ESP                          -> `unsigned.esp.unwinds` FAILS
#   cancel       `rollback --cancel` leaves the unbooted new @ in place      -> `cancel.restores` FAILS
#   nestedsubvol nested child subvolumes (var/lib/portables) block tidy      -> `boot.and.tidy` FAILS
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=SNAPSHOT_ROLLBACK

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in \
        "mountedroot mounted.root.guard" \
        "nocross rollback.nocross" \
        "crossnoesp cross.no.esp.blocked" \
        "unsigned unsigned.esp.unwinds" \
        "cancel cancel.restores" \
        "nestedsubvol boot.and.tidy"
    do
        arm=${a% *}; chk=${a#* }
        res=$(ARM=$arm bash "$0" 2>&1)
        if printf '%s\n' "$res" | tail -1 | grep -q 'RESULT PASS'; then
            echo "  ARM $arm: PASSED (it must fail)"; bad=1
        elif ! printf '%s\n' "$res" | grep -qE "^SBR $chk FAIL"; then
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
W=$(mktemp -d "$SB/sbr.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

mkdir -p "$W/tools"
cp -a tools/snapshot tools/lib "$W/tools/"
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
    mountedroot)
        patch_file "$SRC/rollback.py" '    if running_id is None or sub_id is None or sub_id == running_id:' '    if False:'
        patch_file "$SRC/rollback.py" '    if running_id is None or expected_id == running_id:' '    if False:'
        ;;
    nocross)
        patch_file "$SRC/rollback.py" '                    if plan["kernelCross"]:' '                    if True:'
        ;;
    crossnoesp)
        patch_file "$SRC/rollback.py" '    if kernel_cross and not esp_copy:' '    if False:'
        ;;
    unsigned)
        patch_file "$SRC/rollback.py" '            if not _is_efi_signed(ctx, efi):' '            if False:'
        ;;
    cancel)
        patch_file "$SRC/rollback.py" '                if os.path.lexists(at_path):
                    _safe_delete_subvolume(ctx, at_path, running_id)
                os.rename(prev_path, at_path)' '                pass'
        ;;
    nestedsubvol)
        patch_file "$SRC/rollback.py" '    children = _nested_child_subvolumes(ctx, subvol_abs_path)' '    children = []'
        ;;
    *)
        echo "unknown ARM $ARM"; exit 2
        ;;
esac

W=$W SRC=$SRC python3 -B - <<'PY'
import json
import os
import pwd
import shutil
import subprocess
import sys

W = os.environ["W"]
SRC = os.environ["SRC"]
TOOL = os.path.join(SRC, "lares-snapshot-root")
ME = pwd.getpwuid(os.getuid())
sys.path.insert(0, SRC)
import common  # noqa: E402
import rollback  # noqa: E402

fails = []


def check(name, ok, detail=""):
    print("SBR %s %s%s" % (name, "PASS" if ok else "FAIL", "" if ok else "  " + str(detail)[:700]))
    if not ok:
        fails.append(name)


BIN = os.path.join(W, "bin")
os.makedirs(BIN, exist_ok=True)

# ---- stateful stubs that operate on $LARES_FAKE_ROOT and $LARES_FAKE_TOP ---------------------------------------------------------
# Each top-level subvolume under $LARES_FAKE_TOP/<name> stores its integer subvol ID in <dir>/.subvol_id.
BTRFS_STUB = r'''#!/usr/bin/env python3
import json, os, shutil, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
TOP = os.environ.get("LARES_FAKE_TOP", "")
META = os.path.join(FR, ".stub_meta.json")
args = sys.argv[1:]

meta = json.load(open(META))

def read_id(p):
    p = os.path.realpath(p)
    if p == os.path.realpath(FR):
        return meta["running_id"]
    idf = os.path.join(p, ".subvol_id")
    if os.path.isfile(idf):
        return int(open(idf).read().strip())
    return None

if args[:2] == ["inspect-internal", "rootid"]:
    sid = read_id(args[2])
    if sid is None:
        sys.stderr.write("ERROR: not a btrfs subvolume: %s\n" % args[2])
        sys.exit(1)
    sys.stdout.write("%d\n" % sid)
    sys.exit(0)

if args[:2] == ["subvolume", "list"]:
    entries = []
    for name in sorted(os.listdir(TOP)):
        p = os.path.join(TOP, name)
        idf = os.path.join(p, ".subvol_id")
        if os.path.isdir(p) and os.path.isfile(idf):
            top_id = int(open(idf).read().strip())
            entries.append((top_id, 5, name))
            for dirpath, dirnames, filenames in os.walk(p):
                if dirpath == p or ".snapshots" in dirpath.split(os.sep):
                    continue
                if ".subvol_id" in filenames:
                    cid = int(open(os.path.join(dirpath, ".subvol_id")).read().strip())
                    rel = os.path.relpath(dirpath, TOP).replace(os.sep, "/")
                    entries.append((cid, top_id, rel))
    entries.sort()
    for sid, parent_id, name in entries:
        sys.stdout.write("ID %d gen 528 top level %d path %s\n" % (sid, parent_id, name))
    sys.exit(0)

if args[:2] == ["subvolume", "snapshot"]:
    src, dst = args[-2], args[-1]
    if os.path.exists(dst):
        sys.stderr.write("ERROR: target already exists: %s\n" % dst)
        sys.exit(1)
    shutil.copytree(src, dst)
    meta["next_subvol_id"] += 1
    open(os.path.join(dst, ".subvol_id"), "w").write("%d\n" % meta["next_subvol_id"])
    json.dump(meta, open(META, "w"))
    sys.exit(0)

if args[:2] == ["subvolume", "delete"]:
    target = args[-1]
    if not os.path.isdir(target) or not os.path.isfile(os.path.join(target, ".subvol_id")):
        sys.stderr.write("ERROR: not a subvolume: %s\n" % target)
        sys.exit(1)
    for dirpath, _, filenames in os.walk(target):
        if dirpath != target and ".subvol_id" in filenames:
            sys.stderr.write("ERROR: Could not destroy subvolume/snapshot: Directory not empty\n")
            sys.exit(1)
    shutil.rmtree(target)
    sys.exit(0)

sys.stderr.write("unsupported btrfs args: %r\n" % (args,))
sys.exit(1)
'''

SNAPPER_STUB = r'''#!/usr/bin/env python3
import datetime, json, os, shutil, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
TOP = os.environ.get("LARES_FAKE_TOP", "")
STATE = os.path.join(FR, ".stub_snapper.json")
args = sys.argv[1:]
if "--version" in args:
    sys.stdout.write("snapper 0.13.2\n")
    sys.exit(0)

rest = []
i = 0
while i < len(args):
    a = args[i]
    if a in ("--no-dbus", "--utc", "--jsonout"):
        i += 1
    elif a in ("-c", "--config"):
        i += 2
    else:
        rest.append(a); i += 1

st = json.load(open(STATE))
verb = rest[0] if rest else ""

if verb == "list":
    sys.stdout.write(json.dumps({"root": st["rows"]}) + "\n")
    sys.exit(0)

if verb == "create":
    stype = "single"; pre_num = None; print_num = False; cleanup = ""; desc = ""; ud = {}
    j = 1
    while j < len(rest):
        a = rest[j]
        if a in ("-t", "--type"): stype = rest[j + 1]; j += 2
        elif a == "--pre-number": pre_num = int(rest[j + 1]); j += 2
        elif a in ("-p", "--print-number"): print_num = True; j += 1
        elif a in ("-c", "--cleanup-algorithm"): cleanup = rest[j + 1]; j += 2
        elif a in ("-d", "--description"): desc = rest[j + 1]; j += 2
        elif a in ("-u", "--userdata"):
            for item in rest[j + 1].split(","):
                if "=" in item:
                    k, v = item.split("=", 1)
                    if k and v: ud[k] = v
            j += 2
        else:
            j += 1
    st["next_num"] += 1
    num = st["next_num"]
    ts = datetime.datetime.fromtimestamp(st["clock"], tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    st["clock"] += 10
    st["rows"].append({
        "subvolume": "/", "number": num, "default": False, "active": False,
        "type": stype, "pre-number": pre_num, "date": ts, "user": "root",
        "used-space": None, "cleanup": cleanup, "description": desc,
        "userdata": ud if ud else None,
    })
    for base in (os.path.join(FR, ".snapshots"), os.path.join(TOP, "@snapshots")):
        dst = os.path.join(base, str(num), "snapshot")
        os.makedirs(dst, exist_ok=True)
        for sub in ("var/lib/pacman/local", ".bootbackup", "usr/lib/modules", "etc"):
            s = os.path.join(FR, sub)
            if os.path.isdir(s):
                shutil.copytree(s, os.path.join(dst, sub), dirs_exist_ok=True)
    json.dump(st, open(STATE, "w"))
    if print_num:
        sys.stdout.write("%d\n" % num)
    sys.exit(0)

if verb == "delete":
    nums = {int(x) for x in rest[1:]}
    st["rows"] = [r for r in st["rows"] if r["number"] not in nums]
    for n in nums:
        for base in (os.path.join(FR, ".snapshots"), os.path.join(TOP, "@snapshots")):
            shutil.rmtree(os.path.join(base, str(n)), ignore_errors=True)
    json.dump(st, open(STATE, "w"))
    sys.exit(0)

if verb == "modify":
    sys.exit(0)

sys.exit(1)
'''

RSYNC_STUB = r'''#!/usr/bin/env python3
import os, shutil, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
if FR:
    with open(os.path.join(FR, ".rsync_calls.log"), "a") as lf:
        lf.write(" ".join(sys.argv[1:]) + "\n")
pos = [a for a in sys.argv[1:] if not a.startswith("-")]
src, dst = pos[0].rstrip("/"), pos[1].rstrip("/")
os.makedirs(dst, exist_ok=True)
for name in list(os.listdir(dst)):
    p = os.path.join(dst, name)
    shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.unlink(p)
for name in os.listdir(src):
    sp, dp = os.path.join(src, name), os.path.join(dst, name)
    shutil.copytree(sp, dp) if os.path.isdir(sp) and not os.path.islink(sp) else shutil.copy2(sp, dp)
'''

# UKI file format in our stub: JSON {"uname": "7.3.7-arch1-1", "signed": true}
# Matches real ukify positional order: `ukify inspect <FILE> --json=short` (refuses `--json=short` before `<FILE>`, rc=2!)
UKIFY_STUB = r'''#!/usr/bin/env python3
import json, sys

args = sys.argv[1:]
if len(args) < 3 or args[0] != "inspect" or args[1].startswith("-"):
    sys.stderr.write("ukify: error: positional FILE must precede options\n")
    sys.exit(2)
efi = args[1]
info = json.load(open(efi))
sys.stdout.write(json.dumps({".uname": {"size": len(info["uname"]), "text": info["uname"]}}) + "\n")
'''

# Matches real sbctl JSON from S1 capture:
#   `sbctl --json status` -> {"installed": true, "secure_boot": true}
#   `sbctl --json verify <efi>` -> [{"file_name": "<efi>", "is_signed": 1 | 0}] with rc=0 even when unsigned!
#   `sbctl sign <efi>` -> flips "signed": true unless meta["sbctl_sign_fail"] is true
SBCTL_STUB = r'''#!/usr/bin/env python3
import json, os, sys

FR = os.environ.get("LARES_FAKE_ROOT", "")
META = os.path.join(FR, ".stub_meta.json")
meta = json.load(open(META))
args = sys.argv[1:]

if args == ["--json", "status"]:
    sys.stdout.write(json.dumps({"installed": meta.get("sbctl_installed", True), "secure_boot": True}) + "\n")
    sys.exit(0)

if len(args) == 3 and args[:2] == ["--json", "verify"]:
    efi = args[2]
    info = json.load(open(efi))
    sys.stdout.write(json.dumps([{"file_name": efi, "is_signed": 1 if info.get("signed") else 0}]) + "\n")
    sys.exit(0)

if len(args) == 2 and args[0] == "sign":
    if meta.get("sbctl_sign_fail"):
        sys.stderr.write("failed to sign %s\n" % args[1])
        sys.exit(1)
    efi = args[1]
    info = json.load(open(efi))
    info["signed"] = True
    json.dump(info, open(efi, "w"))
    sys.exit(0)

sys.stderr.write("unsupported sbctl args: %r\n" % (args,))
sys.exit(1)
'''

for fn, content in (
    ("btrfs", BTRFS_STUB),
    ("snapper", SNAPPER_STUB),
    ("rsync", RSYNC_STUB),
    ("ukify", UKIFY_STUB),
    ("sbctl", SBCTL_STUB),
):
    p = os.path.join(BIN, fn)
    open(p, "w").write(content)
    os.chmod(p, 0o755)


def write_pkgs(root_dir, mapping):
    loc = os.path.join(root_dir, "var/lib/pacman/local")
    shutil.rmtree(loc, ignore_errors=True)
    os.makedirs(loc, exist_ok=True)
    for n, v in mapping.items():
        d = os.path.join(loc, "%s-%s" % (n, v))
        os.makedirs(d, exist_ok=True)
        open(os.path.join(d, "desc"), "w").write("%%NAME%%\n%s\n\n%%VERSION%%\n%s\n" % (n, v))


def write_uki(path, uname, signed=True):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    json.dump({"uname": uname, "signed": signed}, open(path, "w"))


def build_world(name):
    base = os.path.join(W, name)
    shutil.rmtree(base, ignore_errors=True)
    fr = os.path.join(base, "root")
    top = os.path.join(base, "top")
    for sub, sid in (("@", 256), ("@home", 257), ("@snapshots", 258), ("@var_log", 260), ("@pkg", 261)):
        p = os.path.join(top, sub)
        os.makedirs(p, exist_ok=True)
        open(os.path.join(p, ".subvol_id"), "w").write("%d\n" % sid)

    for d in (
        "etc/snapper/configs",
        "etc/lares",
        "var/lib/pacman/local",
        "var/log",
        "home/tester",
        "run/lares",
        "boot/EFI/Linux",
        ".bootbackup/EFI/Linux",
        ".snapshots",
        "usr/lib/modules/7.3.7-arch1-1",
        "usr/lib/modules/6.18.67-1-lts",
        "usr/local/lib/lares/snapshot",
    ):
        os.makedirs(os.path.join(fr, d), exist_ok=True)

    open(os.path.join(fr, "etc/snapper/configs/root"), "w").write('SUBVOLUME="/"\nFSTYPE="btrfs"\n')
    open(os.path.join(fr, "usr/local/lib/lares/snapshot/user"), "w").write(ME.pw_name + "\n")
    open(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), "w").write("#!/bin/sh\n")
    os.chmod(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
    open(os.path.join(fr, "home/tester/notes.txt"), "w").write("keep-my-home")
    open(os.path.join(fr, "var/log/journal.txt"), "w").write("keep-my-logs")

    os.makedirs(os.path.join(fr, "proc/self"), exist_ok=True)
    open(os.path.join(fr, "proc/self/mountinfo"), "w").write(
        "45 1 0:38 /@ / rw,noatime shared:1 - btrfs /dev/mapper/cryptroot rw,subvolid=256,subvol=/@\n"
        "39 45 0:38 /@snapshots /.snapshots rw,noatime shared:2 - btrfs /dev/mapper/cryptroot rw,subvolid=258,subvol=/@snapshots\n"
        "42 45 0:38 /@home /home rw,noatime shared:3 - btrfs /dev/mapper/cryptroot rw,subvolid=257,subvol=/@home\n"
        "163 45 0:38 /@var_log /var/log rw,noatime shared:4 - btrfs /dev/mapper/cryptroot rw,subvolid=260,subvol=/@var_log\n"
        "56 45 0:38 /@pkg /var/cache/pacman/pkg rw,noatime shared:5 - btrfs /dev/mapper/cryptroot rw,subvolid=261,subvol=/@pkg\n"
        "175 45 259:1 / /boot rw,relatime shared:6 - vfat /dev/nvme0n1p1 rw\n"
    )

    cfg_dir = os.path.join(fr + ME.pw_dir, ".config/quickshell/config")
    os.makedirs(cfg_dir, exist_ok=True)
    json.dump({"minFreeGB": 1, "keep": 5, "keepImportant": 5}, open(os.path.join(cfg_dir, "snapshots.jsonc"), "w"))

    now_pkgs = {
        "linux": "7.3.7.arch1-1",
        "linux-lts": "6.18.67-1",
        "mesa": "25.0.2-1",
        "ripgrep": "14.1.1-1",
        "quickshell-git": "0.2.1-1",
        "newtool": "1.0-1",
    }
    write_pkgs(fr, now_pkgs)
    for base_boot in (os.path.join(fr, "boot"), os.path.join(fr, ".bootbackup"), os.path.join(top, "@/.bootbackup")):
        write_uki(os.path.join(base_boot, "EFI/Linux/arch-linux.efi"), "7.3.7-arch1-1", signed=True)
        write_uki(os.path.join(base_boot, "EFI/Linux/arch-linux-lts.efi"), "6.18.67-1-lts", signed=True)
    write_pkgs(os.path.join(top, "@"), now_pkgs)
    os.makedirs(os.path.join(top, "@/usr/lib/modules/7.3.7-arch1-1"), exist_ok=True)
    os.makedirs(os.path.join(top, "@/usr/lib/modules/6.18.67-1-lts"), exist_ok=True)
    open(os.path.join(top, "@/etc_marker"), "w").write("current-at")

    json.dump({"running_id": 256, "next_subvol_id": 300, "sbctl_installed": True, "sbctl_sign_fail": False},
              open(os.path.join(fr, ".stub_meta.json"), "w"))

    # Seed snapshots:
    #   #4: kernel crosses (7.3.5-arch1-1), NO /.bootbackup ESP copy -> blocked!
    #   #5: kernel crosses (7.3.6-arch1-1), has /.bootbackup (initially unsigned arch-linux.efi!), quickshell-git 0.2.0-1, oldpkg 1.0-1
    #   #8: NO kernel cross (7.3.7-arch1-1), only ripgrep 14.1.0-1 -> 14.1.1-1
    rows = [
        {"subvolume": "/", "number": 0, "default": False, "active": False, "type": "single", "pre-number": None,
         "date": "", "user": "root", "used-space": None, "cleanup": "", "description": "current", "userdata": None},
        {"subvolume": "/", "number": 4, "default": False, "active": False, "type": "pre", "pre-number": None,
         "date": "2026-12-06 10:00:00", "user": "root", "used-space": None, "cleanup": "",
         "description": "Before 10 packages: linux", "userdata": {"lares": "update", "count": "10", "crit": "linux", "important": "yes"}},
        {"subvolume": "/", "number": 5, "default": False, "active": False, "type": "pre", "pre-number": None,
         "date": "2026-12-07 10:00:00", "user": "root", "used-space": None, "cleanup": "",
         "description": "Before 4 packages: linux, quickshell-git",
         "userdata": {"lares": "update", "count": "4", "crit": "linux+quickshell-git", "important": "yes"}},
        {"subvolume": "/", "number": 8, "default": False, "active": False, "type": "pre", "pre-number": None,
         "date": "2026-12-08 10:00:00", "user": "root", "used-space": None, "cleanup": "",
         "description": "Before 1 package", "userdata": {"lares": "update", "count": "1"}},
    ]
    json.dump({"next_num": 9, "clock": 1796800000, "rows": rows}, open(os.path.join(fr, ".stub_snapper.json"), "w"))

    def make_snap(num, pkgs, kver, with_esp=True, signed=True, marker=""):
        for root_snaps in (os.path.join(fr, ".snapshots"), os.path.join(top, "@snapshots")):
            sd = os.path.join(root_snaps, str(num), "snapshot")
            os.makedirs(sd, exist_ok=True)
            write_pkgs(sd, pkgs)
            os.makedirs(os.path.join(sd, "usr/lib/modules", kver), exist_ok=True)
            os.makedirs(os.path.join(sd, "usr/lib/modules/6.18.67-1-lts"), exist_ok=True)
            open(os.path.join(sd, "etc_marker"), "w").write(marker or ("snap-%d" % num))
            if with_esp:
                write_uki(os.path.join(sd, ".bootbackup/EFI/Linux/arch-linux.efi"), kver, signed=signed)
                write_uki(os.path.join(sd, ".bootbackup/EFI/Linux/arch-linux-lts.efi"), "6.18.67-1-lts", signed=True)

    make_snap(4, {"linux": "7.3.5.arch1-1", "linux-lts": "6.18.67-1", "mesa": "25.0.0-1", "ripgrep": "14.1.0-1", "quickshell-git": "0.2.0-1"},
              "7.3.5-arch1-1", with_esp=False)
    make_snap(5, {"linux": "7.3.6.arch1-1", "linux-lts": "6.18.67-1", "mesa": "25.0.1-1", "ripgrep": "14.1.0-1",
                  "quickshell-git": "0.2.0-1", "oldpkg": "1.0-1"},
              "7.3.6-arch1-1", with_esp=True, signed=False, marker="snap-5")
    make_snap(8, {"linux": "7.3.7.arch1-1", "linux-lts": "6.18.67-1", "mesa": "25.0.2-1", "ripgrep": "14.1.0-1",
                  "quickshell-git": "0.2.1-1", "newtool": "1.0-1"},
              "7.3.7-arch1-1", with_esp=True, signed=True, marker="snap-8")
    return fr, top


def run_tool(fr, top, args, extra_env=None):
    cmd = [
        sys.executable, "-B", TOOL,
        "--root", fr,
        "--mount-top", top,
        "--snapper", os.path.join(BIN, "snapper"),
        "--btrfs", os.path.join(BIN, "btrfs"),
        "--rsync", os.path.join(BIN, "rsync"),
        "--sbctl", os.path.join(BIN, "sbctl"),
        "--ukify", os.path.join(BIN, "ukify"),
    ] + list(args)
    env = dict(os.environ, LARES_SNAPSHOT_TEST_UNIT="1")
    if extra_env:
        env.update(extra_env)
    r = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=30)
    return r.returncode, r.stdout, r.stderr


fr, top = build_world("w_main")

# 1. No-kernel-cross plan & rollback (#8): ESP must NOT be touched (`ARM=nocross`)
rc_p8, out_p8, _ = run_tool(fr, top, ["plan", "8"])
p8 = json.loads(out_p8)
open(os.path.join(fr, ".rsync_calls.log"), "w").close()
rc_r8, out_r8, err_r8 = run_tool(fr, top, ["rollback", "8"])
r8 = json.loads(out_r8)
rsync_calls = open(os.path.join(fr, ".rsync_calls.log")).read().strip()
_, st_out, _ = run_tool(fr, top, ["status"])
st = json.loads(st_out)
rc_second, _, _ = run_tool(fr, top, ["rollback", "5"])  # refused while pending!
rc_del_target, _, _ = run_tool(fr, top, ["delete", "8"])  # refused while target of pending rollback!

check("rollback.nocross",
      rc_p8 == 0 and p8["ok"] is True and p8["kernelCross"] is False and p8["quickshell"] == []
      and p8["packagesBack"] == [{"name": "ripgrep", "now": "14.1.1-1", "to": "14.1.0-1"}]
      and rc_r8 == 0 and r8["ok"] is True and r8["espRestored"] is False
      and rsync_calls == ""
      and open(os.path.join(top, "@/etc_marker")).read() == "snap-8"
      and st["rollback"]["pending"] is True and st["rollback"]["to"] == "8"
      and rc_second == 4 and rc_del_target == 4,
      (p8, r8, rsync_calls, st["rollback"], rc_second, rc_del_target, err_r8))

# 2. Cancel pending rollback (`ARM=cancel`): deletes unbooted new @, restores @lares-previous-* -> @
rc_can, out_can, err_can = run_tool(fr, top, ["rollback", "--cancel"])
_, st_after_can, _ = run_tool(fr, top, ["status"])
stc = json.loads(st_after_can)
prev_dirs = [n for n in os.listdir(top) if n.startswith("@lares-previous-")]
at_id_now = int(open(os.path.join(top, "@/.subvol_id")).read().strip())
check("cancel.restores",
      rc_can == 0 and json.loads(out_can)["ok"] is True
      and stc["rollback"]["pending"] is False
      and prev_dirs == []
      and at_id_now == 256
      and open(os.path.join(top, "@/etc_marker")).read() == "current-at",
      (rc_can, out_can, err_can, stc["rollback"], prev_dirs, at_id_now))

# 3. Kernel crossing WITHOUT /.bootbackup ESP copy (#4) -> blocked (`ARM=crossnoesp`)
rc_p4, out_p4, _ = run_tool(fr, top, ["plan", "4"])
p4 = json.loads(out_p4)
rc_r4, out_r4, _ = run_tool(fr, top, ["rollback", "4"])
check("cross.no.esp.blocked",
      rc_p4 == 0 and p4["ok"] is False and p4["kernelCross"] is True and p4["espCopy"] is False and bool(p4["blockedBy"])
      and rc_r4 == 4 and int(open(os.path.join(top, "@/.subvol_id")).read().strip()) == 256,
      (p4, rc_r4, out_r4))

# 4. Unsigned UKI in /.bootbackup when sbctl refuses to sign -> unwinds completely, leaves NO unsigned UKI on /boot (`ARM=unsigned`)
meta = json.load(open(os.path.join(fr, ".stub_meta.json")))
meta["sbctl_sign_fail"] = True
json.dump(meta, open(os.path.join(fr, ".stub_meta.json"), "w"))

rc_u5, out_u5, _ = run_tool(fr, top, ["rollback", "5"])
boot_uki_after_fail = json.load(open(os.path.join(fr, "boot/EFI/Linux/arch-linux.efi")))
_, st_u5_out, _ = run_tool(fr, top, ["status"])
st_u5 = json.loads(st_u5_out)
check("unsigned.esp.unwinds",
      rc_u5 == 1
      and boot_uki_after_fail == {"uname": "7.3.7-arch1-1", "signed": True}
      and st_u5["rollback"]["pending"] is False
      and int(open(os.path.join(top, "@/.subvol_id")).read().strip()) == 256,
      (rc_u5, out_u5, boot_uki_after_fail, st_u5["rollback"]))

# Now enable sbctl signing and roll back to #5 (kernel crosses 7.3.7 -> 7.3.6, quickshell-git changes, newtool disappears, oldpkg returns)
meta["sbctl_sign_fail"] = False
json.dump(meta, open(os.path.join(fr, ".stub_meta.json"), "w"))
_, out_p5, _ = run_tool(fr, top, ["plan", "5"])
p5 = json.loads(out_p5)
rc_r5, out_r5, err_r5 = run_tool(fr, top, ["rollback", "5"])
r5 = json.loads(out_r5)
boot_uki_5 = json.load(open(os.path.join(fr, "boot/EFI/Linux/arch-linux.efi")))
check("rollback.cross.signed",
      p5["ok"] is True and p5["kernelCross"] is True and p5["espCopy"] is True
      and p5["quickshell"] == ["quickshell-git"]
      and p5["newSince"] == ["newtool"]
      and p5["removedSince"] == [{"name": "oldpkg", "to": "1.0-1"}]
      and rc_r5 == 0 and r5["ok"] is True and r5["espRestored"] is True
      and boot_uki_5 == {"uname": "7.3.6-arch1-1", "signed": True}
      and open(os.path.join(fr, "home/tester/notes.txt")).read() == "keep-my-home"
      and open(os.path.join(fr, "var/log/journal.txt")).read() == "keep-my-logs",
      (p5, r5, boot_uki_5, err_r5))

# 5. Guard against deleting the running root subvolume (`ARM=mountedroot`), then simulate reboot + `tidy` post-boot cleanup
ctx_direct = common.Ctx(
    root=fr,
    mount_top=top,
    snapper=os.path.join(BIN, "snapper"),
    btrfs=os.path.join(BIN, "btrfs"),
    rsync=os.path.join(BIN, "rsync"),
    sbctl=os.path.join(BIN, "sbctl"),
    ukify=os.path.join(BIN, "ukify"),
)
prev_name = r5["previous"]
refused_running_prev = False
try:
    rollback.delete_previous_subvolume(ctx_direct, prev_name, expected_id=256, running_id=256)
except common.Failure:
    refused_running_prev = True
refused_running_direct = False
try:
    rollback._safe_delete_subvolume(ctx_direct, os.path.join(top, prev_name), running_id=256)
except common.Failure:
    refused_running_direct = True

check("mounted.root.guard",
      refused_running_prev and refused_running_direct and os.path.isdir(os.path.join(top, prev_name)),
      (refused_running_prev, refused_running_direct))

# Simulate systemd-tmpfiles nested child subvolumes inside the retired previous root (`var/lib/portables`, `var/lib/machines`)
for idx_c, nested_rel in enumerate(("var/lib/portables", "var/lib/machines"), start=1):
    ndir = os.path.join(top, prev_name, nested_rel)
    os.makedirs(ndir, exist_ok=True)
    open(os.path.join(ndir, ".subvol_id"), "w").write("%d\n" % (900 + idx_c))

# Simulate rebooting into the new `@` (running_id becomes new `@`'s subvol_id)
new_at_id = int(open(os.path.join(top, "@/.subvol_id")).read().strip())
meta["running_id"] = new_at_id
json.dump(meta, open(os.path.join(fr, ".stub_meta.json"), "w"))
_, st_booted_out, _ = run_tool(fr, top, ["status"])
st_booted = json.loads(st_booted_out)

rc_tidy, _, _ = run_tool(fr, top, ["tidy"])
_, st_tidied_out, _ = run_tool(fr, top, ["status"])
st_tidied = json.loads(st_tidied_out)
check("boot.and.tidy",
      st_booted["rollback"]["pending"] is False
      and st_booted["rollback"]["runningOnRollback"] is True
      and rc_tidy == 0
      and not os.path.exists(os.path.join(top, prev_name))
      and st_tidied["rollback"]["runningOnRollback"] is False,
      (st_booted["rollback"], rc_tidy, st_tidied["rollback"]))

# 6. Crash / kill injection after step 3, step 4, step 5 and pacman lock guard
fr2, top2 = build_world("w_faults")

# Pacman db.lck blocks plan & rollback
lck = os.path.join(fr2, "var/lib/pacman/db.lck")
open(lck, "w").close()
_, p_lck_out, _ = run_tool(fr2, top2, ["plan", "8"])
rc_lck, _, _ = run_tool(fr2, top2, ["rollback", "8"])
os.unlink(lck)

# In-process failure after step 3 & step 4 unwinds automatically
rc_f3, _, _ = run_tool(fr2, top2, ["rollback", "5"], extra_env={"SNAPSHOT_ROLLBACK_FAIL_AFTER": "3"})
_, st_f3, _ = run_tool(fr2, top2, ["status"])
rc_f4, _, _ = run_tool(fr2, top2, ["rollback", "5"], extra_env={"SNAPSHOT_ROLLBACK_FAIL_AFTER": "4"})
_, st_f4, _ = run_tool(fr2, top2, ["status"])

# Hard kill (SIGKILL / power loss) after step 3 -> @ is missing, status names it, --cancel recovers!
rc_k3, _, _ = run_tool(fr2, top2, ["rollback", "5"], extra_env={"SNAPSHOT_ROLLBACK_KILL_AFTER": "3"})
_, st_k3_out, _ = run_tool(fr2, top2, ["status"])
st_k3 = json.loads(st_k3_out)
rc_c3, _, _ = run_tool(fr2, top2, ["rollback", "--cancel"])
_, st_c3_out, _ = run_tool(fr2, top2, ["status"])
st_c3 = json.loads(st_c3_out)

# Hard kill after step 4 on a kernel-crossing rollback -> ESP mismatch named in status problems, --cancel recovers!
rc_k4, _, _ = run_tool(fr2, top2, ["rollback", "5"], extra_env={"SNAPSHOT_ROLLBACK_KILL_AFTER": "4"})
_, st_k4_out, _ = run_tool(fr2, top2, ["status"])
st_k4 = json.loads(st_k4_out)
rc_c4, _, _ = run_tool(fr2, top2, ["rollback", "--cancel"])
_, st_c4_out, _ = run_tool(fr2, top2, ["status"])
st_c4 = json.loads(st_c4_out)

# Hard kill after step 5 -> pending rollback with matching ESP, --cancel restores both /boot (7.3.7) and @ (256)!
rc_k5, _, _ = run_tool(fr2, top2, ["rollback", "5"], extra_env={"SNAPSHOT_ROLLBACK_KILL_AFTER": "5"})
_, st_k5_out, _ = run_tool(fr2, top2, ["status"])
st_k5 = json.loads(st_k5_out)
rc_c5, _, _ = run_tool(fr2, top2, ["rollback", "--cancel"])
_, st_c5_out, _ = run_tool(fr2, top2, ["status"])
st_c5 = json.loads(st_c5_out)
boot_after_c5 = json.load(open(os.path.join(fr2, "boot/EFI/Linux/arch-linux.efi")))

check("faults.and.kills",
      json.loads(p_lck_out)["ok"] is False and rc_lck == 4
      and rc_f3 == 1 and json.loads(st_f3)["rollback"]["pending"] is False
      and rc_f4 == 1 and json.loads(st_f4)["rollback"]["pending"] is False
      and rc_k3 == 99 and st_k3["rollback"]["pending"] is True
      and any("@ missing" in p for p in st_k3["problems"])
      and rc_c3 == 0 and st_c3["rollback"]["pending"] is False and st_c3["problems"] == []
      and rc_k4 == 99 and st_k4["rollback"]["pending"] is True
      and any("ESP does not match" in p for p in st_k4["problems"])
      and rc_c4 == 0 and st_c4["rollback"]["pending"] is False and st_c4["problems"] == []
      and rc_k5 == 99 and st_k5["rollback"]["pending"] is True and st_k5["problems"] == []
      and rc_c5 == 0 and st_c5["rollback"]["pending"] is False
      and boot_after_c5 == {"uname": "7.3.7-arch1-1", "signed": True},
      (rc_lck, st_k3["problems"], rc_c3, st_k4["problems"], rc_c4, st_k5["problems"], rc_c5, boot_after_c5))

if fails:
    print("SNAPSHOT_ROLLBACK RESULT FAIL (%s)" % ", ".join(fails))
    sys.exit(1)
print("SNAPSHOT_ROLLBACK RESULT PASS")
PY

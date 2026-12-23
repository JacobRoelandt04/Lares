#!/usr/bin/env bash
# /home file history and selective restore (`tools/snapshot/root/home_history.py`, contract section 12), proven WITHOUT root on a
# fake btrfs root with stateful `snapper -c home` and `btrfs` stubs.
#
#   tools/dev/snapshot_home_probe.sh                last line: SNAPSHOT_HOME RESULT PASS|FAIL
#   ARM=<name> tools/dev/snapshot_home_probe.sh     a fault in a COPY of the tool; must end FAIL on the arm's own check
#   ARM=all tools/dev/snapshot_home_probe.sh        every ARM; SNAPSHOT_HOME ARMS PASS when each failed as it must
#
# ARMs:
#   traversal      `..` path segments are allowed in `clean_relpath`          -> `security.confinement` FAILS
#   symlinkescape  ancestor symlinks inside /home/<user> are followed         -> `security.confinement` FAILS
#   suidkeep       restored regular files preserve setuid/setgid mode bits    -> `restore.beside.and.suid` FAILS
#   nosafetysnap   `home-replace` overwrites without taking a safety snapshot -> `restore.replace.safety` FAILS
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=SNAPSHOT_HOME

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in \
        "traversal security.confinement" \
        "symlinkescape security.confinement" \
        "suidkeep restore.beside.and.suid" \
        "nosafetysnap restore.replace.safety"
    do
        arm=${a% *}; chk=${a#* }
        res=$(ARM=$arm bash "$0" 2>&1)
        if printf '%s\n' "$res" | tail -1 | grep -q 'RESULT PASS'; then
            echo "  ARM $arm: PASSED (it must fail)"; bad=1
        elif ! printf '%s\n' "$res" | grep -qE "^SHP $chk FAIL"; then
            echo "  ARM $arm: failed, but not on its own check ($chk)"; bad=1
        else
            echo "  ARM $arm: failed as it must ($chk)"
        fi
    done
    [ "$bad" = 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
    echo "$NAME ARMS FAIL"; exit 1
fi
ARM=${ARM:-}

SB=${SANDBOX:-/tmp/lares-sbx-snap-h}
mkdir -p "$SB" || exit 1
W=$(mktemp -d "$SB/shp.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

mkdir -p "$W/tools"
cp -a tools/snapshot tools/lib "$W/tools/"
find "$W/tools" -name __pycache__ -prune -exec rm -rf {} +
SRC=$W/tools/snapshot/root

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
    traversal)
        patch_file "$SRC/home_history.py" '    if any(not seg or seg in (".", "..") for seg in parts):
        raise Refused("path may not contain '\''.'\'' or '\''..'\'' segments", code=4)' '    if False:
        pass'
        ;;
    symlinkescape)
        patch_file "$SRC/home_history.py" '        try:
            st = os.lstat(cur)' '        try:
            st = os.stat(cur)'
        ;;
    suidkeep)
        patch_file "$SRC/home_history.py" '        safe_mode = (st.st_mode & 0o0777) or 0o600' '        safe_mode = (st.st_mode & 0o7777) or 0o600'
        ;;
    nosafetysnap)
        patch_file "$SRC/home_history.py" '            rc, out, err = _snapper_home_call(
                ctx,
                ["create", "--type", "single", "--print-number", "--cleanup-algorithm", "number",
                 "--description", desc, "--userdata", "lares=home-restore"],
            )' '            rc, out, err = (0, "999\n", "")'
        ;;
    *)
        echo "unknown ARM $ARM"; exit 2
        ;;
esac

W=$W SRC=$SRC NAME=$NAME python3 -B - <<'PY'
import datetime
import json
import os
import pwd
import shutil
import stat
import subprocess
import sys

W = os.environ["W"]
SRC = os.environ["SRC"]
NAME = os.environ["NAME"]
TOOL = os.path.join(SRC, "lares-snapshot-root")
CLI = os.path.join(W, "tools/snapshot/lares-snapshot")
ME = pwd.getpwuid(os.getuid())
BIN = os.path.join(W, "bin")
os.makedirs(BIN, exist_ok=True)

fails = []


def check(label, cond, detail=None):
    if cond:
        print("SHP %s PASS" % label)
    else:
        print("SHP %s FAIL  %r" % (label, detail))
        fails.append(label)


SNAPPER_STUB = r'''#!/usr/bin/env python3
import datetime, json, os, shutil, sys

FR = os.environ["LARES_FAKE_ROOT"]
args = sys.argv[1:]
cfg = "root"
rest = []
i = 0
while i < len(args):
    a = args[i]
    if a in ("--no-dbus", "--utc", "--jsonout"):
        i += 1
    elif a == "-c":
        cfg = args[i + 1]
        i += 2
    else:
        rest.append(a)
        i += 1

if rest[:1] == ["--version"]:
    print("snapper 0.13.2")
    sys.exit(0)

state_file = os.path.join(FR, ".stub_snapper_%s.json" % cfg)
if not os.path.isfile(state_file):
    sys.stderr.write("Config '%s' not found.\n" % cfg)
    sys.exit(1)
st = json.load(open(state_file))
verb = rest[0] if rest else ""
if verb == "list":
    print(json.dumps({cfg: st["rows"]}))
    sys.exit(0)
if verb == "create":
    desc = ""
    ud = {}
    j = 1
    while j < len(rest):
        if rest[j] == "--description":
            desc = rest[j + 1]; j += 2
        elif rest[j] == "--userdata":
            for kv in rest[j + 1].split(","):
                if "=" in kv:
                    k, v = kv.split("=", 1)
                    ud[k] = v
            j += 2
        elif rest[j] in ("--type", "--cleanup-algorithm", "--pre-number"):
            j += 2
        else:
            j += 1
    num = st["next_num"]
    st["next_num"] = num + 1
    st["clock"] += 60
    dt = datetime.datetime.fromtimestamp(st["clock"], tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    subvol = "/home" if cfg == "home" else "/"
    snap_base = os.path.join(FR, "home/.snapshots" if cfg == "home" else ".snapshots", str(num), "snapshot")
    src_base = os.path.join(FR, "home" if cfg == "home" else "")
    os.makedirs(os.path.dirname(snap_base), exist_ok=True)
    shutil.copytree(src_base, snap_base, symlinks=True, ignore=shutil.ignore_patterns(".snapshots", ".stub_*"))
    st["rows"].append({
        "subvolume": subvol, "number": num, "default": False, "active": False, "type": "single",
        "pre-number": None, "date": dt, "user": "root", "used-space": None, "cleanup": "number",
        "description": desc, "userdata": ud or None,
    })
    json.dump(st, open(state_file, "w"))
    if "--print-number" in rest:
        print(num)
    sys.exit(0)
sys.exit(1)
'''

BTRFS_STUB = r'''#!/usr/bin/env python3
import sys
args = sys.argv[1:]
if args[:2] == ["inspect-internal", "rootid"]:
    print("256")
    sys.exit(0)
if args[:2] == ["subvolume", "list"]:
    print("ID 256 gen 10 top level 5 path @")
    print("ID 257 gen 10 top level 5 path @home")
    sys.exit(0)
sys.exit(1)
'''

for fn, content in (("snapper", SNAPPER_STUB), ("btrfs", BTRFS_STUB)):
    p = os.path.join(BIN, fn)
    open(p, "w").write(content)
    os.chmod(p, 0o755)

fr = os.path.join(W, "root")
user_home_rel = ME.pw_dir.lstrip("/")
live_home = os.path.join(fr, user_home_rel)
for d in ("etc/snapper/configs", "run/lares", ".snapshots", "home/.snapshots", "usr/local/lib/lares/snapshot", "proc/self"):
    os.makedirs(os.path.join(fr, d), exist_ok=True)
os.makedirs(os.path.join(live_home, "Documents"), exist_ok=True)
open(os.path.join(fr, "etc/snapper/configs/root"), "w").write('SUBVOLUME="/"\nFSTYPE="btrfs"\n')
open(os.path.join(fr, "usr/local/lib/lares/snapshot/user"), "w").write(ME.pw_name + "\n")
shutil.copy2(TOOL, os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"))
os.chmod(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
open(os.path.join(fr, "proc/self/mountinfo"), "w").write(
    "45 1 0:38 /@ / rw - btrfs /dev/mapper/cryptroot rw,subvolid=256,subvol=/@\n"
    "42 45 0:38 /@home /home rw - btrfs /dev/mapper/cryptroot rw,subvolid=257,subvol=/@home\n"
)
json.dump({"next_num": 1, "clock": 1797000000, "rows": []}, open(os.path.join(fr, ".stub_snapper_root.json"), "w"))

pkcheck_stub = os.path.join(BIN, "pkcheck")
open(pkcheck_stub, "w").write('#!/bin/sh\nexit 0\n')
os.chmod(pkcheck_stub, 0o755)
pkexec_stub = os.path.join(BIN, "pkexec")
open(pkexec_stub, "w").write('#!/bin/sh\nshift\nexec "%s" -B "%s" "$@"\n' % (sys.executable, TOOL))
os.chmod(pkexec_stub, 0o755)

tool_args = "--root %s --backend btrfs --snapper %s --btrfs %s" % (fr, os.path.join(BIN, "snapper"), os.path.join(BIN, "btrfs"))
env = dict(
    os.environ,
    LARES_FAKE_ROOT=fr,
    LARES_SNAPSHOT_ROOT=fr,
    LARES_SNAPSHOT_PKCHECK=pkcheck_stub,
    LARES_SNAPSHOT_PKEXEC=pkexec_stub,
    LARES_SNAPSHOT_TOOL_ARGS=tool_args,
)


def run_cli(argv, stdin_text=""):
    r = subprocess.run([sys.executable, "-B", CLI] + list(argv), input=stdin_text, capture_output=True, text=True, env=env, timeout=20)
    return r.returncode, r.stdout, r.stderr


def take_home_snap(desc="timeline"):
    r = subprocess.run([os.path.join(BIN, "snapper"), "-c", "home", "create", "--print-number", "--description", desc],
                       capture_output=True, text=True, env=env, check=True)
    return r.stdout.strip()


# 1. Before snapper `home` config exists -> available: False, clean status
rc_s0, out_s0, _ = run_cli(["home", "status", "--json"])
st0 = json.loads(out_s0)
check("status.no_home_config", rc_s0 == 0 and st0["ok"] is True and st0["available"] is False, st0)

# Enable snapper `home` config and create 4 hourly snapshots:
#   #1: notes.md v1, deleted.txt present, tool.bin with suid 0o4755
#   #2: identical to #1 (must collapse into 1 version with #1..#2!)
#   #3: notes.md v2, deleted.txt removed
#   live: notes.md v3
open(os.path.join(fr, "etc/snapper/configs/home"), "w").write('SUBVOLUME="/home"\nFSTYPE="btrfs"\n')
json.dump({"next_num": 1, "clock": 1797000000, "rows": []}, open(os.path.join(fr, ".stub_snapper_home.json"), "w"))

notes_p = os.path.join(live_home, "Documents/notes.md")
del_p = os.path.join(live_home, "Documents/deleted.txt")
suid_p = os.path.join(live_home, "Documents/tool.bin")
open(notes_p, "w").write("version one\n")
open(del_p, "w").write("important lost file\n")
open(suid_p, "w").write("binary\n")
os.chmod(suid_p, 0o4755)
os.utime(notes_p, (1797000000, 1797000000))

s1 = take_home_snap("timeline")
s2 = take_home_snap("timeline")  # identical to s1

open(notes_p, "w").write("version two — longer\n")
os.utime(notes_p, (1797003600, 1797003600))
os.unlink(del_p)
s3 = take_home_snap("timeline")

open(notes_p, "w").write("version three — live\n")
os.utime(notes_p, (1797007200, 1797007200))

# Ensure setuid bit is set inside snapshot #1's copy of tool.bin
snap1_suid = os.path.join(fr, "home/.snapshots", s1, "snapshot", os.path.relpath(live_home, os.path.join(fr, "home")), "Documents/tool.bin")
os.chmod(snap1_suid, 0o4755)

# 2. Status + browse (discovers deleted.txt!) + versions (collapses #1..#2!)
rc_s1, out_s1, _ = run_cli(["home", "status", "--json"])
st1 = json.loads(out_s1)
rc_br, out_br, _ = run_cli(["home", "ls", "Documents", "--json"])
br = json.loads(out_br)
by_name = {e["name"]: e for e in br.get("entries", [])}

rc_vr, out_vr, _ = run_cli(["home", "versions", "Documents/notes.md", "--json"])
vr = json.loads(out_vr)
vers = vr.get("versions", [])

check("browse.and.versions",
      rc_s1 == 0 and st1["available"] is True and st1["count"] == 3 and st1["newest"] == s3
      and rc_br == 0 and by_name["notes.md"]["existsNow"] is True
      and by_name["deleted.txt"]["existsNow"] is False and by_name["deleted.txt"]["lastSnap"] == s2
      and rc_vr == 0 and len(vers) == 2
      and vers[0]["snap"] == s3 and vers[0]["firstSnap"] == s3 and vers[0]["matchesLive"] is False
      and vers[1]["snap"] == s2 and vers[1]["firstSnap"] == s1,
      (st1, by_name, vers))

# 3. Restore beside (non-destructive, creates distinct copy on collision, strips setuid 04755)
rc_rb1, out_rb1, err_rb1 = run_cli(["home", "restore", s1, "Documents/notes.md", "--json"])
rb1 = json.loads(out_rb1) if rc_rb1 == 0 else {}
rc_rb2, out_rb2, _ = run_cli(["home", "restore", s1, "Documents/notes.md", "--json"])
rb2 = json.loads(out_rb2) if rc_rb2 == 0 else {}
rc_rbs, out_rbs, _ = run_cli(["home", "restore", s1, "Documents/tool.bin", "--json"])
rbs = json.loads(out_rbs) if rc_rbs == 0 else {}
suid_restored_p = os.path.join(live_home, rbs.get("restoredTo", "MISSING"))
suid_mode = os.lstat(suid_restored_p).st_mode if os.path.lexists(suid_restored_p) else 0

check("restore.beside.and.suid",
      rc_rb1 == 0 and rb1.get("mode") == "beside"
      and open(os.path.join(live_home, rb1["restoredTo"])).read() == "version one\n"
      and open(notes_p).read() == "version three — live\n"
      and rc_rb2 == 0 and rb2["restoredTo"] != rb1["restoredTo"]
      and rc_rbs == 0 and (suid_mode & (stat.S_ISUID | stat.S_ISGID)) == 0,
      (rc_rb1, rb1, err_rb1, rb2, rbs, oct(suid_mode)))

# 4. Replace in-place (`--replace --yes`): takes a `snapper -c home` safety snapshot FIRST, then replaces notes.md
snaps_before = len(json.load(open(os.path.join(fr, ".stub_snapper_home.json")))["rows"])
rc_rp, out_rp, err_rp = run_cli(["home", "restore", s3, "Documents/notes.md", "--replace", "--yes", "--json"])
rp = json.loads(out_rp) if rc_rp == 0 else {}
snaps_after_rows = json.load(open(os.path.join(fr, ".stub_snapper_home.json")))["rows"]

check("restore.replace.safety",
      rc_rp == 0 and rp.get("mode") == "replace"
      and len(snaps_after_rows) == snaps_before + 1
      and snaps_after_rows[-1].get("userdata") == {"lares": "home-restore"}
      and open(notes_p).read() == "version two — longer\n",
      (rc_rp, rp, err_rp, len(snaps_after_rows), snaps_before))

# 5. Security confinement: reject `..`, leading `/`, `.snapshots`, and symlink ancestor escape (`~/escape -> /etc`)
os.symlink(os.path.join(fr, "etc"), os.path.join(live_home, "escape"))
# Also plant an escape symlink inside snapshot #1
snap1_home = os.path.join(fr, "home/.snapshots", s1, "snapshot", os.path.relpath(live_home, os.path.join(fr, "home")))
os.symlink(os.path.join(fr, "etc"), os.path.join(snap1_home, "escape"))

rc_t1, _, _ = run_cli(["home", "versions", "../etc/passwd", "--json"])
rc_t2, _, _ = run_cli(["home", "versions", "/etc/passwd", "--json"])
rc_t3, _, _ = run_cli(["home", "ls", ".snapshots", "--json"])
rc_t4, _, _ = run_cli(["home", "ls", "escape/snapper", "--json"])
rc_t5, _, _ = run_cli(["home", "restore", s1, "escape/snapper/configs/root", "--json"])

check("security.confinement",
      rc_t1 == 4 and rc_t2 == 4 and rc_t3 == 4 and rc_t4 == 4 and rc_t5 == 4,
      (rc_t1, rc_t2, rc_t3, rc_t4, rc_t5))

if fails:
    print("%s RESULT FAIL (%s)" % (NAME, ", ".join(fails)))
    sys.exit(1)
print("%s RESULT PASS" % NAME)
PY

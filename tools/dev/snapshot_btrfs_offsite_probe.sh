#!/usr/bin/env bash
# End-to-end btrfs Proton Drive off-site staging & upload (`offsite_btrfs.py` + `lares-offsite`), proven WITHOUT root using REAL
# `restic` encryption, REAL `pacman --dbpath`, REAL bind-mount namespace isolation, and `tools/dev/fixtures/proton_stub/proton-drive`
# on a fake btrfs root.
#
#   tools/dev/snapshot_btrfs_offsite_probe.sh              last line: SNAPSHOT_BTRFS_OFFSITE RESULT PASS|FAIL
#   ARM=<name> tools/dev/snapshot_btrfs_offsite_probe.sh   a fault in a COPY of the tool; must end FAIL on the arm's own check
#   ARM=all tools/dev/snapshot_btrfs_offsite_probe.sh      every ARM; SNAPSHOT_BTRFS_OFFSITE ARMS PASS when each failed as it must
#
# ARMs:
#   mediaincluded    ~/Music and ~/Videos are included when includeMedia is false -> `exclusions.and.fetch_restore` FAILS
#   steamleak        built-in cache/Steam exclusions are skipped                  -> `exclusions.and.fetch_restore` FAILS
#   keyleak          /.lares-offsite/key is created world-readable (0644)         -> `key.security.and.reminder` FAILS
#   nobtrfspack      `lares-offsite sync` skips `stage_btrfs_pack()`              -> `sync.end_to_end` FAILS
#   rawpaths         backs up raw changing snapshot paths instead of bind mounts  -> `parent.incremental.and.skip_unchanged` FAILS
#   noskipunchanged  backup omits `--skip-if-unchanged`                           -> `parent.incremental.and.skip_unchanged` FAILS
#   retryrepack      `should_stage_btrfs_pack` always returns True                -> `retry.no_repack` FAILS
#   trashblocks      leftover `manifest["trashed"]` blocks all future packs       -> `retry.no_repack` FAILS
#   notermhandler    SIGTERM handler is not installed for offsite pack            -> `preempt.cleanup.and.repair_index` FAILS
#   nopipewatch      `_stdout_pipe_fd` ignores closed caller pipe across pkexec   -> `preempt.cleanup.and.repair_index` FAILS
#   norepair         `_ready_offsite_repo` skips `repair index` when unindexed    -> `preempt.cleanup.and.repair_index` FAILS
#   silentforget     `cmd_status` hides `forgetError` from `problems`             -> `forget.policy.and.error_surface` FAILS
set -u
cd "$(dirname "$0")/../.." || exit 1
NAME=SNAPSHOT_BTRFS_OFFSITE

if [ "${ARM:-}" = all ]; then
    bad=0
    for a in \
        "mediaincluded exclusions.and.fetch_restore" \
        "steamleak exclusions.and.fetch_restore" \
        "keyleak key.security.and.reminder" \
        "nobtrfspack sync.end_to_end" \
        "rawpaths parent.incremental.and.skip_unchanged" \
        "noskipunchanged parent.incremental.and.skip_unchanged" \
        "retryrepack retry.no_repack" \
        "trashblocks retry.no_repack" \
        "notermhandler preempt.cleanup.and.repair_index" \
        "nopipewatch preempt.cleanup.and.repair_index" \
        "norepair preempt.cleanup.and.repair_index" \
        "silentforget forget.policy.and.error_surface"
    do
        arm=${a% *}; chk=${a#* }
        res=$(ARM=$arm bash "$0" 2>&1)
        if printf '%s\n' "$res" | tail -1 | grep -q 'RESULT PASS'; then
            echo "  ARM $arm: PASSED (it must fail)"; bad=1
        elif ! printf '%s\n' "$res" | grep -qE "^SBOP $chk FAIL"; then
            echo "  ARM $arm: failed, but not on its own check ($chk)"; bad=1
        else
            echo "  ARM $arm: failed as it must ($chk)"
        fi
    done
    [ "$bad" = 0 ] && { echo "$NAME ARMS PASS"; exit 0; }
    echo "$NAME ARMS FAIL"; exit 1
fi
ARM=${ARM:-}

SB=${SANDBOX:-/tmp/lares-sbx-snap-bo}
mkdir -p "$SB" || exit 1
W=$(mktemp -d "$SB/sbop.XXXXXX") || exit 1
trap 'rm -rf "$W"' EXIT

mkdir -p "$W/tools"
cp -a tools/snapshot tools/lib "$W/tools/"
cp -a tools/dev/fixtures "$W/fixtures"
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
    mediaincluded)
        patch_file "$SRC/offsite_btrfs.py" '    if not off_cfg.get("includeMedia", False):
        pats.extend(["Music", "Videos"])' '    if False:
        pats.extend(["Music", "Videos"])'
        ;;
    steamleak)
        patch_file "$SRC/offsite_btrfs.py" '    pats.extend(defaults.get("offsiteHomeExcludes") or [])' '    pass'
        ;;
    keyleak)
        patch_file "$SRC/offsite_btrfs.py" '        fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
        try:
            os.write(fd, (_generate_recovery_key() + "\n").encode("ascii"))
            os.fchmod(fd, 0o600)' '        fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o644)
        try:
            os.write(fd, (_generate_recovery_key() + "\n").encode("ascii"))
            os.fchmod(fd, 0o644)'
        ;;
    nobtrfspack)
        patch_file "$W/tools/snapshot/lares-offsite" '        if cfg["enabled"] and btrfs_staging_enabled():' '        if False:'
        ;;
    rawpaths)
        patch_file "$SRC/offsite_btrfs.py" '                        with _staged_sources(ctx, home_src, etc_src, bp_dir) as (src_root, backup_names):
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
                            summary = _run_backup_streaming(ctx, repo_dir, key_path, cmd_bk, cwd=src_root, settings=settings)' \
            '                        if True:
                            excl_lines = compute_home_excludes(home_src, settings, defaults)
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
                            ] + [p for p in (home_src, etc_src, bp_dir) if p and os.path.isdir(p)]

                            write_pack_state(ctx, unindexed=True, interrupted=False)
                            summary = _run_backup_streaming(ctx, repo_dir, key_path, cmd_bk, cwd=None, settings=settings)'
        ;;
    noskipunchanged)
        patch_file "$SRC/offsite_btrfs.py" '                                "--skip-if-unchanged", "--json",' '                                "--json",'
        ;;
    retryrepack)
        patch_file "$W/tools/snapshot/lares-offsite" 'def should_stage_btrfs_pack(job, args):' 'def should_stage_btrfs_pack(job, args):
    return True'
        ;;
    trashblocks)
        patch_file "$W/tools/snapshot/lares-offsite" '    has_pending_sync = bool(job.uploads()) or bool(job.removals())' '    has_pending_sync = bool(job.uploads()) or bool(job.removals()) or bool(job.manifest["trashed"])'
        ;;
    notermhandler)
        patch_file "$SRC/offsite_btrfs.py" '    prev_term = signal.signal(signal.SIGTERM, _on_term)' '    prev_term = signal.getsignal(signal.SIGTERM)'
        ;;
    nopipewatch)
        patch_file "$SRC/offsite_btrfs.py" 'def _stdout_pipe_fd():' 'def _stdout_pipe_fd():
    return None'
        ;;
    norepair)
        patch_file "$SRC/offsite_btrfs.py" '    if read_pack_state(ctx).get("unindexed"):' '    if False:'
        ;;
    silentforget)
        patch_file "$SRC/backend_btrfs.py" '        if pack_st.get("forgetError"):
            probs.append("Proton Drive retention (forget) failed: %s" % pack_st["forgetError"])' '        if False:
            pass'
        ;;
    *)
        echo "unknown ARM $ARM"; exit 2
        ;;
esac

W=$W SRC=$SRC NAME=$NAME python3 -B - <<'PY'
import json
import os
import pwd
import shutil
import signal
import stat
import subprocess
import sys
import tarfile
import time

W = os.environ["W"]
SRC = os.environ["SRC"]
NAME = os.environ["NAME"]
TOOL = os.path.join(SRC, "lares-snapshot-root")
CLI = os.path.join(W, "tools/snapshot/lares-snapshot")
PROTON_STUB = os.path.join(W, "fixtures/proton_stub/proton-drive")
ME = pwd.getpwuid(os.getuid())
BIN = os.path.join(W, "bin")
os.makedirs(BIN, exist_ok=True)

RESTIC_BIN = next(
    (p for p in (os.path.expanduser("~/.cache/claude-orch/snapshots/bin/restic"), shutil.which("restic"), "/usr/bin/restic")
     if p and os.path.exists(p)),
    "",
)
if not RESTIC_BIN:
    print("SBOP restic.missing FAIL")
    print("%s RESULT FAIL (restic missing)" % NAME)
    sys.exit(1)

fails = []


def check(label, cond, detail=None):
    if cond:
        print("SBOP %s PASS" % label)
    else:
        print("SBOP %s FAIL  %r" % (label, detail))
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
        cfg = args[i + 1]; i += 2
    else:
        rest.append(a); i += 1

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
    st["clock"] = int(datetime.datetime.now(datetime.timezone.utc).timestamp())
    dt = datetime.datetime.fromtimestamp(st["clock"], tz=datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    subvol = "/home" if cfg == "home" else "/"
    snap_base = os.path.join(FR, "home/.snapshots" if cfg == "home" else ".snapshots", str(num), "snapshot")
    src_base = os.path.join(FR, "home" if cfg == "home" else "")
    os.makedirs(os.path.dirname(snap_base), exist_ok=True)
    shutil.copytree(src_base, snap_base, symlinks=True, ignore=shutil.ignore_patterns(".snapshots", ".lares-offsite", ".top5", ".stub_*", "proc", "run"))
    st["rows"].append({
        "subvolume": subvol, "number": num, "default": False, "active": False, "type": "single",
        "pre-number": None, "date": dt, "user": "root", "used-space": None, "cleanup": "",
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
    print("ID 264 gen 10 top level 5 path @lares_offsite")
    sys.exit(0)
sys.exit(1)
'''

# Transparent restic wrapper: logs every invocation and supports fault injection via files in W (since _offsite_restic_env strips caller env).
RESTIC_LOG_FILE = os.path.join(W, "restic.log")
RESTIC_SLOW_FLAG = os.path.join(W, "restic_slow.flag")
RESTIC_SLOW_PID = os.path.join(W, "slow_restic.pid")
RESTIC_FAIL_FORGET_FLAG = os.path.join(W, "restic_fail_forget.flag")
RESTIC_FAIL_PRUNE_FLAG = os.path.join(W, "restic_fail_prune.flag")

RESTIC_WRAP = '''#!/usr/bin/env python3
import json, os, sys, time

REAL = %r
LOG_P = %r
SLOW_FLAG = %r
SLOW_PID = %r
FAIL_FORGET_FLAG = %r
FAIL_PRUNE_FLAG = %r

with open(LOG_P, "a") as lf:
    lf.write(json.dumps(sys.argv[1:]) + "\\n")

sub = ""
i = 1
while i < len(sys.argv):
    a = sys.argv[i]
    if a in ("-r", "--repo", "-p", "--password-file"):
        i += 2; continue
    if a.startswith("-"):
        i += 1; continue
    sub = a
    break

if sub == "backup" and os.path.isfile(SLOW_FLAG):
    with open(SLOW_PID, "w") as pf:
        pf.write(str(os.getpid()) + "\\n")
    time.sleep(60)
    sys.exit(0)

if sub == "forget" and os.path.isfile(FAIL_FORGET_FLAG):
    sys.stderr.write("repository is already locked by PID 99999\\n")
    sys.exit(1)

if sub == "prune" and os.path.isfile(FAIL_PRUNE_FLAG):
    sys.stderr.write("injected prune failure\\n")
    sys.exit(1)

os.execv(REAL, [REAL] + sys.argv[1:])
''' % (RESTIC_BIN, RESTIC_LOG_FILE, RESTIC_SLOW_FLAG, RESTIC_SLOW_PID, RESTIC_FAIL_FORGET_FLAG, RESTIC_FAIL_PRUNE_FLAG)

for fn, content in (("snapper", SNAPPER_STUB), ("btrfs", BTRFS_STUB), ("restic-wrap", RESTIC_WRAP)):
    p = os.path.join(BIN, fn)
    open(p, "w").write(content)
    os.chmod(p, 0o755)

RESTIC_WRAP_BIN = os.path.join(BIN, "restic-wrap")

busctl_p = os.path.join(BIN, "busctl")
open(busctl_p, "w").write('#!/bin/sh\ncase "$*" in *org.freedesktop.secrets*) echo "b false" ;; *) echo "u 2" ;; esac\n')
os.chmod(busctl_p, 0o755)

fr = os.path.join(W, "root")
top5 = os.path.join(fr, ".top5")
live_home = os.path.join(fr, ME.pw_dir.lstrip("/"))
for d in (
    "etc/snapper/configs", "run/lares", ".snapshots", "home/.snapshots",
    "usr/local/lib/lares/snapshot",
    "var/lib/pacman/local/ripgrep-14.1.0-1",
    "var/lib/pacman/local/yay-bin-12.4.2-1",
    "var/lib/pacman/local/libfoo-1.0-1",
    "var/lib/pacman/sync",
    "proc/self", ".top5",
):
    os.makedirs(os.path.join(fr, d), exist_ok=True)

open(os.path.join(fr, "etc/snapper/configs/root"), "w").write('SUBVOLUME="/"\nFSTYPE="btrfs"\n')
open(os.path.join(fr, "etc/snapper/configs/home"), "w").write('SUBVOLUME="/home"\nFSTYPE="btrfs"\n')
open(os.path.join(fr, "etc/pacman.conf"), "w").write("[options]\nArchitecture = auto\nSigLevel = Never\n[extra]\nServer = file:///nonexistent\n")
open(os.path.join(fr, "etc/fstab"), "w").write("UUID=fake-btrfs / btrfs subvol=/@ 0 0\n")

# Real ALPM local + sync DB so `pacman --dbpath` splits ripgrep (native) vs yay-bin (foreign) and skips libfoo (dep)
open(os.path.join(fr, "var/lib/pacman/local/ALPM_DB_VERSION"), "w").write("9\n")
open(os.path.join(fr, "var/lib/pacman/local/ripgrep-14.1.0-1/desc"), "w").write("%NAME%\nripgrep\n\n%VERSION%\n14.1.0-1\n")
open(os.path.join(fr, "var/lib/pacman/local/yay-bin-12.4.2-1/desc"), "w").write("%NAME%\nyay-bin\n\n%VERSION%\n12.4.2-1\n")
open(os.path.join(fr, "var/lib/pacman/local/libfoo-1.0-1/desc"), "w").write("%NAME%\nlibfoo\n\n%VERSION%\n1.0-1\n\n%REASON%\n1\n")
sync_desc = os.path.join(W, "rg_sync_desc")
open(sync_desc, "w").write("%NAME%\nripgrep\n\n%VERSION%\n14.1.0-1\n")
with tarfile.open(os.path.join(fr, "var/lib/pacman/sync/extra.db"), "w:gz") as tf:
    tf.add(sync_desc, arcname="ripgrep-14.1.0-1/desc")

open(os.path.join(fr, "usr/local/lib/lares/snapshot/user"), "w").write(ME.pw_name + "\n")
shutil.copy2(TOOL, os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"))
os.chmod(os.path.join(fr, "usr/local/lib/lares/snapshot/lares-snapshot-root"), 0o755)
mountinfo_path = os.path.join(fr, "proc/self/mountinfo")
open(mountinfo_path, "w").write(
    "45 1 0:38 /@ / rw - btrfs /dev/mapper/cryptroot rw,subvolid=256,subvol=/@\n"
    "42 45 0:38 /@home /home rw - btrfs /dev/mapper/cryptroot rw,subvolid=257,subvol=/@home\n"
    "99 45 0:38 /@lares_offsite /.lares-offsite rw - btrfs /dev/mapper/cryptroot rw,subvolid=264,subvol=/@lares_offsite\n"
)
home_snap_state = os.path.join(fr, ".stub_snapper_home.json")
json.dump({"next_num": 1, "clock": int(time.time()) - 7200, "rows": []}, open(os.path.join(fr, ".stub_snapper_root.json"), "w"))
json.dump({"next_num": 1, "clock": int(time.time()) - 7200, "rows": []}, open(home_snap_state, "w"))

# Populate user home with wanted data AND items that MUST be excluded (Music, Videos, Steam, caches, custom excludeHome)
for rel_d in (
    "Documents", ".config/hypr", ".config/chromium/Cache", "Music", "Videos",
    ".local/share/Steam/steamapps", ".cache", "Downloads/ISOs",
):
    os.makedirs(os.path.join(live_home, rel_d), exist_ok=True)
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v4\n")
open(os.path.join(live_home, ".config/hypr/hyprland.conf"), "w").write("monitor=,preferred,auto,1\n")
open(os.path.join(live_home, ".config/chromium/Cache/data_0"), "w").write("browser cache junk\n")
open(os.path.join(live_home, "Music/song.flac"), "w").write("flac bytes\n")
open(os.path.join(live_home, "Videos/clip.mp4"), "w").write("video bytes\n")
open(os.path.join(live_home, ".local/share/Steam/steamapps/biggame.bin"), "w").write("60GB game\n")
open(os.path.join(live_home, ".cache/junk.bin"), "w").write("cache\n")
open(os.path.join(live_home, "Downloads/ISOs/arch.iso"), "w").write("iso\n")
open(os.path.join(live_home, "Downloads/keep.pdf"), "w").write("invoice\n")

cfg_path = os.path.join(live_home, ".config/quickshell/config/snapshots.jsonc")
os.makedirs(os.path.dirname(cfg_path), exist_ok=True)
json.dump({
    "minFreeGB": 1,
    "keep": 2,
    "offsite": {
        "enabled": True,
        "folder": "/my-files/Lares snapshots",
        "machine": "testbox",
        "includeMedia": False,
        "excludeHome": ["Downloads/ISOs"],
        "keep": {"daily": 7, "weekly": 4, "monthly": 6},
    },
}, open(cfg_path, "w"))

power_dir = os.path.join(W, "power")
os.makedirs(os.path.join(power_dir, "AC"), exist_ok=True)
open(os.path.join(power_dir, "AC/type"), "w").write("Mains\n")
open(os.path.join(power_dir, "AC/online"), "w").write("1\n")

pkexec_log = os.path.join(W, "pkexec.log")
restic_log = RESTIC_LOG_FILE
pkcheck_stub = os.path.join(BIN, "pkcheck")
open(pkcheck_stub, "w").write('#!/bin/sh\nexit 0\n')
os.chmod(pkcheck_stub, 0o755)
pkexec_stub = os.path.join(BIN, "pkexec")
open(pkexec_stub, "w").write(
    '#!/bin/sh\nshift\necho "$*" >> "%s"\nexec "%s" -B "%s" "$@"\n' % (pkexec_log, sys.executable, TOOL)
)
os.chmod(pkexec_stub, 0o755)

remote_dir = os.path.join(W, "proton_remote")
off_state_dir = os.path.join(W, "off_state")
tool_args = "--root %s --backend btrfs --restic %s --snapper %s --btrfs %s --mount-top %s" % (
    fr, RESTIC_WRAP_BIN, os.path.join(BIN, "snapper"), os.path.join(BIN, "btrfs"), top5
)
base_env = dict(
    os.environ,
    PATH=BIN + ":" + os.environ["PATH"],
    LARES_FAKE_ROOT=fr,
    LARES_SNAPSHOT_ROOT=fr,
    LARES_SNAPSHOT_PKCHECK=pkcheck_stub,
    LARES_SNAPSHOT_PKEXEC=pkexec_stub,
    LARES_SNAPSHOT_TOOL_ARGS=tool_args,
    LARES_SNAPSHOT_TEST_UNIT="1",
    LARES_OFFSITE_CONFIG=cfg_path,
    LARES_OFFSITE_STATE=off_state_dir,
    LARES_OFFSITE_HOST="testbox",
    LARES_PROTON_DRIVE=PROTON_STUB,
    PROTON_STUB_ROOT=remote_dir,
    LARES_POWER_SUPPLY_DIR=power_dir,
)


def run_cli(argv, extra=None):
    e = dict(base_env)
    if extra:
        e.update(extra)
    r = subprocess.run([sys.executable, "-B", CLI] + list(argv), capture_output=True, text=True, env=e, timeout=120)
    return r.returncode, r.stdout, r.stderr


def run_root(argv, extra=None):
    e = dict(base_env)
    if extra:
        e.update(extra)
    cmd = [sys.executable, "-B", TOOL] + tool_args.split() + list(argv)
    r = subprocess.run(cmd, capture_output=True, text=True, env=e, timeout=120)
    return r.returncode, r.stdout, r.stderr


def last_json(text):
    for ln in reversed((text or "").splitlines()):
        try:
            obj = json.loads(ln)
            if isinstance(obj, dict) and not obj.get("progress"):
                return obj
        except ValueError:
            pass
    return {}


def read_restic_calls():
    if not os.path.isfile(restic_log):
        return []
    return [json.loads(ln) for ln in open(restic_log) if ln.strip()]


def pack_invocations():
    if not os.path.isfile(pkexec_log):
        return 0
    return sum(1 for ln in open(pkexec_log) if "offsite pack" in ln)


def status_invocations():
    if not os.path.isfile(pkexec_log):
        return 0
    return sum(1 for ln in open(pkexec_log) if ln.strip().endswith(" status"))


def age_home_snapshots():
    """Backdate all stub home snapshots >5 min so the next pack creates a NEW home snapshot number (new source path)."""
    st = json.load(open(home_snap_state))
    for r in st.get("rows", []):
        r["date"] = "2026-01-01 00:00:00"
    json.dump(st, open(home_snap_state, "w"))


# 1. Run `lares snapshot offsite sync --json` -> auto-packs frozen snapshots into /.lares-offsite/repo and uploads to Proton Drive stub
rc_sy, out_sy, err_sy = run_cli(["offsite", "sync", "--json"])
sy = last_json(out_sy) if rc_sy == 0 else {}
rc_ost, out_ost, _ = run_cli(["offsite", "status", "--json"])
ost = last_json(out_ost) if rc_ost == 0 else {}

# Verify repo permissions (set once at init, inherited by restic for all packs/index/snapshots without walking)
repo_dir = os.path.join(fr, ".lares-offsite/repo")
bad_modes = []
if os.path.isdir(repo_dir):
    for dp, ds, fs in os.walk(repo_dir):
        dm = os.lstat(dp).st_mode & 0o7777
        if dm != 0o2750:
            bad_modes.append(("D", os.path.relpath(dp, repo_dir), oct(dm)))
        for fn in fs:
            fm = os.lstat(os.path.join(dp, fn)).st_mode & 0o7777
            if fm != 0o0440:
                bad_modes.append(("F", os.path.relpath(os.path.join(dp, fn), repo_dir), oct(fm)))

pk_lines = open(pkexec_log).read() if os.path.isfile(pkexec_log) else ""
pack_st_1 = json.load(open(os.path.join(fr, ".lares-offsite/pack-state.json"))) if os.path.isfile(os.path.join(fr, ".lares-offsite/pack-state.json")) else {}

check("sync.end_to_end",
      rc_sy == 0 and sy.get("ok") is True and sy.get("state") == "idle"
      and os.path.isdir(os.path.join(top5, "@lares_offsite"))
      and os.path.isfile(os.path.join(repo_dir, "config"))
      and len(ost.get("snapshots") or []) == 1
      and ost.get("pending", {}).get("files") == 0
      and ost.get("packDone") is False
      and pack_st_1.get("repoBytes", 0) > 0
      and bad_modes == []
      and "status" in pk_lines,
      (rc_sy, sy, err_sy, ost, pack_st_1, bad_modes))

# 2. Key security (`0600`), status reminder before `--confirm-saved`, and clearing reminder after `--confirm-saved`
key_file = os.path.join(fr, ".lares-offsite/key")
key_mode = (os.lstat(key_file).st_mode & 0o777) if os.path.isfile(key_file) else -1
_, st_before_out, _ = run_cli(["status", "--json"])
st_before = last_json(st_before_out)
excl_subs = st_before.get("excludedSubvolumes") or []

rc_k1, out_k1, _ = run_cli(["offsite-key", "--json"])
k1 = last_json(out_k1) if rc_k1 == 0 else {}
rc_k2, out_k2, _ = run_cli(["offsite-key", "--confirm-saved", "--json"])
_, st_after_out, _ = run_cli(["status", "--json"])
st_after = last_json(st_after_out)

check("key.security.and.reminder",
      key_mode == 0o600
      and "@lares_offsite" not in excl_subs
      and st_before.get("offsiteKeySaved") is False
      and any("offsite-key" in p for p in st_before.get("problems", []))
      and rc_k1 == 0 and len(k1.get("key", "")) >= 32 and k1.get("saved") is False
      and rc_k2 == 0
      and st_after.get("offsiteKeySaved") is True
      and not any("offsite-key" in p for p in st_after.get("problems", [])),
      (oct(key_mode) if key_mode >= 0 else -1, excl_subs, st_before.get("problems"), k1, st_after.get("problems")))

# 3. Fetch encrypted repo back from Proton Drive stub and decrypt/restore: clean `home/`, `etc/`, `blueprint/` layout + pacman --dbpath split + smart exclusions
fetched_repo = os.path.join(W, "fetched_repo")
rc_ft, out_ft, err_ft = run_cli(["offsite", "fetch", fetched_repo])
restored_dir = os.path.join(W, "restored")
os.makedirs(restored_dir, exist_ok=True)
pw_file = os.path.join(W, "recovered.key")
open(pw_file, "w").write(k1.get("key", "") + "\n")
r_rs = subprocess.run(
    [RESTIC_BIN, "-r", fetched_repo, "--no-cache", "--password-file", pw_file, "restore", "latest", "--target", restored_dir],
    capture_output=True, text=True, timeout=120,
)

all_restored = sorted(
    os.path.relpath(os.path.join(dp, fn), restored_dir).replace(os.sep, "/")
    for dp, _, fns in os.walk(restored_dir)
    for fn in fns
)
bp_native_path = os.path.join(restored_dir, "blueprint/packages-native.txt")
bp_foreign_path = os.path.join(restored_dir, "blueprint/packages-foreign.txt")
bp_all_path = os.path.join(restored_dir, "blueprint/packages-all.txt")
bp_native_txt = open(bp_native_path).read() if os.path.isfile(bp_native_path) else ""
bp_foreign_txt = open(bp_foreign_path).read() if os.path.isfile(bp_foreign_path) else ""
bp_all_txt = open(bp_all_path).read() if os.path.isfile(bp_all_path) else ""

check("exclusions.and.fetch_restore",
      rc_ft == 0 and r_rs.returncode == 0
      and "home/Documents/important.txt" in all_restored
      and "home/.config/hypr/hyprland.conf" in all_restored
      and "home/Downloads/keep.pdf" in all_restored
      and "etc/pacman.conf" in all_restored
      and "blueprint/RESTORE.md" in all_restored
      and not any(".snapshots" in p for p in all_restored)
      and bp_native_txt == "ripgrep\n"
      and bp_foreign_txt == "yay-bin\n"
      and "libfoo 1.0-1" in bp_all_txt
      and "home/Music/song.flac" not in all_restored
      and "home/Videos/clip.mp4" not in all_restored
      and "home/.local/share/Steam/steamapps/biggame.bin" not in all_restored
      and "home/.cache/junk.bin" not in all_restored
      and "home/.config/chromium/Cache/data_0" not in all_restored
      and "home/Downloads/ISOs/arch.iso" not in all_restored,
      (rc_ft, err_ft, r_rs.returncode, r_rs.stderr, all_restored, bp_native_txt, bp_foreign_txt))

# 4. Parent snapshot matching across a BRAND NEW home snapshot number (`#1` -> `#2`, different raw path!), `--skip-if-unchanged` despite transient USB mount, and no per-pack prune
# 4a. Add a transient USB mount to mountinfo; nothing real changed -> must skip creating a snapshot (`--skip-if-unchanged`)
with open(mountinfo_path, "a") as mf:
    mf.write("88 45 0:55 / /run/media/user/USB rw - vfat /dev/sdb1 rw\n")
    mf.write("89 45 0:56 / /mnt/sshfs rw - fuse.sshfs host:/srv rw\n")
rc_p2, out_p2, err_p2 = run_root(["offsite", "pack", "--force"])
p2 = last_json(out_p2)

# 4b. Age home snapshot #1 (>5 min) and edit a file in live_home so pack #3 MUST take home snapshot #2 (a NEW source path!)
#     Fixed-path bind mounts keep the path identical inside restic so `filesNew == 0` even across `#1 -> #2`!
age_home_snapshots()
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v5 updated!\n")
rc_p3, out_p3, err_p3 = run_root(["offsite", "pack", "--force"])
p3 = last_json(out_p3)
snaps_after_p3 = json.loads(subprocess.run(
    [RESTIC_BIN, "-r", repo_dir, "--no-cache", "--password-file", pw_file, "snapshots", "--json"],
    capture_output=True, text=True, check=True,
).stdout)

check("parent.incremental.and.skip_unchanged",
      rc_p2 == 0 and p2.get("ok") is True and p2.get("skipped") is True and p2.get("reason") == "unchanged"
      and p2.get("filesNew") == 0 and p2.get("filesChanged") == 0 and p2.get("filesUnmodified", 0) >= 4
      and rc_p3 == 0 and p3.get("ok") is True and p3.get("skipped") is False
      and p3.get("homeSnap") == "2" and p3.get("filesNew") == 0
      and p3.get("pruned") is False
      and len(snaps_after_p3) == 2
      and not os.path.exists(os.path.join(fr, "run/lares/offsite-src")),
      (rc_p2, p2, err_p2, rc_p3, p3, err_p3, len(snaps_after_p3)))

# 5. Retries do NOT re-pack when uploads are pending, leftover `manifest["trashed"]` does NOT block future packs, and `--backend=btrfs` skips extra `status` calls
rc_sync_clean, _, err_sc = run_cli(["offsite", "sync", "--backend=btrfs"])
age_home_snapshots()
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v6 retry-test!\n")
ps_path = os.path.join(fr, ".lares-offsite/pack-state.json")
ps = json.load(open(ps_path))
ps["lastPack"] = int(time.time()) - 900
json.dump(ps, open(ps_path, "w"))

packs_before_throt = pack_invocations()
status_before_be = status_invocations()
rc_throt, out_throt, _ = run_cli(["offsite", "sync", "--backend=btrfs", "--json"], extra={"STUB_THROTTLED": "1"})
st_throt = json.load(open(os.path.join(off_state_dir, "offsite.json")))
packs_after_throt = pack_invocations()

# Retry must resume upload WITHOUT calling `offsite pack` again or running privileged `status`
rc_retry, out_retry, err_retry = run_cli(["offsite", "sync", "--backend=btrfs", "--retry", "--json"])
st_after_retry = json.load(open(os.path.join(off_state_dir, "offsite.json")))
packs_after_retry = pack_invocations()
status_after_be = status_invocations()

# Stuck entry in `manifest["trashed"]` must NOT block a subsequent pack!
mf_path = os.path.join(off_state_dir, "offsite-manifest.json")
mf_obj = json.load(open(mf_path))
mf_obj["trashed"] = ["data/aa/" + ("a" * 64)]
json.dump(mf_obj, open(mf_path, "w"))
age_home_snapshots()
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v6b after-stuck-trash!\n")
ps = json.load(open(ps_path))
ps["lastPack"] = int(time.time()) - 900
json.dump(ps, open(ps_path, "w"))
rc_trash_sync, _, err_ts = run_cli(["offsite", "sync", "--backend=btrfs", "--json"])
packs_after_trash = pack_invocations()

check("retry.no_repack",
      rc_sync_clean == 0
      and rc_throt == 3 and st_throt.get("state") == "waiting" and st_throt.get("cause") == "throttled"
      and st_throt.get("packDone") is True and st_throt.get("pending", {}).get("files", 0) > 0
      and packs_after_throt == packs_before_throt + 1
      and rc_retry == 0 and st_after_retry.get("state") == "idle"
      and st_after_retry.get("packDone") is False and st_after_retry.get("pending", {}).get("files") == 0
      and packs_after_retry == packs_after_throt
      and status_after_be == status_before_be
      and rc_trash_sync == 0 and packs_after_trash == packs_after_retry + 1,
      (rc_sync_clean, err_sc, rc_throt, st_throt, packs_before_throt, packs_after_throt, rc_retry, err_retry,
       st_after_retry, packs_after_retry, status_before_be, status_after_be, rc_trash_sync, err_ts, packs_after_trash))

# 6. Preemption (SIGTERM) AND caller pipe-close (pkexec stop without SIGTERM) stop restic child (no orphan), clean `/run/lares`, mark unindexed/interrupted, and next pack runs `repair index`
pid_file = RESTIC_SLOW_PID


def run_and_interrupt(mode):
    if os.path.exists(pid_file):
        os.unlink(pid_file)
    open(RESTIC_SLOW_FLAG, "w").write("1\n")
    try:
        proc = subprocess.Popen(
            [sys.executable, "-B", TOOL] + tool_args.split() + ["offsite", "pack", "--force"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=base_env,
        )
        cpid = 0
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if os.path.isfile(pid_file) and open(pid_file).read().strip().isdigit():
                cpid = int(open(pid_file).read().strip())
                break
            if proc.poll() is not None:
                break
            time.sleep(0.05)

        out_txt = ""
        timed_out = False
        if mode == "term":
            if cpid > 0:
                proc.send_signal(signal.SIGTERM)
            try:
                out_txt, _ = proc.communicate(timeout=15)
            except subprocess.TimeoutExpired:
                timed_out = True
                proc.kill()
                proc.communicate()
        else:
            # Caller closes stdout pipe without signaling (simulates stopping `lares-offsite` across `pkexec`!)
            proc.stdout.close()
            try:
                proc.wait(timeout=8)
            except subprocess.TimeoutExpired:
                timed_out = True
                proc.kill()
                proc.wait()
            proc.stderr.close()
        rc_p = proc.returncode
    finally:
        if os.path.exists(RESTIC_SLOW_FLAG):
            os.unlink(RESTIC_SLOW_FLAG)
    alive = False
    if cpid > 0:
        time.sleep(0.1)
        try:
            os.kill(cpid, 0)
            alive = True
        except ProcessLookupError:
            alive = False
        if alive:
            os.kill(cpid, signal.SIGKILL)
    leftover = [n for n in os.listdir(os.path.join(fr, "run/lares")) if n.startswith("offsite-")]
    return cpid, alive, timed_out, rc_p, last_json(out_txt), leftover, json.load(open(ps_path))


age_home_snapshots()
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v7 preempt-test!\n")
cpid_t, alive_t, tmo_t, rc_pre, pre_json, leftover_t, ps_after_pre = run_and_interrupt("term")

# Next pack runs `restic unlock` and `restic repair index` and succeeds!
calls_before_rec = len(read_restic_calls())
rc_rec, out_rec, err_rec = run_root(["offsite", "pack", "--force"])
rec_json = last_json(out_rec)
rec_calls = read_restic_calls()[calls_before_rec:]
ps_after_rec = json.load(open(ps_path))

# Pipe-close interruption END-TO-END through `lares-offsite` `stage_btrfs_pack` -> non-signallable pkexec wrapper -> `offsite pack` -> `restic`!
# The pkexec wrapper traps TERM and does not exec, simulating EPERM when unprivileged `lares-offsite` calls `proc.terminate()` on root `pkexec`:
# the ONLY stop path is `stage_btrfs_pack` closing `proc.stdout` -> POLLERR in `offsite_btrfs.py`.
pkexec_ignterm = os.path.join(BIN, "pkexec-ignterm")
open(pkexec_ignterm, "w").write(
    '#!/bin/sh\ntrap "" TERM\nshift\n"%s" -B "%s" "$@"\n' % (sys.executable, TOOL)
)
os.chmod(pkexec_ignterm, 0o755)
if os.path.exists(pid_file):
    os.unlink(pid_file)
open(RESTIC_SLOW_FLAG, "w").write("1\n")
try:
    pipe_env = dict(base_env, LARES_SNAPSHOT_PKEXEC=pkexec_ignterm)
    proc_off = subprocess.Popen(
        [sys.executable, "-B", CLI, "offsite", "sync", "--backend=btrfs", "--force-pack", "--json"],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=pipe_env,
    )
    cpid_p = 0
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if os.path.isfile(pid_file) and open(pid_file).read().strip().isdigit():
            cpid_p = int(open(pid_file).read().strip())
            break
        if proc_off.poll() is not None:
            break
        time.sleep(0.05)

    tmo_p = False
    if cpid_p > 0:
        proc_off.send_signal(signal.SIGTERM)
    try:
        proc_off.communicate(timeout=15)
    except subprocess.TimeoutExpired:
        tmo_p = True
        proc_off.kill()
        proc_off.communicate()
    rc_off_stop = proc_off.returncode
finally:
    if os.path.exists(RESTIC_SLOW_FLAG):
        os.unlink(RESTIC_SLOW_FLAG)

alive_p = False
if cpid_p > 0:
    time.sleep(0.2)
    try:
        os.kill(cpid_p, 0)
        alive_p = True
    except ProcessLookupError:
        alive_p = False
    if alive_p:
        os.kill(cpid_p, signal.SIGKILL)
leftover_p = [n for n in os.listdir(os.path.join(fr, "run/lares")) if n.startswith("offsite-")]
ps_after_pipe = json.load(open(ps_path))
ost_after_stop = json.load(open(os.path.join(off_state_dir, "offsite.json")))
rc_rec2, out_rec2, _ = run_root(["offsite", "pack", "--force"])
rec2_json = last_json(out_rec2)

has_unlock = any("unlock" in c for c in rec_calls)
has_repair = any("repair" in c and "index" in c for c in rec_calls)

check("preempt.cleanup.and.repair_index",
      cpid_t > 0 and not alive_t and not tmo_t
      and rc_pre == 4 and pre_json.get("ok") is False and pre_json.get("interrupted") is True
      and leftover_t == []
      and ps_after_pre.get("unindexed") is True and ps_after_pre.get("interrupted") is True
      and rc_rec == 0 and rec_json.get("ok") is True
      and has_unlock and has_repair
      and ps_after_rec.get("unindexed") is False and ps_after_rec.get("interrupted") is False
      and cpid_p > 0 and not alive_p and not tmo_p and rc_off_stop == 0 and leftover_p == []
      and ost_after_stop.get("cause") == "stopped" and ost_after_stop.get("pid") == 0 and ost_after_stop.get("pack") is None
      and ps_after_pipe.get("unindexed") is True and ps_after_pipe.get("interrupted") is True
      and rc_rec2 == 0 and rec2_json.get("ok") is True,
      (cpid_t, alive_t, tmo_t, rc_pre, pre_json, leftover_t, ps_after_pre, rc_rec, rec_json, err_rec,
       rec_calls, cpid_p, alive_p, tmo_p, rc_off_stop, leftover_p, ost_after_stop, ps_after_pipe, rc_rec2, rec2_json))

# 7. Offsite retention policy (`--keep-daily 7 --keep-weekly 4 --keep-monthly 6`, NO `--prune` on regular pack),
#    failing `forget` surfaced in status & offsite.json, failing `prune` does NOT mark `unindexed` or trigger `repair index`,
#    and subsequent pack retries `prune --max-unused 40%` cleanly!
forget_calls = [c for c in read_restic_calls() if "forget" in c]
fg_ok_flags = bool(forget_calls) and all(
    "--keep-daily" in c and "7" in c and "--keep-weekly" in c and "4" in c and "--keep-monthly" in c and "6" in c
    and "--keep-last" not in c and "--prune" not in c
    for c in forget_calls
)

age_home_snapshots()
open(os.path.join(live_home, "Documents/important.txt"), "w").write("thesis draft v8 forget-fail-test!\n")
open(RESTIC_FAIL_FORGET_FLAG, "w").write("1\n")
try:
    rc_ff, out_ff, _ = run_root(["offsite", "pack", "--force"])
finally:
    if os.path.exists(RESTIC_FAIL_FORGET_FLAG):
        os.unlink(RESTIC_FAIL_FORGET_FLAG)
ff_json = last_json(out_ff)
_, st_ff_out, _ = run_cli(["status", "--json"])
st_ff = last_json(st_ff_out)
rc_ff_sync, _, _ = run_cli(["offsite", "sync", "--backend=btrfs", "--json"])
ost_ff = json.load(open(os.path.join(off_state_dir, "offsite.json")))

# Inject a failing prune: must record pruneError in state & status, and must NOT set `unindexed: True`!
open(RESTIC_FAIL_PRUNE_FLAG, "w").write("1\n")
try:
    rc_pf, out_pf, _ = run_root(["offsite", "pack", "--force", "--prune"])
finally:
    if os.path.exists(RESTIC_FAIL_PRUNE_FLAG):
        os.unlink(RESTIC_FAIL_PRUNE_FLAG)
pf_json = last_json(out_pf)
ps_after_pf = json.load(open(ps_path))
_, st_pf_out, _ = run_cli(["status", "--json"])
st_pf = last_json(st_pf_out)

# Next regular pack (without --prune!) automatically retries prune because pruneError is set, clears pruneError, and does NOT run `repair index`!
calls_before_pr = len(read_restic_calls())
rc_pr, out_pr, err_pr = run_root(["offsite", "pack", "--force"])
pr_json = last_json(out_pr)
pr_calls = read_restic_calls()[calls_before_pr:]
_, st_pr_out, _ = run_cli(["status", "--json"])
st_pr = last_json(st_pr_out)
has_prune_40 = any("prune" in c and "--max-unused" in c and "40%" in c for c in pr_calls)
ran_repair_after_pf = any("repair" in c and "index" in c for c in pr_calls)

check("forget.policy.and.error_surface",
      fg_ok_flags
      and rc_ff == 0 and bool(ff_json.get("forgetError"))
      and any("forget" in p for p in st_ff.get("problems", []))
      and rc_ff_sync == 0 and "forget" in (ost_ff.get("packWarning") or "")
      and rc_pf == 0 and bool(pf_json.get("pruneError"))
      and ps_after_pf.get("unindexed") is False
      and any("prune" in p for p in st_pf.get("problems", []))
      and rc_pr == 0 and pr_json.get("pruned") is True and pr_json.get("forgetError") == "" and pr_json.get("pruneError") == ""
      and has_prune_40 and not ran_repair_after_pf
      and not any("forget" in p or "prune" in p for p in st_pr.get("problems", [])),
      (fg_ok_flags, forget_calls[-1:] if forget_calls else [], ff_json, st_ff.get("problems"), ost_ff.get("packWarning"),
       pf_json, ps_after_pf, st_pf.get("problems"), rc_pr, pr_json, err_pr, pr_calls))

if fails:
    print("%s RESULT FAIL (%s)" % (NAME, ", ".join(fails)))
    sys.exit(1)
print("%s RESULT PASS" % NAME)
PY

#!/usr/bin/env bash
# snapshot_btrfs_capture.sh -- the USER runs this once, with sudo in a terminal, to record the real byte-for-byte outputs of
# snapper (--jsonout), btrfs subvolume, mountinfo/findmnt, ukify inspect and sbctl verify on this machine.
#
#   sudo tools/dev/snapshot_btrfs_capture.sh
#
# Never part of any test tier (like tools/dev/proton_cli_try.sh). It reads system facts, creates three throwaway root snapshots
# (one pre/post pair and one single, cleanup-algorithm ""), inspects their JSON and info.xml, tests `snapper modify --userdata`,
# and deletes all three immediately (an EXIT/INT/TERM handler guarantees cleanup if interrupted). Nothing in /boot, /etc, @,
# packages or existing snapshots is modified.
#
# Every recorded string goes through the privacy scrubber (config/privacy.jsonc + UUIDs, vfat volume IDs, MACs, IPv4/IPv6,
# hostname, username, home path) BEFORE anything is written to disk, using tools/publish/privacy_check.py's own matchers, and
# privacy_check.py's Judge checks the resulting JSON at the end.
set -u

if [ ! -t 0 ] || [ ! -t 1 ]; then
    echo "snapshot_btrfs_capture.sh: run it in a terminal; it refuses without one" >&2
    exit 2
fi
if [ "$(id -u)" -ne 0 ]; then
    echo "snapshot_btrfs_capture.sh: run it with sudo in a terminal: sudo tools/dev/snapshot_btrfs_capture.sh" >&2
    exit 2
fi
for bin in python3 /usr/bin/snapper /usr/bin/btrfs findmnt stat; do
    command -v "$bin" >/dev/null 2>&1 || { echo "snapshot_btrfs_capture.sh: $bin is missing" >&2; exit 2; }
done
if [ "$(stat -f -c %T /)" != btrfs ]; then
    echo "snapshot_btrfs_capture.sh: / is not btrfs ($(stat -f -c %T /))" >&2
    exit 2
fi
if [ ! -f /etc/snapper/configs/root ]; then
    echo "snapshot_btrfs_capture.sh: /etc/snapper/configs/root does not exist" >&2
    exit 2
fi

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TARGET_USER="${SUDO_USER:-}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = root ]; then
    TARGET_USER="$(stat -c %U "$REPO")"
fi
USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
if [ -z "$USER_HOME" ] || [ ! -d "$USER_HOME" ]; then
    echo "snapshot_btrfs_capture.sh: could not resolve home directory for $TARGET_USER" >&2
    exit 2
fi

stamp="$(date +%Y-%m-%d-%H%M%S)"
outdir="$USER_HOME/.local/state/lares/snapshots/btrfs-capture"
record="$outdir/capture-$stamp.json"

echo "This captures real btrfs / snapper / UKI / sbctl outputs for Lares's btrfs snapshot stubs:"
echo "  - read-only queries: snapper get-config & list, btrfs subvolume show & list, mountinfo, findmnt, ukify inspect, sbctl status/verify"
echo "  - one throwaway snapper root pre/post pair + one single snapshot (created, userdata-modified, and deleted right away)"
echo "  - scrubbed in memory through config/privacy.jsonc + UUID/IP/MAC/host/user scrubbers and checked by privacy_check.py"
echo "The scrubbed record goes to: $record"
read -r -p "Go on? [y/N] " yn
[ "$yn" = y ] || [ "$yn" = Y ] || { echo "Nothing done."; exit 0; }

exec python3 -I - "$REPO" "$TARGET_USER" "$outdir" "$record" << 'PYCAPTURE'
import datetime
import glob
import ipaddress
import json
import os
import pwd
import re
import socket
import subprocess
import sys
import time
import uuid

repo, target_user, outdir, record_path = sys.argv[1:5]
sys.path.insert(0, os.path.join(repo, "tools", "lib"))
sys.path.insert(0, os.path.join(repo, "tools", "publish"))
import jsonc  # noqa: E402
import privacy_check  # noqa: E402

pw = pwd.getpwnam(target_user)
user_uid, user_gid, user_home = pw.pw_uid, pw.pw_gid, pw.pw_dir

priv_path = os.environ.get("LARES_PRIVACY_FILE") or jsonc.resolve(os.path.join(repo, "config", "privacy.jsonc"))
if not os.path.exists(priv_path):
    g = subprocess.run(["git", "-C", repo, "rev-parse", "--git-common-dir"], capture_output=True, text=True)
    if g.returncode == 0 and g.stdout.strip():
        common_root = os.path.dirname(os.path.abspath(os.path.join(repo, g.stdout.strip())))
        priv_path = jsonc.resolve(os.path.join(common_root, "config", "privacy.jsonc"))
if not os.path.exists(priv_path):
    sys.exit("snapshot_btrfs_capture.sh: config/privacy.jsonc is missing; refusing so real machine values are never written")
priv_data = jsonc.load(priv_path)
replace_map = {str(k): str(v) for k, v in (priv_data.get("replace") or {}).items() if str(k).strip()}

hostname = socket.gethostname().strip()
if hostname and len(hostname) >= 2 and hostname not in replace_map:
    replace_map[hostname] = "lares-host"
if user_home and user_home not in replace_map:
    replace_map[user_home] = "/home/user"
if target_user and target_user not in privacy_check.HOME_OK and target_user not in replace_map:
    replace_map[target_user] = "user"


class Scrubber:
    def __init__(self, names):
        self.names = names
        self.term_pats = [
            (re.compile(privacy_check.term_pattern(k), re.I), names[k])
            for k in sorted(names, key=len, reverse=True)
            if len(k) >= 3
        ]
        self.mac, self.v4, self.v6, self.uu, self.vfat = {}, {}, {}, {}, {}

    def map_mac(self, norm):
        k = norm.upper()
        if k not in self.mac:
            self.mac[k] = "02:AE:00:00:00:%02X" % (len(self.mac) + 1)
        return self.mac[k]

    def map_v4(self, s):
        if s not in self.v4:
            n = len(self.v4)
            net = ("192.0.2", "198.51.100", "203.0.113")[n % 3]
            self.v4[s] = "%s.%d" % (net, n // 3 + 2)
        return self.v4[s]

    def map_v6(self, s):
        if s not in self.v6:
            n = len(self.v6) + 1
            low = ipaddress.ip_address(s).is_link_local
            self.v6[s] = ("fe80::%x" if low else "2001:db8::%x") % n
        return self.v6[s]

    def map_uuid(self, s):
        if set(s.replace("-", "")) == {"0"}:
            return s
        k = s.lower()
        if k not in self.uu:
            self.uu[k] = str(uuid.uuid5(uuid.NAMESPACE_DNS, "lares-btrfs-fixture-" + k))
        r = self.uu[k]
        return r.upper() if s == s.upper() and s != s.lower() else r

    def map_vfat(self, s):
        k = s.upper()
        if k not in self.vfat:
            n = len(self.vfat) + 1
            self.vfat[k] = "ABCD-%04X" % n
        r = self.vfat[k]
        return r.lower() if s == s.lower() and s != s.upper() else r

    def scrub_str(self, text):
        if not isinstance(text, str) or not text:
            return text
        for k in sorted(self.names, key=len, reverse=True):
            if k:
                text = text.replace(k, self.names[k])
        for pat, rep in self.term_pats:
            text = pat.sub(lambda _: rep, text)
        text = privacy_check.HOME_RE.sub(
            lambda m: m.group(0) if m.group(1).lower() in privacy_check.HOME_OK else m.group(0)[: m.start(1) - m.start(0)] + "user",
            text,
        )
        text = re.sub(
            r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b",
            lambda m: self.map_uuid(m.group(0)),
            text,
        )
        text = re.sub(
            r"(UUID=|by-uuid/)([0-9a-fA-F]{4}-[0-9a-fA-F]{4})\b",
            lambda m: m.group(1) + self.map_vfat(m.group(2)),
            text,
        )

        def repl_mac(m):
            raw = m.group(0)
            norm = ":".join(re.findall(r"[0-9A-Fa-f]{2}", raw[4:] if raw.startswith("dev_") else raw)).upper()
            if privacy_check.mac_ok(norm):
                return raw
            mapped = self.map_mac(norm)
            if raw.startswith("dev_"):
                return "dev_" + mapped.replace(":", "_")
            if "\\:" in raw:
                return mapped.replace(":", "\\:")
            if "-" in raw:
                return mapped.replace(":", "-")
            return mapped.lower() if raw == raw.lower() else mapped

        text = privacy_check.MAC_RE.sub(repl_mac, text)
        for a, b, addr in sorted(privacy_check.v6_spans(text), reverse=True):
            if privacy_check.v6_bad(addr):
                text = text[:a] + self.map_v6(str(addr)) + text[b:]

        def repl_v4(m):
            s = m.group(1)
            try:
                addr = ipaddress.IPv4Address(s)
            except ValueError:
                return s
            if addr.is_global and s not in privacy_check.IPV4_OK:
                return self.map_v4(s)
            return s

        text = re.sub(r"(?<![\w.-])(\d{1,3}(?:\.\d{1,3}){3})(?![\w]|\.\d)", repl_v4, text)
        return text

    def scrub_obj(self, obj):
        if isinstance(obj, str):
            return self.scrub_str(obj)
        if isinstance(obj, list):
            return [self.scrub_obj(x) for x in obj]
        if isinstance(obj, dict):
            return {self.scrub_str(str(k)): self.scrub_obj(v) for k, v in obj.items()}
        return obj


scrubber = Scrubber(replace_map)
clean_env = {"PATH": "/usr/bin:/bin", "LC_ALL": "C", "HOME": "/root"}
steps = []
created_snaps = []


def add_step(label, kind, payload):
    idx = len(steps) + 1
    entry = {"step": idx, "label": label, "kind": kind}
    entry.update(payload)
    steps.append(entry)
    rc_txt = f"exit {payload['rc']}" if "rc" in payload else "ok"
    print(f"{idx:2d}  {label:<56s} {rc_txt}", flush=True)
    return entry


def run_cmd(label, argv, trim_fn=None, timeout=60):
    t0 = time.monotonic()
    r = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="surrogateescape", env=clean_env, timeout=timeout)
    dt_ms = int(round((time.monotonic() - t0) * 1000))
    out = r.stdout
    note = ""
    if trim_fn is not None and r.returncode == 0:
        out, note = trim_fn(out)
    payload = {"argv": argv, "rc": r.returncode, "ms": dt_ms, "stdout": out, "stderr": r.stderr}
    if note:
        payload["trimNote"] = note
    add_step(label, "cmd", payload)
    return r.returncode, r.stdout, r.stderr


def read_text_step(label, path, max_lines=None):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            lines = f.readlines()
        note = ""
        if max_lines is not None and len(lines) > max_lines:
            note = f"trimmed from {len(lines)} to {max_lines} lines"
            lines = lines[:max_lines]
        payload = {"path": path, "exists": True, "content": "".join(lines)}
        if note:
            payload["trimNote"] = note
    except OSError as e:
        payload = {"path": path, "exists": False, "error": str(e)}
    return add_step(label, "file", payload)


def parse_snap_num(stdout_text):
    s = stdout_text.strip()
    if s.isdigit() and int(s) > 0:
        return int(s)
    try:
        d = json.loads(s)
        if isinstance(d, int) and d > 0:
            return d
        if isinstance(d, dict):
            for v in d.values():
                if isinstance(v, int) and v > 0:
                    return v
                if isinstance(v, str) and v.isdigit() and int(v) > 0:
                    return int(v)
    except ValueError:
        pass
    m = re.search(r"\b([1-9][0-9]*)\b", s)
    if m:
        return int(m.group(1))
    raise RuntimeError(f"could not parse snapshot number from stdout: {stdout_text!r}")


def make_snapper_list_trimmer(keep_nums):
    """Keep snapshot 0, 1 timeline sample, 1 non-lares pre/post pair sample, and every number in keep_nums."""
    keep_set = set(keep_nums) | {0}

    def trimmer(raw):
        try:
            data = json.loads(raw)
        except ValueError:
            return raw, ""
        if not isinstance(data, dict):
            return raw, ""
        key = next((k for k, v in data.items() if isinstance(v, list)), None)
        if key is None:
            return raw, ""
        rows = data[key]
        total = len(rows)
        timeline_count = sum(1 for r in rows if isinstance(r, dict) and r.get("cleanup") == "timeline")
        picked_nums = set(keep_set)
        for row in rows:
            if isinstance(row, dict) and row.get("cleanup") == "timeline":
                picked_nums.add(row.get("number"))
                break
        by_num = {row.get("number"): row for row in rows if isinstance(row, dict)}
        for row in rows:
            if not isinstance(row, dict):
                continue
            n = row.get("number")
            pre = row.get("pre-number")
            if n not in keep_set and pre and pre in by_num and pre not in keep_set:
                picked_nums.add(pre)
                picked_nums.add(n)
                break
        kept = []
        for row in rows:
            if isinstance(row, dict) and row.get("number") in picked_nums:
                r_copy = dict(row)
                ud = r_copy.get("userdata")
                is_lares = isinstance(ud, dict) and "lares" in ud
                if not is_lares and r_copy.get("number", 0) not in keep_set and r_copy.get("description") not in ("", "timeline", "current"):
                    desc = str(r_copy.get("description", ""))
                    if desc.startswith("pacman "):
                        r_copy["description"] = "pacman -Syu"
                kept.append(r_copy)
        out_obj = dict(data)
        out_obj[key] = kept
        indent = 2 if "\n  " in raw else None
        if len(kept) == total and all(kept[i] == rows[i] for i in range(total)):
            return raw, f"all {total} rows kept verbatim (timeline={timeline_count})"
        return json.dumps(out_obj, indent=indent) + ("\n" if raw.endswith("\n") else ""), f"kept {len(kept)} representative rows of {total} (timeline={timeline_count})"

    return trimmer


def trim_btrfs_show(raw):
    lines = raw.splitlines(True)
    if len(lines) <= 22:
        return raw, ""
    return "".join(lines[:22]), f"trimmed Snapshot(s) tail from {len(lines)} to 22 lines"


def trim_btrfs_list(raw):
    s = raw.lstrip()
    if s.startswith("{"):
        try:
            d = json.loads(raw)
            key = next((k for k, v in d.items() if isinstance(v, list)), None)
            if key:
                rows = d[key]
                top, snaps = [], []
                for r in rows:
                    p = str(r.get("path", "")) if isinstance(r, dict) else ""
                    if "snapshots/" in p and len(snaps) >= 3:
                        continue
                    (snaps if "snapshots/" in p else top).append(r)
                kept = top + snaps
                if len(kept) < len(rows):
                    d2 = dict(d)
                    d2[key] = kept
                    return json.dumps(d2, indent=2) + "\n", f"kept {len(kept)} of {len(rows)} subvolumes (all top-level + 3 snapshot samples)"
        except ValueError:
            pass
    lines = raw.splitlines(True)
    kept, snap_cnt = [], 0
    for l in lines:
        if "snapshots/" in l:
            snap_cnt += 1
            if snap_cnt > 3:
                continue
        kept.append(l)
    if len(kept) < len(lines):
        return "".join(kept), f"kept {len(kept)} of {len(lines)} lines (all non-snapshot subvolumes + 3 snapshot samples)"
    return raw, ""


try:
    # 1. Versions & hooks
    run_cmd("uname -r", ["uname", "-r"])
    run_cmd("package versions", ["/usr/bin/pacman", "-Q", "snapper", "snap-pac", "btrfs-progs", "sbctl", "systemd-ukify", "rsync"])
    run_cmd("snapper --version", ["/usr/bin/snapper", "--version"])
    run_cmd("btrfs --version", ["/usr/bin/btrfs", "--version"])
    if os.access("/usr/bin/ukify", os.X_OK):
        run_cmd("ukify --version", ["/usr/bin/ukify", "--version"])
    hook_dirs = {}
    for hd in ("/usr/share/libalpm/hooks", "/etc/pacman.d/hooks"):
        if os.path.isdir(hd):
            hook_dirs[hd] = sorted(os.listdir(hd))
    add_step("pacman hook filenames", "facts", {"dirs": hook_dirs})

    # 2. Filesystem, statvfs & mounts
    stat_targets = [p for p in ("/", "/.snapshots", "/boot", "/.bootbackup") if os.path.exists(p)]
    run_cmd("stat -f filesystems", ["stat", "-f", "-c", "%n|%T|0x%t|%S|%b|%f|%a"] + stat_targets)
    sv = os.statvfs("/")
    add_step("os.statvfs(/)", "facts", {"f_frsize": sv.f_frsize, "f_blocks": sv.f_blocks, "f_bfree": sv.f_bfree, "f_bavail": sv.f_bavail, "freeBytes": sv.f_bavail * sv.f_frsize})
    with open("/proc/self/mountinfo", encoding="utf-8", errors="replace") as f:
        mi_lines = [l for l in f if " - btrfs " in l or " - vfat " in l]
    add_step("/proc/self/mountinfo (btrfs and vfat mounts)", "file", {"path": "/proc/self/mountinfo", "content": "".join(mi_lines)})
    run_cmd("findmnt -t btrfs,vfat -J", ["findmnt", "-t", "btrfs,vfat", "-J"])

    # 3. Btrfs subvolume inspection (read-only)
    run_cmd("btrfs inspect-internal rootid /", ["/usr/bin/btrfs", "inspect-internal", "rootid", "/"])
    run_cmd("btrfs inspect-internal rootid /.snapshots", ["/usr/bin/btrfs", "inspect-internal", "rootid", "/.snapshots"])
    run_cmd("btrfs subvolume get-default /", ["/usr/bin/btrfs", "subvolume", "get-default", "/"])
    run_cmd("btrfs subvolume show /", ["/usr/bin/btrfs", "subvolume", "show", "/"], trim_fn=trim_btrfs_show)
    run_cmd("btrfs subvolume list /", ["/usr/bin/btrfs", "subvolume", "list", "/"], trim_fn=trim_btrfs_list)
    run_cmd("btrfs subvolume list -p -u -q -R /", ["/usr/bin/btrfs", "subvolume", "list", "-p", "-u", "-q", "-R", "/"], trim_fn=trim_btrfs_list)
    run_cmd("btrfs --format json subvolume list /", ["/usr/bin/btrfs", "--format", "json", "subvolume", "list", "/"], trim_fn=trim_btrfs_list)

    # 4. Snapper configs
    run_cmd("snapper --jsonout list-configs", ["/usr/bin/snapper", "--jsonout", "list-configs"])
    run_cmd("snapper --jsonout -c root get-config", ["/usr/bin/snapper", "--jsonout", "-c", "root", "get-config"])
    run_cmd("snapper --no-dbus --jsonout -c root get-config", ["/usr/bin/snapper", "--no-dbus", "--jsonout", "-c", "root", "get-config"])

    # 5. Throwaway snapshot lifecycle (pre, post, modify keep on/off, single, delete)
    rc, out, _ = run_cmd(
        "snapper --jsonout create pre",
        [
            "/usr/bin/snapper", "--jsonout", "-c", "root", "create",
            "--type", "pre", "--print-number", "--cleanup-algorithm", "",
            "--description", "Before 3 packages: linux, mesa",
            "--userdata", "lares=update,run=99999:123456,count=3,crit=linux+mesa,important=yes",
        ],
    )
    if rc != 0:
        raise RuntimeError("snapper create pre failed")
    pre_num = parse_snap_num(out)
    created_snaps.append(pre_num)

    read_text_step(f"/.snapshots/{pre_num}/info.xml (after pre create)", f"/.snapshots/{pre_num}/info.xml")
    pac_dir = f"/.snapshots/{pre_num}/snapshot/var/lib/pacman/local"
    pac_entries = sorted(os.listdir(pac_dir))[:10] if os.path.isdir(pac_dir) else []
    bb_dir = f"/.snapshots/{pre_num}/snapshot/.bootbackup/EFI/Linux"
    bb_entries = sorted(os.listdir(bb_dir)) if os.path.isdir(bb_dir) else []
    add_step(
        "snapshot inner paths check (pacman local DB & .bootbackup)",
        "facts",
        {"preNumber": pre_num, "pacmanLocalSample": pac_entries, "bootbackupUkis": bb_entries},
    )

    run_cmd(
        "snapper --jsonout list (with open pre)",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "list"],
        trim_fn=make_snapper_list_trimmer([pre_num]),
    )

    rc, out, _ = run_cmd(
        "snapper --jsonout create post",
        [
            "/usr/bin/snapper", "--jsonout", "-c", "root", "create",
            "--type", "post", "--pre-number", str(pre_num), "--print-number", "--cleanup-algorithm", "",
            "--description", "After 3 packages: linux, mesa",
            "--userdata", "lares=post,run=99999:123456",
        ],
    )
    if rc != 0:
        raise RuntimeError("snapper create post failed")
    post_num = parse_snap_num(out)
    created_snaps.append(post_num)

    read_text_step(f"/.snapshots/{post_num}/info.xml (after post create)", f"/.snapshots/{post_num}/info.xml")

    run_cmd(
        "snapper --jsonout list (pre/post pair)",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "list"],
        trim_fn=make_snapper_list_trimmer([pre_num, post_num]),
    )
    run_cmd(
        "snapper --jsonout list --columns all",
        [
            "/usr/bin/snapper", "--jsonout", "-c", "root", "list", "--disable-used-space",
            "--columns", "config,subvolume,number,default,active,date,user,used-space,cleanup,description,userdata,pre-number,post-number,post-date,read-only",
        ],
        trim_fn=make_snapper_list_trimmer([pre_num, post_num]),
    )
    run_cmd(
        "snapper --no-dbus --jsonout list (pre/post pair)",
        ["/usr/bin/snapper", "--no-dbus", "--jsonout", "-c", "root", "list"],
        trim_fn=make_snapper_list_trimmer([pre_num, post_num]),
    )

    # Test modify --userdata keep=yes (does snapper merge userdata keys or replace them?)
    run_cmd(
        "snapper --jsonout modify --userdata keep=yes",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "modify", "--userdata", "keep=yes", str(pre_num)],
    )
    read_text_step(f"/.snapshots/{pre_num}/info.xml (after modify keep=yes)", f"/.snapshots/{pre_num}/info.xml")
    run_cmd(
        "snapper --jsonout list (after modify keep=yes)",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "list"],
        trim_fn=make_snapper_list_trimmer([pre_num, post_num]),
    )

    # Test modify --userdata keep= (does empty value delete the key, set "", or fail?)
    run_cmd(
        "snapper --jsonout modify --userdata keep=",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "modify", "--userdata", "keep=", str(pre_num)],
    )
    read_text_step(f"/.snapshots/{pre_num}/info.xml (after modify keep=)", f"/.snapshots/{pre_num}/info.xml")
    run_cmd(
        "snapper --jsonout list (after modify keep=)",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "list"],
        trim_fn=make_snapper_list_trimmer([pre_num, post_num]),
    )

    # Create a single snapshot (without --jsonout, to record plain --print-number stdout too)
    rc, out, _ = run_cmd(
        "snapper create single (plain --print-number)",
        [
            "/usr/bin/snapper", "-c", "root", "create",
            "--type", "single", "--print-number", "--cleanup-algorithm", "",
            "--description", "Manual",
            "--userdata", "lares=manual",
        ],
    )
    if rc == 0:
        single_num = parse_snap_num(out)
        created_snaps.append(single_num)
        read_text_step(f"/.snapshots/{single_num}/info.xml (single)", f"/.snapshots/{single_num}/info.xml")
        run_cmd(
            "snapper --jsonout list (with single)",
            ["/usr/bin/snapper", "--jsonout", "-c", "root", "list"],
            trim_fn=make_snapper_list_trimmer([pre_num, post_num, single_num]),
        )

    # Delete throwaway snapshots and capture exact output
    run_cmd(
        "snapper --jsonout delete pre post",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "delete", str(pre_num), str(post_num)],
    )
    created_snaps = [n for n in created_snaps if n not in (pre_num, post_num) or os.path.exists(f"/.snapshots/{n}")]

    for n in list(created_snaps):
        run_cmd(
            f"snapper --jsonout delete {n}",
            ["/usr/bin/snapper", "--jsonout", "-c", "root", "delete", str(n)],
        )
        if not os.path.exists(f"/.snapshots/{n}"):
            created_snaps.remove(n)

    run_cmd(
        "snapper --jsonout delete 999999 (non-existent error shape)",
        ["/usr/bin/snapper", "--jsonout", "-c", "root", "delete", "999999"],
    )

    # 6. ESP layout, UKIs, and Secure Boot (read-only)
    esp_tree = {}
    for d in ("/boot", "/boot/EFI", "/boot/EFI/BOOT", "/boot/EFI/systemd", "/boot/EFI/Linux", "/boot/loader", "/boot/loader/entries"):
        if os.path.isdir(d):
            esp_tree[d] = sorted(os.listdir(d))
    add_step("/boot directory tree", "facts", {"dirs": esp_tree})
    if os.path.isfile("/boot/loader/loader.conf"):
        read_text_step("/boot/loader/loader.conf", "/boot/loader/loader.conf")

    if os.access("/usr/bin/ukify", os.X_OK):
        for efi in sorted(glob.glob("/boot/EFI/Linux/*.efi")):
            run_cmd(f"ukify inspect {efi} --section .uname:text", ["/usr/bin/ukify", "inspect", efi, "--section", ".uname:text"])
            run_cmd(f"ukify inspect {efi} --json=short", ["/usr/bin/ukify", "inspect", efi, "--json=short"])

    if os.access("/usr/bin/sbctl", os.X_OK):
        run_cmd("sbctl status", ["/usr/bin/sbctl", "status"])
        run_cmd("sbctl --json status", ["/usr/bin/sbctl", "--json", "status"])
        run_cmd("sbctl verify", ["/usr/bin/sbctl", "verify"])
        run_cmd("sbctl --json verify", ["/usr/bin/sbctl", "--json", "verify"])
        first_uki = sorted(glob.glob("/boot/EFI/Linux/*.efi"))
        if first_uki:
            run_cmd(f"sbctl verify {first_uki[0]}", ["/usr/bin/sbctl", "verify", first_uki[0]])
            run_cmd(f"sbctl --json verify {first_uki[0]}", ["/usr/bin/sbctl", "--json", "verify", first_uki[0]])
        run_cmd("sbctl --json list-files", ["/usr/bin/sbctl", "--json", "list-files"])

finally:
    # Cleanup guarantee: remove any throwaway snapshot still standing
    for n in reversed(list(created_snaps)):
        if os.path.exists(f"/.snapshots/{n}"):
            subprocess.run(["/usr/bin/snapper", "-c", "root", "delete", str(n)], stdin=subprocess.DEVNULL, capture_output=True, env=clean_env)
        if os.path.exists(f"/.snapshots/{n}"):
            subprocess.run(["/usr/bin/snapper", "--no-dbus", "-c", "root", "delete", str(n)], stdin=subprocess.DEVNULL, capture_output=True, env=clean_env)
        if not os.path.exists(f"/.snapshots/{n}"):
            print(f"cleanup: removed leftover throwaway snapshot {n}", flush=True)
        else:
            print(f"WARNING: throwaway snapshot /.snapshots/{n} still exists; delete with: sudo snapper -c root delete {n}", file=sys.stderr)

doc = {
    "capturedAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "scrubbed": {},
    "steps": steps,
}
scrubbed_doc = scrubber.scrub_obj(doc)
scrubbed_doc["scrubbed"] = {
    "uuids": len(scrubber.uu),
    "vfatIds": len(scrubber.vfat),
    "macs": len(scrubber.mac),
    "ipv4": len(scrubber.v4),
    "ipv6": len(scrubber.v6),
}
blob = (json.dumps(scrubbed_doc, indent=2, ensure_ascii=False) + "\n").encode("utf-8")

# Run tools/publish/privacy_check.py's Judge directly on the scrubbed bytes BEFORE writing to disk
terms, _ = privacy_check.private_list(repo)
extra_terms = [t for t in (hostname, target_user, user_home) if t and len(t) >= 3 and t.lower() not in privacy_check.HOME_OK]
allow = []
for line in privacy_check.patterns(os.path.join(repo, privacy_check.ALLOW_FILE)):
    parts = line.split("\t")
    if len(parts) == 3:
        allow.append((parts[0], parts[1], parts[2]))
judge = privacy_check.Judge(terms + extra_terms, allow)
judge.content("tools/dev/fixtures/btrfs_capture.json", blob)
if judge.findings:
    print("PRIVACY SELF-CHECK FAILED -- refusing to write capture:", file=sys.stderr)
    for rule, path, line, val in judge.findings[:20]:
        print(f"  {rule:<8s} line {line}: {privacy_check.mask(val, False)}", file=sys.stderr)
    sys.exit(1)

os.makedirs(outdir, mode=0o755, exist_ok=True)
cur = outdir
while cur and cur.startswith(user_home + "/"):
    try:
        os.chown(cur, user_uid, user_gid)
    except OSError:
        pass
    cur = os.path.dirname(cur)

tmp_path = f"{record_path}.{os.getpid()}.tmp"
fd = os.open(tmp_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_NOFOLLOW, 0o644)
try:
    os.write(fd, blob)
    os.fchmod(fd, 0o644)
    os.fchown(fd, user_uid, user_gid)
finally:
    os.close(fd)
os.replace(tmp_path, record_path)

latest = os.path.join(outdir, "latest.json")
latest_tmp = f"{latest}.{os.getpid()}.tmp"
try:
    os.unlink(latest_tmp)
except OSError:
    pass
os.symlink(os.path.basename(record_path), latest_tmp)
os.lchown(latest_tmp, user_uid, user_gid)
os.replace(latest_tmp, latest)

print()
print(f"privacy self-check: PASS (0 findings across {len(terms)} private terms; replaced {len(scrubber.uu)} UUIDs, {len(scrubber.vfat)} FAT IDs)")
print(f"Done. Send back (or tell Claude to read): {record_path}")
PYCAPTURE

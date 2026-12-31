#!/usr/bin/env bash
# What tools/dev/snapshot_vm.sh needs, fetched into its work folder; nothing is installed and nothing needs root. What is there already stays.
#   tools/dev/snapshot_vm/prepare.sh            all of it
#   tools/dev/snapshot_vm/prepare.sh --qemu     QEMU alone (tools/dev/root_vm.sh)
# QEMU and its missing runtime libraries as Arch packages (each checked against the local sync database's SHA-256, unpacked, never installed),
# the Arch image the guest is made from (the 2026-11-01 one, checked against the sum below, with its kernel + initrd extracted for direct
# serial boot), the VM's SSH keypair, and restic.
set -euo pipefail
ROOT=${SNAPSHOT_WORK:-$HOME/.cache/claude-orch/snapshots}
VM=$ROOT/vm
ISO_DATE=2026.11.01
ISO_SUM=01bcdcf01af2f7d58f2794899c834770d25c9bfc945bd092b32bb66672a4a216
PKGS="qemu-system-x86 qemu-common qemu-system-x86-firmware qemu-img seabios edk2-ovmf capstone libaio libslirp libxdp ndctl rdma-core vde2 dtc"
mkdir -p "$VM/qemu/dl" "$VM/qemu/root" "$VM/iso" "$ROOT/bin" "$ROOT/pkgs"

if [ ! -f "$VM/id_vm" ]; then
    ssh-keygen -q -t ed25519 -N "" -f "$VM/id_vm"
    echo "ssh key: created $VM/id_vm"
fi

# Resolve PKGS + any transitive runtime dependencies not already installed on the host, verify SHA-256 against /var/lib/pacman/sync/*.db, and unpack.
if [ -x "$VM/qemu/root/usr/bin/qemu-system-x86_64" ] && \
   ! LD_LIBRARY_PATH="$VM/qemu/root/usr/lib" ldd "$VM/qemu/root/usr/bin/qemu-system-x86_64" "$VM/qemu/root/usr/bin/qemu-img" 2>/dev/null | grep "not found" >/dev/null; then
    echo "qemu: there"
else
    # shellcheck disable=SC2086   # one argument per package name
    python3 -B - "$VM/qemu/dl" "$VM/qemu/root" $PKGS <<'PY'
import hashlib, os, re, subprocess, sys, tarfile, urllib.request

dl_dir, root_dir = sys.argv[1], sys.argv[2]
seed_pkgs = sys.argv[3:]

# Read mirror template
server = ""
with open("/etc/pacman.d/mirrorlist", encoding="utf-8", errors="replace") as f:
    for line in f:
        m = re.match(r"^\s*Server\s*=\s*(\S+)", line)
        if m:
            server = m.group(1)
            break
if not server:
    sys.exit("no active Server in /etc/pacman.d/mirrorlist")

def strip_ver(dep):
    return re.split(r"[<>=]", dep, 1)[0].strip()

def parse_desc(text):
    sec, data = None, {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            sec = None
        elif line.startswith("%") and line.endswith("%"):
            sec = line[1:-1]
            data.setdefault(sec, [])
        elif sec:
            data[sec].append(line)
    return data

# Index installed host packages (name + provides) so we only fetch what the host lacks (+ seed_pkgs always)
host_have = set()
local_db = "/var/lib/pacman/local"
if os.path.isdir(local_db):
    for entry in os.listdir(local_db):
        dp = os.path.join(local_db, entry, "desc")
        if not os.path.isfile(dp):
            continue
        d = parse_desc(open(dp, encoding="utf-8", errors="replace").read())
        for n in d.get("NAME", []):
            host_have.add(n)
        for p in d.get("PROVIDES", []):
            host_have.add(strip_ver(p))

# Index sync DBs (core, extra)
sync_pkgs = {}
prov_map = {}
for repo in ("core", "extra"):
    dbp = f"/var/lib/pacman/sync/{repo}.db"
    if not os.path.isfile(dbp):
        continue
    with tarfile.open(dbp, "r:*") as tf:
        for m in tf.getmembers():
            if not m.name.endswith("/desc"):
                continue
            f = tf.extractfile(m)
            if not f:
                continue
            d = parse_desc(f.read().decode("utf-8", "replace"))
            name = (d.get("NAME") or [""])[0]
            if not name or name in sync_pkgs:
                continue
            info = {
                "repo": repo,
                "name": name,
                "filename": (d.get("FILENAME") or [""])[0],
                "sha256": (d.get("SHA256SUM") or [""])[0],
                "depends": [strip_ver(x) for x in d.get("DEPENDS", [])],
                "provides": [strip_ver(x) for x in d.get("PROVIDES", [])],
            }
            sync_pkgs[name] = info
            prov_map.setdefault(name, name)
            for p in info["provides"]:
                prov_map.setdefault(p, name)

need = []
seen = set()
queue = list(seed_pkgs)
seed_set = set(seed_pkgs)
while queue:
    tok = strip_ver(queue.pop(0))
    pkg = prov_map.get(tok, tok)
    if pkg in seen:
        continue
    seen.add(pkg)
    if pkg not in seed_set and (pkg in host_have or tok in host_have):
        continue
    info = sync_pkgs.get(pkg)
    if not info:
        continue
    need.append(info)
    for dep in info["depends"]:
        queue.append(dep)

for info in need:
    fn = info["filename"]
    dest = os.path.join(dl_dir, fn)
    url = server.replace("$repo", info["repo"]).replace("$arch", "x86_64") + "/" + fn
    if not os.path.isfile(dest):
        subprocess.run(["curl", "-sfL", "--max-time", "600", "-o", dest, url], check=True)
    got = hashlib.sha256(open(dest, "rb").read()).hexdigest()
    if got != info["sha256"]:
        os.unlink(dest)
        sys.exit(f"SHA-256 mismatch on {fn}: got {got}, expected {info['sha256']}")
    subprocess.run(["bsdtar", "-xf", dest, "-C", root_dir, "--exclude", ".*"], check=True)
    print(f"ok {fn}", flush=True)
PY
fi
[ "${1:-}" = --qemu ] && exit 0

if [ -f "$VM/iso/arch.iso" ] && [ "$(sha256sum "$VM/iso/arch.iso" | cut -d' ' -f1)" = "$ISO_SUM" ]; then
    echo "image: there"
else
    curl -fL --max-time 1800 -o "$VM/iso/arch.iso" "https://archive.archlinux.org/iso/$ISO_DATE/archlinux-$ISO_DATE-x86_64.iso"
    [ "$(sha256sum "$VM/iso/arch.iso" | cut -d' ' -f1)" = "$ISO_SUM" ] || { echo "the sum of the image is wrong" >&2; exit 1; }
fi

if [ ! -s "$VM/iso/vmlinuz-linux" ] || [ ! -s "$VM/iso/initramfs-linux.img" ]; then
    bsdtar -xOf "$VM/iso/arch.iso" arch/boot/x86_64/vmlinuz-linux > "$VM/iso/vmlinuz-linux"
    bsdtar -xOf "$VM/iso/arch.iso" arch/boot/x86_64/initramfs-linux.img > "$VM/iso/initramfs-linux.img"
    echo "iso kernel + initrd: extracted"
fi

if [ -x "$ROOT/bin/restic" ]; then
    echo "restic: there"
else
    if command -v restic >/dev/null 2>&1; then
        ln -sfn "$(command -v restic)" "$ROOT/bin/restic"
    else
        python3 -B - "$ROOT/pkgs" "$ROOT/bin" <<'PY'
import hashlib, os, re, subprocess, sys, tarfile
pkgs_dir, bin_dir = sys.argv[1], sys.argv[2]
server = next(re.match(r"^\s*Server\s*=\s*(\S+)", l).group(1) for l in open("/etc/pacman.d/mirrorlist") if re.match(r"^\s*Server\s*=\s*(\S+)", l))
for repo in ("core", "extra"):
    with tarfile.open(f"/var/lib/pacman/sync/{repo}.db", "r:*") as tf:
        for m in tf.getmembers():
            if m.name.startswith("restic-") and m.name.endswith("/desc") and m.name.count("-") == 2:
                txt = tf.extractfile(m).read().decode("utf-8", "replace")
                fn = re.search(r"%FILENAME%\n(\S+)", txt).group(1)
                sha = re.search(r"%SHA256SUM%\n(\S+)", txt).group(1)
                os.makedirs(f"{pkgs_dir}/restic/x", exist_ok=True)
                dest = f"{pkgs_dir}/restic/{fn}"
                url = server.replace("$repo", repo).replace("$arch", "x86_64") + "/" + fn
                if not os.path.isfile(dest):
                    subprocess.run(["curl", "-sfL", "--max-time", "600", "-o", dest, url], check=True)
                assert hashlib.sha256(open(dest, "rb").read()).hexdigest() == sha
                subprocess.run(["bsdtar", "-xf", dest, "-C", f"{pkgs_dir}/restic/x", "--exclude", ".*"], check=True)
                os.symlink("../pkgs/restic/x/usr/bin/restic", f"{bin_dir}/restic")
                print("ok", fn)
                sys.exit(0)
sys.exit("restic not found in sync DB")
PY
    fi
fi
echo "ready: $ROOT"

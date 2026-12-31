"""Live update sources. Discovery is local and shared by doctor, keys and the popup.
Only the popup asks for updates. No package name from a result becomes a command.
"""
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import subprocess
import sys


def command(*args, accepted=(0,), cwd=None, timeout=60):
    p = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", errors="replace",
                       env={**os.environ, "LC_ALL": "C.UTF-8", "LANGUAGE": "C"}, cwd=cwd, timeout=timeout)
    if p.returncode not in accepted or (p.returncode and not p.stdout.strip() and p.stderr.strip()):
        raise ValueError(p.stderr.strip() or f"{args[0]} exited {p.returncode}")
    return p.stdout


def personal_npm():
    # A distro's npm may list packages owned by the system package manager.
    try:
        path = Path(command("npm", "root", "--global", cwd=Path.home(), timeout=5).strip())
        if not path.is_absolute():
            return False
        path = path.resolve(strict=True)
        return (path.is_dir() and path.is_relative_to(Path.home().resolve())
                and path.stat().st_uid == os.getuid() and os.access(path, os.W_OK))
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired):
        return False


def available(arch, check):
    sources = []
    if arch and shutil.which("pacman") and shutil.which("yay"):
        if check.get("official") is not False and shutil.which("checkupdates"):
            sources.append("official")
        if check.get("aur") is not False:
            sources.append("aur")
    for tool in ("flatpak", "snap"):
        if check.get(tool) is not False and shutil.which(tool):
            sources.append(tool)
    if check.get("npm") is True and shutil.which("npm") and personal_npm():
        sources.append("npm")
    return sources


def arch_rows(source):
    official = source == "official"
    if official:
        text = command("checkupdates", accepted=(0, 2))
    else:
        text = command("yay", "-Qua", "--aur", accepted=(0, 1))
    repos = {}
    if official and text.strip():
        for line in command("pacman", "-Sl").splitlines():
            fields = line.split()
            if len(fields) >= 2:
                repos.setdefault(fields[1], fields[0])
    for line in text.splitlines():
        # yay 13 can append an age after the version.
        fields = line.split()
        if len(fields) >= 4 and fields[2] == "->":
            yield [repos.get(fields[0], "unknown") if official else "aur", fields[0], fields[1], fields[3]]


def flatpak_rows():
    # One ID can have several installed branches, architectures and installations.
    # --all includes installed locale/debug extensions; --updates still filters them.
    for scope in ("user", "system"):
        seen = set()
        # Bound both scopes together below the service watchdog. One slow
        # remote must leave the other managers' answers intact.
        updates = command("flatpak", "remote-ls", "--" + scope, "--updates", "--all", "--columns=ref,commit", timeout=50)
        if not updates.strip():
            continue
        # list omits the app/ or runtime/ prefix that remote-ls includes.
        installed = command("flatpak", "list", "--" + scope, "--all", "--columns=ref,active", timeout=10)
        current = dict(line.split() for line in installed.splitlines() if line.strip())
        for line in updates.splitlines():
            if not line.strip():
                continue
            ref, commit = line.split()
            kind, app, arch, branch = ref.split("/")
            if kind not in ("app", "runtime") or not all((app, arch, branch)):
                raise ValueError("unrecognised Flatpak ref")
            if ref not in seen:
                seen.add(ref)
                yield ["flatpak", f"{ref} ({scope})", current.get(ref.split("/", 1)[1], ""), commit[:12]]


def snap_rows():
    for line in command("snap", "refresh", "--list").splitlines():
        fields = line.split()
        if not fields or fields[0] == "Name" or line.startswith("All snaps up to date"):
            continue
        if len(fields) < 3 or not fields[2].isdigit():
            raise ValueError("unrecognised snap refresh list")
        yield ["snap", "snap/" + fields[0], "", fields[1]]


def npm_rows():
    # npm outdated exits 1 for pending updates as well as errors. A global
    # update targets 'wanted', which may differ from the latest published tag.
    data = json.loads(command("npm", "outdated", "--global", "--json", accepted=(0, 1), cwd=Path.home()))
    for name, pkg in data.items():
        if pkg["current"] != pkg["wanted"]:
            yield ["npm", "npm/" + name, pkg["current"], pkg["wanted"]]


def check_one(source):
    try:
        probe = {"flatpak": flatpak_rows, "snap": snap_rows, "npm": npm_rows}.get(source)
        return {"source": source, "rows": list(probe() if probe else arch_rows(source))}
    except (OSError, ValueError, KeyError, TypeError, AttributeError, subprocess.TimeoutExpired) as e:
        return {"source": source, "error": str(e), "rows": []}


if __name__ == "__main__":
    action, *args = sys.argv[1:]
    if action == "discover":
        print(json.dumps(available(args[0] == "arch", json.loads(args[1]))))
    elif action == "check":
        with ThreadPoolExecutor() as pool:
            print(json.dumps(list(pool.map(check_one, args))))
    elif action == "npm":
        if not personal_npm():
            sys.exit("npm's global directory must be writable and owned by you under your home")
        os.chdir(Path.home())
        os.execlp("npm", "npm", "update", "--global")
    else:
        sys.exit("unknown update action")

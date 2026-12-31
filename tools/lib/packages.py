"""packages.py -- the system's package manager and what it has installed (the chat's system_facts, the wiki's pages about what you have)."""
import os
import re
import subprocess

DATABASES = (("pacman", "/var/lib/pacman/local"), ("dpkg", "/var/lib/dpkg/status"), ("rpm", "/usr/lib/sysimage/rpm"), ("rpm", "/var/lib/rpm"),
             ("nix", "/run/current-system"))
LISTS = {"pacman": ("pacman", "-Q"), "dpkg": ("dpkg-query", "-W", "-f=${db:Status-Status} ${Package} ${Version}\n"),
         "rpm": ("rpm", "-q", "--qf", "%{NAME} %{VERSION}-%{RELEASE}\n"), "nix": ("nix-store", "--query", "--requisites", "/run/current-system")}


def manager():
    """pacman, dpkg, rpm, nix or "": the one whose database the system has. A program of another one can be installed too."""
    return next((name for name, database in DATABASES if os.path.exists(database)), "")


def installed(name="", env=None):
    """[(name, version)] of everything installed, or of this one; [] is none. OSError or SubprocessError when the manager does not answer."""
    which = manager()
    if not which:
        return []
    argv = LISTS[which] + ((name,) if name and which != "nix" else ("-a",) if which == "rpm" else ())
    p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=30,
                       env=dict(os.environ if env is None else env, LC_ALL="C.UTF-8"))
    if p.returncode and not name:
        p.check_returncode()
    lines = p.stdout.splitlines() if p.returncode == 0 else []
    if which == "dpkg":         # it also lists what was removed and left its configuration
        lines = [l[10:] for l in lines if l.startswith("installed ")]
    if which == "nix":
        lines = [re.sub(r"-(?=\d)", " ", re.sub(r"^/nix/store/[a-z0-9]+-", "", l), count=1) for l in lines]
    rows = dict.fromkeys(tuple((l.split(None, 1) + [""])[:2]) for l in lines if l.strip())
    return [r for r in rows if not name or which != "nix" or r[0] == name]

#!/usr/bin/env python3
"""facts.py -- what the chat's system_facts asks that no one command answers on every system. It only reads.

    python3 -I llm_tools/facts.py packages [name]   the installed packages with their versions, or one; exit 1: it is not installed
    python3 -I llm_tools/facts.py updates           what the system's package manager has waiting
    python3 -I llm_tools/facts.py battery           the machine's own battery (not a mouse's): its charge, and what it does
"""
import os
import re
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "tools", "lib"))
import packages as system  # noqa: E402
from machine import Machine  # noqa: E402


def out(*argv, fine=(0,)):
    """(exit code, what it printed); the program's own words and an exit when it fails."""
    if not shutil.which(argv[0]):
        sys.exit("%s is not installed" % argv[0])
    p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", env=dict(os.environ, LC_ALL="C.UTF-8"))
    if p.returncode not in fine:
        sys.exit((p.stderr or p.stdout).strip() or "%s: exit %d" % (argv[0], p.returncode))
    return p.returncode, p.stdout.strip()


def manager():
    return system.manager() or sys.exit("no package manager that this tool knows (pacman, dpkg, rpm, NixOS)")


def packages(name=""):
    manager()
    try:
        rows = system.installed(name)
    except (OSError, subprocess.SubprocessError) as e:
        sys.exit("the package manager does not answer: %s" % e)
    return "\n".join(" ".join(r).strip() for r in rows) or sys.exit("package %s is not installed" % name)


def updates():
    which = manager()
    if which == "nix":
        return "NixOS updates as a whole (nixos-rebuild switch --upgrade): there is no list of packages that wait"
    if which == "pacman":
        text, asof = out("checkupdates", fine=(0, 2))[1], ""
    elif which == "dpkg":
        text, asof = re.sub(r"^Listing\.*\s*", "", out("apt", "list", "--upgradable")[1]), " (as of the last `apt update`)"
    elif shutil.which("zypper"):
        text, asof = out("zypper", "--no-refresh", "--quiet", "list-updates")[1], " (as of the last `zypper refresh`)"
        text = "" if text.startswith("No updates found") else text
    else:
        text, asof = out("dnf", "--quiet", "check-update", fine=(0, 100))[1], ""
    return (text or "no updates are waiting") + ("\n" + asof.strip() if text and asof else asof)


def battery():
    m = Machine()
    b = m.battery()
    if not b:
        return "this machine has no battery"
    d = "class/power_supply/%s/" % b["name"]
    return "%s %%, %s" % (m.read(d + "capacity"), m.read(d + "status").lower())


if __name__ == "__main__":
    ask = {"packages": packages, "updates": updates, "battery": battery}
    if len(sys.argv) < 2 or sys.argv[1] not in ask or len(sys.argv) > (3 if sys.argv[1] == "packages" else 2):
        sys.exit("usage: facts.py packages [name] | updates | battery")
    print(ask[sys.argv[1]](*sys.argv[2:]))

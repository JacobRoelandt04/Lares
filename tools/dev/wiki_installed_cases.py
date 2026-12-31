#!/usr/bin/env python3
"""wiki_installed_cases.py -- what the wiki takes for installed and for new, on each kind of system (tools/wiki/lib/installed.py).

    python3 tools/dev/wiki_installed_cases.py             WIKIINSTALLED RESULT PASS | FAIL (<n>/<n> checks)
    ARM=pacman python3 tools/dev/wiki_installed_cases.py  only pacman is asked: every system but Arch goes red

The package managers are little scripts on a PATH of their own: nothing of this computer is read.
"""
import os
import sys
import tempfile

ARM = os.environ.get("ARM", "")
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "tools", "wiki"))
from lib import installed  # noqa: E402

checks = bad = 0


def system(manager, **programs):
    """A PATH with these programs alone: what each prints ("" = a command of no interest)."""
    installed.system.manager = lambda: "pacman" if ARM == "pacman" else manager
    d = tempfile.mkdtemp(dir=tmp)
    for name, says in programs.items():
        p = os.path.join(d, name.replace("_", "-"))
        with open(p, "w") as f:
            f.write("#!/bin/sh\n" + "".join("echo '%s'\n" % line for line in says.split("|") if line))
        os.chmod(p, 0o755)
    os.environ["PATH"] = d
    return installed.snapshot()


def check(name, got, want):
    global checks, bad
    checks += 1
    bad += got != want
    if got != want:
        print("WIKIINSTALLED %s FAIL: %r, not %r" % (name, got, want))


def yours(snap, title):
    return (installed.match_installed(title, snap) or {}).get("pkg")


def new(snap, title):
    return (installed.match_discovery(title, snap) or {}).get("pkg")


with tempfile.TemporaryDirectory(prefix="wikiinstalled.") as tmp:
    s = system("pacman", pacman="firefox 1|docker 2", mpv="")
    check("arch", [yours(s, t) for t in ("Firefox", "Docker/Tips", "Mpv")], ["firefox", "docker", None])          # (its packages alone, as ever)
    s = system("dpkg", dpkg_query="installed firefox-esr 1|installed docker.io 2|config-files nginx 3", apt_cache="nginx|docker.io|mpv", docker="", firefox="")
    check("debian: by its command", [yours(s, t) for t in ("Firefox", "Docker")], ["firefox", "docker"])
    check("debian: removed is not installed", (yours(s, "Nginx"), new(s, "Nginx")), (None, "nginx"))
    check("debian: on offer", new(s, "Mpv"), "mpv")
    s = system("rpm", rpm="NetworkManager 1-1|PackageKit 1-2")
    check("fedora", (yours(s, "NetworkManager"), new(s, "Nginx")), ("networkmanager", None))
    s = system("nix", nix_store="/nix/store/0abc-mpv-0.40.0|/nix/store/0abd-etc", kitty="")
    check("nixos", (yours(s, "Kitty"), yours(s, "Mpv"), yours(s, "Nginx")), ("kitty", "mpv", None))
print("WIKIINSTALLED RESULT %s (%d/%d checks)" % ("FAIL" if bad else "PASS", checks - bad, checks))
sys.exit(1 if bad else 0)

#!/usr/bin/env python3
"""lares-init.py -- `lares init`: the config files a machine needs because of its HARDWARE, written once.

    lares init [--dry-run]

It asks what this machine is (tools/lib/machine.py, the reader `lares doctor` has too), says what it found, and writes the few settings that
follow from it to ~/.config/quickshell/config/<name>.jsonc. Only a file that does not exist is written: a file of the user's is never touched, and
what it would have said is printed for him to add by hand. Everything else a config can say is a preference and stays at its default (.examples/).

Then it asks which of the programs on this machine may take the theme's colours (`lares theme ask`; tools/theme/themectl). Until somebody says yes
only Lares has them. Without a terminal, and with --dry-run, it only says how many wait for that question.

    no battery            lares.jsonc    "modules": { "silicon": false }        battery, CPU profiles, GPU modes and fans of a laptop
                          airplay.jsonc  "powersave": false                     the Wi-Fi radio's power save is the silicon helper's verb
    no internal panel     panorama.jsonc "portLabels": { "usbc": "DisplayPort" } a DP connector is a DisplayPort socket, not a laptop's USB-C

Exit status: 0 done (also when there was nothing to write), 2 bad arguments.
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "lib"))
import jsonc  # noqa: E402
from machine import Machine  # noqa: E402


def head(name):
    return ("// %s.jsonc -- only your changes: a key left out is its default. Every key, what it does, its default and its range:\n"
            "// .examples/%s.jsonc in the shell's folder. Started by `lares init` for this machine.\n" % (name, name))


def says(path, body):
    """Does the user's file say it already? (what the body says, at any depth)"""
    def holds(have, want):
        return all(holds(have.get(k), v) if isinstance(v, dict) and isinstance(have.get(k), dict) else have.get(k) == v for k, v in want.items())
    try:
        with open(path, encoding="utf-8") as f:
            have = json.loads(jsonc.strip(f.read()))
        return isinstance(have, dict) and holds(have, json.loads(jsonc.strip("{\n" + "\n".join(body) + "\n}")))
    except (OSError, ValueError):
        return False


def plan():
    """[(name, why, body lines)] for the files this machine needs."""
    out = []
    machine = Machine()
    bat, panel = machine.battery(), machine.panel()
    found = ["battery: %s" % (bat["name"] if bat else "none"), "internal panel: %s" % (panel or "none")]
    if not bat:
        out.append(("lares", "no battery",
                    ['    // not loaded on this machine (it has no battery): silicon is the battery, CPU profiles, GPU modes and fans of a laptop',
                     '    "modules": { "silicon": false }']))
        out.append(("airplay", "no battery, so no silicon helper to ask",
                    ['    // the Wi-Fi radio\'s power save is the silicon helper\'s verb, and that module is not loaded here',
                     '    "powersave": false']))
    if not panel:
        out.append(("panorama", "no internal panel",
                    ['    // a DP connector is a DisplayPort socket here (on a laptop it is a USB-C one)',
                     '    "portLabels": { "usbc": "DisplayPort" }']))
    return found, out


def ask_programs(dry):
    """Which programs may follow the theme: themectl's question, about those nobody answered for."""
    tool = [sys.executable, "-B", os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "theme", "themectl")]
    p = subprocess.run(tool + ["programs", "--json"], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    try:
        open_ = [a["name"] for a in json.loads(p.stdout) if a["here"] and a["said"] is None]
    except ValueError:
        return
    if not open_:
        return
    print()
    if dry or not (sys.stdin.isatty() and sys.stdout.isatty()):
        print("these programs can take the theme's colours, once you say so with `lares theme ask`: " + ", ".join(open_))
        return
    sys.stdout.flush()
    subprocess.run(tool + ["ask"])


def main(argv):
    dry = False
    for a in argv:
        if a == "--dry-run":
            dry = True
        else:
            print("usage: lares init [--dry-run]", file=sys.stderr)
            return 2
    conf = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"), "quickshell", "config")
    found, files = plan()
    print("this machine: " + ", ".join(found))
    if not files:
        print("nothing to write: the defaults are right for it")
    for name, why, body in files:
        path = os.path.join(conf, name + ".jsonc")
        old = [p for p in jsonc.candidates(path) if os.path.exists(p)]   # its former name too (shell.jsonc for lares.jsonc)
        if old and says(old[0], body):
            print("ok     %s says it already (%s)" % (old[0], why))
            continue
        if old:
            print("KEPT   %s is yours; for this machine (%s) it wants:" % (old[0], why))
            print("\n".join("       " + b for b in body))
            continue
        if dry:
            print("WOULD  write %s (%s)" % (path, why))
            print("\n".join("       " + b for b in body))
            continue
        os.makedirs(conf, exist_ok=True)
        with open(path, "x", encoding="utf-8") as f:
            f.write(head(name) + "{\n" + "\n".join(body) + "\n}\n")
        print("WROTE  %s (%s)" % (path, why))
    ask_programs(dry)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

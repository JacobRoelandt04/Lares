"""programs.py -- the terminal and the file manager of this desktop, and what each terminal's command line means.

    terminal()        -> the argv a command is added to
    files(path)       -> the argv that shows a folder
    TERMINALS         -> the terminals Lares can start, and those session restore can start again as they were

Both are lares.jsonc's (`terminal`, `files`) when it says so, else what the system itself says, asked at each use: a program can be installed or made
the default at any time. tools/shell/lares-open is this for the shell. The browser needs none of it: a link is given to xdg-open.

A row of TERMINALS: run     what stands between the terminal and a command
    and, for session restore: dir  (its option for the directory, "=" at the end when it takes one word);  values  the options that take the next word;
    end  the words after which everything is the command (kitty's `-e` is a plain flag);  head  words that always come first;  own  the word that gives
    it a process of its own (without it, a second window can be the first one's)
From each project's own manual (foot.1, alacritty.1, wezterm's StartCommand, konsole's Application.cpp, ghostty's Config.zig, `kitty --help` 0.50).
"""
import os
import re
import shlex
import shutil
import subprocess

import jsonc

TERMINALS = {
    "kitty": {"run": ["-e"], "dir": "--directory", "dirs": ["-d", "--directory", "--working-directory"], "end": ["--"],
              "values": ["-o", "--override", "-T", "--title", "--class", "--app-id", "--name", "--os-window-tag", "-c", "--config", "--session", "--listen-on",
                         "--start-as", "--instance-group", "-w", "--watcher", "--position", "--wait-for-single-instance-window-close"]},
    "foot": {"run": [], "dir": "--working-directory=", "dirs": ["-D", "--working-directory"], "end": ["--"],
             "values": ["-c", "--config", "-o", "--override", "-f", "--font", "-w", "--window-size-pixels", "-W", "--window-size-chars", "-t", "--term", "-T", "--title",
                        "-a", "--app-id", "--class", "--pty", "-p", "--print-pid", "-d", "--log-level"]},
    "ghostty": {"run": ["-e"], "dir": "--working-directory=", "dirs": ["--working-directory"], "end": ["-e"], "values": [], "own": "--gtk-single-instance=false"},
    "alacritty": {"run": ["-e"], "dir": "--working-directory", "dirs": ["--working-directory"], "end": ["-e", "--command"],
                  "values": ["--class", "--config-file", "--embed", "-o", "--option", "--socket", "-T", "--title"]},
    "wezterm": {"run": ["start", "--"], "dir": "--cwd", "dirs": ["--cwd"], "end": ["--", "-e"], "head": ["start"], "own": "--always-new-process",
                "values": ["--class", "--workspace", "--position", "--domain", "--config", "--config-file"]},
    "konsole": {"run": ["-e"], "dir": "--workdir", "dirs": ["--workdir"], "end": ["-e"], "own": "--separate",
                "values": ["--profile", "--layout", "--tabs-from-file", "-p", "-T", "--title"]},
    "ptyxis": {"run": ["--"]},
    "gnome-terminal": {"run": ["--"]},
    "xfce4-terminal": {"run": ["-x"]},
    "xterm": {"run": ["-e"]},
}
BROWSERS = ("yazi", "ranger", "lf", "nnn")           # file managers for a terminal


def terminal_name(argv):
    """The TERMINALS name of a running terminal's argv, "" for anything else and for one session restore cannot start again."""
    name = os.path.basename(argv[0]) if argv else ""
    name = "wezterm" if name == "wezterm-gui" else name
    return name if "dir" in TERMINALS.get(name, {}) else ""


def split(argv):
    """A terminal's argv -> (its options without any directory, the command it was given)."""
    t = TERMINALS[terminal_name(argv)]
    opts, i = [], 1
    while i < len(argv) and argv[i] in t.get("head", []):
        i += 1
    while i < len(argv):
        a = argv[i]
        if a in t["end"]:
            return opts, argv[i + 1:]
        short = next((d for d in t["dirs"] if len(d) == 2 and a.startswith(d) and len(a) > 2 and not a.startswith("--")), "")      # -d/some/where
        if a in t["dirs"]:
            i += 1
        elif a.startswith("--") and "=" in a:
            if a.split("=", 1)[0] not in t["dirs"]:
                opts.append(a)
        elif a in t["values"]:
            opts.extend(argv[i:i + 2])
            i += 1
        elif not a.startswith("-") or a == "-":
            return opts, argv[i:]
        elif not short:
            opts.append(a)
        i += 1
    return opts, []


def join(argv0, cwd, opts, command):
    """The argv that starts a terminal of split() again, in CWD."""
    t = TERMINALS[terminal_name([argv0])]
    where = [] if not cwd else [t["dir"] + cwd] if t["dir"].endswith("=") else [t["dir"], cwd]
    own = [t["own"]] if t.get("own") and t["own"] not in opts else []
    if not command:
        end = []
    elif terminal_name([argv0]) == "kitty":                       # its -e is among its options
        end = ["--"] if command[0].startswith("-") else []
    else:
        end = [w for w in t["run"] if w not in t.get("head", [])]
    return [argv0] + t.get("head", []) + where + own + list(opts) + end + list(command)


# ------------------------------------------------------------------------------------------------------- what this desktop uses


def _own(key):
    """lares.jsonc's KEY when it is a command (a list of texts, the first one the program)."""
    base = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"), "quickshell/config")
    try:
        v = jsonc.load(jsonc.resolve(os.path.join(os.environ.get("LARES_CONFIG_DIR") or base, "lares.jsonc")))
        v = v.get(key) if isinstance(v, dict) else None
    except (OSError, ValueError):
        return None
    return v if isinstance(v, list) and v and v[0] and all(isinstance(x, str) for x in v) else None


def terminal():
    """lares.jsonc's; xdg-terminal-exec (the desktop's own setting: xdg-terminals.list); $TERMINAL; Debian's choice; the first one installed. [] with none."""
    own = _own("terminal")
    if own:
        return own
    if shutil.which("xdg-terminal-exec"):
        return ["xdg-terminal-exec"]
    env = shlex.split(os.environ.get("TERMINAL") or "")
    if env and shutil.which(env[0]):
        name = os.path.basename(env[0])
        return env + (TERMINALS[name]["run"] if name in TERMINALS else ["-e"])
    if shutil.which("x-terminal-emulator"):
        return ["x-terminal-emulator", "-e"]
    return next(([n] + t["run"] for n, t in TERMINALS.items() if shutil.which(n)), [])


def folder_default():
    """The .desktop file the system opens a folder with, "" with none."""
    try:
        p = subprocess.run(["xdg-mime", "query", "default", "inode/directory"], capture_output=True, text=True, timeout=5, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return p.stdout.strip()


def files(path):
    """lares.jsonc's ({path} filled in, or the path at its end); what the system opens a folder with; else yazi or one like it in the terminal."""
    own = _own("files")
    if own:
        return [a.replace("{path}", path) for a in own] + ([] if any("{path}" in a for a in own) else [path])
    if not folder_default():
        term, tui = terminal(), next((b for b in BROWSERS if shutil.which(b)), "")
        if term and tui:
            return term + [tui, path]
    return ["xdg-open", path]

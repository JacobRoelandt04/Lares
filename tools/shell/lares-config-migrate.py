#!/usr/bin/env python3
"""lares config migrate [--dry-run] -- ONE TIME: the shell's own file gets its new name and the theme its own file (2026-12).

    config/shell.jsonc  ->  config/lares.jsonc   (every key but "theme", every comment kept)
                            config/theme.jsonc   (the "theme" object's keys at its top level, with the comments that stood above it and
                                                  inside it)

Until it is run nothing changes: the shell, themectl and `lares` read shell.jsonc by its former name (tools/lib/jsonc.py FORMER,
JsonComments.formerOf) and the theme's settings from its "theme" object while theme.jsonc does not exist. It never runs by itself (a routine
command never writes a config the user owns): the plan and its diff are shown, then a typed yes. Before anything is written the two new
texts are parsed and must hold exactly what the old file held (the theme in one, the rest in the other), or nothing is written. The old
file is copied to ~/.local/state/lares/config-backup/ before it goes.

REFUSED (exit 1, nothing written): a shell.jsonc that is a link (move it where it points yourself), one that does not parse, a "theme" that is
not an object, a lares.jsonc AND a shell.jsonc (lares.jsonc is the one read: remove the other yourself), a theme.jsonc AND a "theme" in the
shell's own file (theme.jsonc is the one read: move what you want of the other by hand), a file that changed while the plan was shown.
Run twice, the second run has nothing to do (exit 0). LARES_CONFIG_DIR names the config directory (lares sets it; default
$XDG_CONFIG_HOME/quickshell). tools/dev/lares_config_migrate_cases.py holds it to all of this (fake homes).
"""
import difflib
import hashlib
import os
import shutil
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "lib"))
import jsonc  # noqa: E402

HOME = os.path.expanduser("~")
ARM = os.environ.get("LARES_MIGRATE_ARM", "")   # the probe's faults: dropcomments, overwrite, noverify


def tilde(p):
    return "~" + p[len(HOME):] if p == HOME or p.startswith(HOME + "/") else p


def config_dir():
    return os.environ.get("LARES_CONFIG_DIR") or os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "quickshell")


def state_dir():
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local", "state"), "lares", "config-backup")


def existing(paths):
    return [p for p in paths if os.path.lexists(p)]


# ---- where the "theme" member stands in the text --------------------------------------------------------------------------------

def member(text, name):
    """(start of the member's comment block, start of its key, end of its value, end of what goes with it) of a top-level member, or
    None. The comment block is the `//` lines right above the key; what goes with it runs to the end of the line its value (and comma)
    ends on. Raises ValueError for a text this cannot walk (it is then refused)."""
    i, n, depth = 0, len(text), 0
    key_at, want_value, val_at = None, False, None
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            if j >= n:
                raise ValueError("a string that does not end")
            if depth == 1 and val_at is None and text[i + 1:j] == name:
                k = j + 1
                while k < n and text[k] in " \t\r\n":
                    k += 1
                if k < n and text[k] == ":":
                    key_at, want_value = i, True
                    i = k + 1
                    continue
            if want_value:
                raise ValueError('"%s" is not an object' % name)
            i = j + 1
            continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            if j < 0:
                raise ValueError("a comment that does not end")
            i = j + 2
            continue
        if c in "{[":
            if want_value:
                if c != "{":
                    raise ValueError('"%s" is not an object' % name)
                val_at, want_value, val_depth = i, False, depth
            depth += 1
        elif c in "}]":
            depth -= 1
            if val_at is not None and depth == val_depth:
                end = i + 1
                k = end
                while k < n and text[k] in " \t":
                    k += 1
                if k < n and text[k] == ",":
                    end = k + 1
                line_end = text.find("\n", end)
                line_end = n if line_end < 0 else line_end + 1
                if text[end:line_end].strip():          # something else on the line: keep it
                    line_end = end
                # the comment block above the key
                line_start = text.rfind("\n", 0, key_at) + 1
                if text[line_start:key_at].strip():     # something before the key on its line
                    raise ValueError('"%s" shares its line with another member' % name)
                start = line_start
                while start > 0:
                    prev = text.rfind("\n", 0, start - 1) + 1
                    if text[prev:start].strip().startswith("//"):
                        start = prev
                    else:
                        break
                return start, line_start, val_at, i + 1, line_end
        elif want_value and c not in " \t\r\n":
            raise ValueError('"%s" is not an object' % name)
        i += 1
    if want_value or val_at is not None:
        raise ValueError("the file ends inside \"%s\"" % name)
    return None


def dedent(lines, k=4):
    return [l[k:] if l.startswith(" " * k) else l.lstrip(" ") for l in lines]


def split(text, source):
    """(the new lares.jsonc text, the theme.jsonc text or None) of the shell's own file's text."""
    at = member(text, "theme")
    if at is None:
        return text, None
    start, key_line, val_at, val_end, end = at
    comments = text[start:key_line].splitlines()
    inner = text[val_at + 1:val_end - 1]
    body = inner.split("\n")
    if body and not body[0].strip():
        body = body[1:]
    if body and not body[-1].strip():
        body = body[:-1]
    if ARM == "dropcomments":
        body = [l for l in body if not l.strip().startswith("//")]
    theme = ("// theme.jsonc -- the theme's settings: the theme button, the programs themectl touches, the pairs, the curtain and the wallpapers.\n"
             "// Moved here from %s by `lares config migrate` (%s); .examples/theme.jsonc documents every key. The comments\n"
             "// below are the ones that stood above the \"theme\" object.\n" % (os.path.basename(source), time.strftime("%Y-%m-%d"))
             + "".join(l + "\n" for l in dedent(comments))
             + "{\n" + "".join(l + "\n" for l in dedent(body)) + "}\n")
    indent = text[key_line:val_at][:len(text[key_line:val_at]) - len(text[key_line:val_at].lstrip(" "))]
    note = indent + "// THE THEME's settings (the theme button, themectl, the curtain, the wallpapers) are config/theme.jsonc's.\n"
    rest = text[:start] + note + text[end:]
    if not text[val_end:end].strip().startswith(","):   # the last member: the comma before it goes too
        k = start - 1
        while k >= 0 and text[k] in " \t\r\n":
            k -= 1
        if k >= 0 and text[k] == ",":
            rest = rest[:k] + rest[k + 1:]
    if rest.startswith("// shell.jsonc"):
        rest = "// lares.jsonc" + rest[len("// shell.jsonc"):]
    return rest, theme


def unified(a, b, old, new):
    lines = difflib.unified_diff(old.splitlines(True), new.splitlines(True), a, b)
    return "".join(l if l.endswith("\n") else l + "\n\\ No newline at end of file\n" for l in lines)


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def write_new(path, text, mode):
    """A file that must not exist yet (O_EXCL): another one there refuses."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    flags = os.O_WRONLY | os.O_CREAT | (0 if ARM == "overwrite" else os.O_EXCL) | (os.O_TRUNC if ARM == "overwrite" else 0)
    fd = os.open(path, flags, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())


def main(argv):
    dry = False
    for a in argv:
        if a == "--dry-run":
            dry = True
        else:
            print("usage: lares config migrate [--dry-run]", file=sys.stderr)
            return 2
    cdir = config_dir()
    conf = os.path.join(cdir, "config")
    new_main = os.path.join(conf, "lares.jsonc")
    new_theme = os.path.join(conf, "theme.jsonc")
    mains = existing(jsonc.candidates(new_main)[:4])                  # lares.* (its own names)
    formers = existing(jsonc.candidates(new_main)[4:])                # shell.* (the former name)
    themes = existing(jsonc.candidates(new_theme))
    if mains and formers:
        print("REFUSED: %s and %s both exist; the shell reads %s -- remove the other yourself"
              % (tilde(mains[0]), tilde(formers[0]), tilde(mains[0])))
        return 1
    source = (mains or formers or [None])[0]
    if source is None:
        print("nothing to do: there is no shell.jsonc (the shell runs on its defaults; .examples/lares.jsonc and .examples/theme.jsonc are the templates)")
        return 0
    if os.path.islink(source):
        print("REFUSED: %s is a link to %s -- move it where it points yourself (lares.jsonc + theme.jsonc)" % (tilde(source), os.path.realpath(source)))
        return 1
    with open(source, encoding="utf-8") as f:
        old = f.read()
    try:
        whole = jsonc.loads(old)
    except ValueError as e:
        print("REFUSED: %s does not parse (%s) -- `lares config` says where; nothing was written" % (tilde(source), e))
        return 1
    if not isinstance(whole, dict):
        print("REFUSED: %s is not an object" % tilde(source))
        return 1
    if "theme" in whole and themes:
        print("REFUSED: %s exists and %s still has a \"theme\" object (theme.jsonc is the one read) -- move what you want of it by hand"
              % (tilde(themes[0]), tilde(source)))
        return 1
    if "theme" in whole and not isinstance(whole["theme"], dict):
        print("REFUSED: \"theme\" in %s is not an object (the shell reads none of it) -- take it out by hand" % tilde(source))
        return 1
    renamed = source in formers
    if not renamed and "theme" not in whole:
        print("nothing to do: %s is the shell's own file%s" % (tilde(source), " and %s the theme's" % tilde(themes[0]) if themes else ""))
        return 0
    try:
        rest, theme = split(old, source)
    except ValueError as e:
        print("REFUSED: %s: %s -- move it by hand; nothing was written" % (tilde(source), e))
        return 1
    # the two new texts hold exactly what the old one did
    want_rest = {k: v for k, v in whole.items() if k != "theme"}
    try:
        got_rest = jsonc.loads(rest)
        got_theme = jsonc.loads(theme) if theme is not None else None
    except ValueError as e:
        got_rest, got_theme = None, e
    if ARM != "noverify" and (got_rest != want_rest or (theme is not None and got_theme != whole["theme"])):
        print("REFUSED: the moved text would not hold what %s holds (%s) -- move it by hand; nothing was written" % (tilde(source), got_theme))
        return 1
    target_main = new_main if renamed else source
    print("the shell's own file:  %s -> %s" % (tilde(source), tilde(target_main)) if renamed else "the shell's own file:  %s (stays)" % tilde(source))
    if theme is not None:
        print("the theme's settings:  its \"theme\" object -> %s" % tilde(new_theme))
    print()
    sys.stdout.write(unified(tilde(source) + " (now)", tilde(target_main) + " (after)", old, rest))
    if theme is not None:
        print()
        sys.stdout.write(unified("/dev/null", tilde(new_theme) + " (new)", "", theme))
    backup = os.path.join(state_dir(), "%s.%s" % (os.path.basename(source), time.strftime("%Y%m%d-%H%M%S")))
    print("\n%s is copied to %s first." % (tilde(source), tilde(backup)))
    if dry:
        print("nothing was changed (--dry-run)")
        return 0
    sys.stdout.write("\nType yes to write the files above: ")
    sys.stdout.flush()
    answer = sys.stdin.readline().strip()
    if not sys.stdin.isatty():
        print()
    if answer != "yes":
        print("nothing was written")
        return 1
    before = hashlib.sha256(old.encode("utf-8")).hexdigest()
    if os.path.islink(source) or not os.path.isfile(source) or sha(source) != before:
        print("REFUSED: %s changed while the plan was shown -- nothing was written; run it again" % tilde(source))
        return 1
    mode = os.stat(source).st_mode & 0o777
    made = []
    try:
        os.makedirs(os.path.dirname(backup), exist_ok=True)
        shutil.copy2(source, backup)
        if theme is not None:                           # the theme first: while the shell's own file still has it, both say the same
            write_new(new_theme, theme, mode)
            made.append(new_theme)
            print("written     %s" % tilde(new_theme))
        if renamed:
            write_new(new_main, rest, mode)
            made.append(new_main)
            print("written     %s" % tilde(new_main))
            os.unlink(source)
            print("removed     %s (a copy is %s)" % (tilde(source), tilde(backup)))
        else:
            tmp = source + ".lares-migrate"
            with open(tmp, "w", encoding="utf-8") as f:
                f.write(rest)
            os.chmod(tmp, mode)
            os.replace(tmp, source)
            print("written     %s" % tilde(source))
    except OSError as e:
        print("FAILED: %s -- taking back what this run wrote" % e)
        for p in made:
            try:
                os.unlink(p)
            except OSError:
                pass
        return 1
    print("done: the shell reads the new files at once (`lares config` checks them)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""lares config keep [--dry-run] -- a default that changed, and your config that never said what you want: the line that keeps the old value.

An update of Lares may change a default. Where your config sets that key nothing changes for you; where it does not, your shell would change by
itself. This compares the defaults you had (the schemas, .examples/schema/, of the copy you run) with the new ones, and for every such key shows
the line that keeps the old value, as a diff of your own file.

    yes       every line is written                 1 3    only those lines
    no        none: you take the new values         anything else: later, you are asked again

An answer settles it: the new defaults are then the ones you had (~/.local/state/lares/tool/config-defaults/). A deploy that brings such a
change says so and leaves the old defaults on record, so the question can also be answered after it.

Your file keeps its comments and its order: a line goes at the end of the object it belongs to. Before anything is written the new text is parsed
and must hold what the old one held plus exactly those keys. The old file is copied to ~/.local/state/lares/config-backup/.

`lares` runs it with --new <schemas>, --state <the record>, --deployed <schemas of the copy that runs>; --settle is the deploy's question: it
starts the record and prints one line when lines wait. tools/dev/lares_config_keep_cases.py holds it to all of this.
"""
import argparse
import difflib
import importlib.util
import json
import os
import shutil
import sys
import time

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lib"))
import atomic  # noqa: E402
import jsonc  # noqa: E402

_spec = importlib.util.spec_from_file_location("lares_config_check", os.path.join(HERE, "lares-config-check.py"))
check = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check)

ARM = os.environ.get("LARES_KEEP_ARM", "")   # the cases' faults: ignoreset, noverify, forget
GONE = object()
# What an entry nobody wrote in a map meant before the schemas said it (`x-unset`): (file, path of the map) -> value.
UNSET_BEFORE = {("theme", ("targets",)): True}       # until Universal 3.2 every program followed the theme unless it was false


# ---- what changed ---------------------------------------------------------------------------------------------------------------

def schemas(d):
    out = {}
    for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if f.endswith(".schema.json"):
            with open(os.path.join(d, f), encoding="utf-8") as fh:
                out[f[:-len(".schema.json")]] = json.load(fh)
    return out


def defaults(schema):
    """{path: (default, its node)}; a map with a default of its own is taken key by key, as the shell merges it."""
    out = {}
    for path, node in check.leaves(schema):
        if "default" not in node:
            continue
        d = node["default"]
        if isinstance(d, dict) and d:
            for k, v in d.items():
                out[path + (k,)] = (v, node.get("properties", {}).get(k) or node.get("additionalProperties") or {})
        else:
            out[path] = (d, node)
    return out


def changed(old, new):
    """(file, path, old value, new value, whether the new schema still takes the old value) of every default that differs."""
    for name in old:
        if name not in new:
            continue
        was, now = defaults(old[name]), defaults(new[name])
        maps = {p: n for p, n in check.leaves(old[name])}
        for path, node in check.leaves(new[name]):
            if "x-unset" not in node or path not in maps:
                continue
            v = maps[path].get("x-unset", UNSET_BEFORE.get((name, path)))
            for k, sub in node.get("properties", {}).items() if v is not None and v != node["x-unset"] else ():
                yield name, path + (k,), v, node["x-unset"], check.take(sub, v, path + (k,))[0]
        known = {p for p, _ in check.leaves(new[name])}
        for path, (v, _) in was.items():
            there = now.get(path)
            if there is None:
                if path[:-1] not in known:            # the key itself is gone: a line would be a mistake
                    continue
                there = (GONE, {})                    # an entry of a map's default
            if there[0] is GONE or json.dumps(v, sort_keys=True) != json.dumps(there[0], sort_keys=True):
                ok, problems = check.take(there[1] if isinstance(there[1], dict) else {}, v, path)
                yield name, path, v, there[0], ok and not problems


# ---- your files -------------------------------------------------------------------------------------------------------------------

def file_of(name, cdir):
    """(the file a key of <name> goes in, the path in front of the key): the theme's settings may still stand in the shell's own file."""
    if name == "theme":
        _, path, inside = jsonc.theme_settings(cdir)
        return path, (("theme",) if inside else ())
    return jsonc.resolve(os.path.join(cdir, "config", name + ".jsonc")), ()


def said(file):
    """What a file says; nothing for one that is not there or holds only comments. ValueError when it does not parse."""
    old = ""
    if os.path.exists(file):
        with open(file, encoding="utf-8") as f:
            old = f.read()
    value = jsonc.loads(old) if jsonc.strip(old).strip() else {}
    if not isinstance(value, dict):
        raise ValueError("it is not an object")
    return old, value


def is_set(value, path):
    """Your file says something about the key: the key itself, or something that is no object where the way to it should be."""
    for p in path:
        if not isinstance(value, dict):
            return True
        if p not in value:
            return False
        value = value[p]
    return True


def objects(clean):
    """{path: (offset of `{`, offset of `}`, end of the last value or None)} of every object of a comment-free text that parses."""
    out, stack, i, n = {}, [], 0, len(clean)
    key, last = None, None                 # the key being read; the end of the value just read

    def done(end):
        if stack:
            stack[-1]["last"] = end
    while i < n:
        c = clean[i]
        if c == '"':
            j = i + 1
            while clean[j] != '"':
                j += 2 if clean[j] == "\\" else 1
            k = j + 1
            while k < n and clean[k] in " \t\r\n":
                k += 1
            if stack and stack[-1]["kind"] == "{" and stack[-1]["want"] and k < n and clean[k] == ":":
                key = json.loads(clean[i:j + 1])
                stack[-1]["want"] = False
                i = k + 1
                continue
            done(j + 1)
            i = j + 1
        elif c in "{[":
            at = () if not stack else stack[-1]["path"] + ((key,) if stack[-1]["kind"] == "{" else (stack[-1]["n"],))
            stack.append({"kind": c, "path": at, "open": i, "last": None, "want": True, "n": 0})
            i += 1
        elif c in "}]":
            top = stack.pop()
            if c == "}":
                out[top["path"]] = (top["open"], i, top["last"])
            i += 1
            done(i)
        elif c == ",":
            stack[-1]["want"] = True
            stack[-1]["n"] += 1
            i += 1
        elif c in " \t\r\n":
            i += 1
        else:
            while i < n and clean[i] not in ",]} \t\r\n":
                i += 1
            done(i)
    return out


def with_key(text, path, value, note):
    """The text with one key more, at the end of the deepest object of its path that is there."""
    if not jsonc.strip(text).strip():
        text += "{\n}\n"
    spans = objects(jsonc.strip(text))
    depth = max(i for i in range(len(path)) if path[:i] in spans)
    start, end, last = spans[path[:depth]]
    for k in reversed(path[depth + 1:]):
        value = {k: value}
    line = "%s: %s" % (json.dumps(path[depth], ensure_ascii=False), json.dumps(value, ensure_ascii=False))
    if last is not None and "\n" not in text[last:end]:               # { "a": 1 }: on the same line
        return text[:last] + ", " + line + text[last:]
    row = text.rfind("\n", 0, start) + 1
    outer = text[row:start][:len(text[row:start]) - len(text[row:start].lstrip())]
    if last is None:
        pad = outer + "    "
        head, tail = text[:start + 1] + text[start + 1:end].rstrip(), text[end:]
    else:
        row = text.rfind("\n", 0, last) + 1                            # the row the last value ends on gives the indent
        pad = text[row:last][:len(text[row:last]) - len(text[row:last].lstrip())]
        body = text[last:end].rstrip()                                # a comment after the last value stays where it is
        head, tail = text[:last] + "," + body, text[end:]
    note = "%s// %s\n" % (pad, note)
    return head + "\n%s%s%s\n%s" % ("" if note in text[start:end] else note, pad, line, outer) + tail       # (said once per object)


def put(value, path, v):
    for p in path[:-1]:
        value = value.setdefault(p, {})
    value[path[-1]] = v


class Line:
    def __init__(self, name, path, old, new, file, front):
        self.name, self.path, self.old, self.new, self.file, self.at = name, path, old, new, file, front + path

    def note(self):
        return "kept: the default is %s since %s" % ("gone" if self.new is GONE else check.shown(self.new), time.strftime("%Y-%m-%d"))


def rewrite(file, lines):
    """(the text now, the text after) of a file with these lines more; ValueError when the result would not hold exactly that."""
    old, want = said(file)
    new = old
    for x in lines:
        new = with_key(new, x.at, x.old, x.note())
        put(want, x.at, x.old)
    if ARM == "noverify":
        new = new.replace(",", "", 1)
    elif jsonc.loads(new) != want:
        raise ValueError("the new text would not hold what it should")
    return old, new


def waiting(old, new, cdir):
    """(the lines that keep an old value, what cannot be kept, the files that cannot be read)."""
    lines, words, broken, values = [], [], {}, {}
    for name, path, was, now, fits in changed(old, new):
        try:
            file, front = file_of(name, cdir)
            if file not in values:
                values[file] = said(file)[1]
        except (OSError, ValueError) as e:
            broken[name] = "%s.jsonc cannot be read (%s): `lares config` says where" % (name, e)
            continue
        if ARM != "ignoreset" and is_set(values[file], front + path):
            continue
        if not fits:
            words.append("%s  %s was %s and is now %s; the old value is not taken any more" % (name, check.path_words(path), check.shown(was), check.shown(now)))
            continue
        lines.append(Line(name, path, was, now, file, front))
    return lines, words, list(broken.values())


# ---- the command --------------------------------------------------------------------------------------------------------------------

def record(new_dir, state):
    """The defaults you had, from now on."""
    if ARM == "forget":
        return
    tmp = state + ".new"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(os.path.dirname(state), exist_ok=True)
    shutil.copytree(new_dir, tmp)
    shutil.rmtree(state, ignore_errors=True)
    os.rename(tmp, state)


def main(argv):
    ap = argparse.ArgumentParser(prog="lares config keep", description="the line that keeps an old default, where your config says nothing")
    ap.add_argument("--dry-run", action="store_true", help="show the lines and write nothing")
    for hidden in ("--new", "--state", "--deployed"):
        ap.add_argument(hidden, default="", help=argparse.SUPPRESS)
    ap.add_argument("--settle", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--summary", action="store_true", help=argparse.SUPPRESS)
    a = ap.parse_args(argv)
    cdir = os.environ.get("LARES_CONFIG_DIR") or os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "quickshell")
    if not os.path.isdir(a.new):                       # a commit older than the schemas
        return 0
    had = a.state if os.path.isdir(a.state) else a.deployed
    if not os.path.isdir(had):                         # nothing ran here before: every default is the one you get
        if a.settle:
            record(a.new, a.state)
        elif not a.summary:
            print("nothing is deployed yet: there is no older default to keep")
        return 0
    lines, gone, broken = waiting(schemas(had), schemas(a.new), cdir)
    words = gone + broken
    if a.settle or a.summary:
        if a.settle and not lines and not words:
            record(a.new, a.state)
        elif a.settle and had != a.state:
            record(had, a.state)
        if lines or words:
            print("%d changed default%s your config says nothing about: `lares config keep` shows the line%s to keep what you had"
                  % (len(lines) + len(words), "" if len(lines) + len(words) == 1 else "s", "" if len(lines) == 1 else "s"))
        return 0
    if not lines and not words:
        print("nothing to keep: no default changed that your config leaves open")
        if not a.dry_run:
            record(a.new, a.state)
        return 0
    files = {}
    for x in lines:
        files.setdefault(x.file, []).append(x)
    home = os.path.expanduser("~")
    tilde = lambda p: "~" + p[len(home):] if p.startswith(home + "/") else p  # noqa: E731
    for i, x in enumerate(lines, 1):
        print("%2d  %s  %s: you have %s, the new default is %s"
              % (i, x.name, check.path_words(x.path), check.shown(x.old), "none" if x.new is GONE else check.shown(x.new)))
    for w in words:
        print(" -  " + w)
    print()
    for file, xs in files.items():
        try:
            old, new = rewrite(file, xs)
        except ValueError as e:
            print("REFUSED: %s: %s -- add the lines by hand" % (tilde(file), e))
            return 1
        sys.stdout.writelines(difflib.unified_diff(old.splitlines(True), new.splitlines(True), tilde(file) + " (now)", tilde(file) + " (after)", n=2))
        print()
    if a.dry_run:
        print("nothing was changed (--dry-run)")
        return 0
    if broken:
        print("make the file right first, then ask again: nothing was written")
        return 1
    if not lines:
        record(a.new, a.state)
        return 0
    print("yes writes every line, numbers (1 3) only those, no takes the new defaults, anything else leaves it for later: ", end="", flush=True)
    answer = sys.stdin.readline().strip().lower()
    if not sys.stdin.isatty():
        print()
    numbers = answer.replace(",", " ").split()
    if answer == "yes":
        chosen = lines
    elif answer == "no":
        chosen = []
    elif numbers and all(n.isdigit() and 1 <= int(n) <= len(lines) for n in numbers):
        chosen = [lines[int(n) - 1] for n in dict.fromkeys(numbers)]
    else:
        print("nothing was written; you are asked again next time")
        return 1
    backup = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(home, ".local", "state"), "lares", "config-backup")
    for file, xs in files.items():
        xs = [x for x in xs if x in chosen]
        if not xs:
            continue
        old, new = rewrite(file, xs)                    # read again: the file may have changed while the lines were shown
        real = os.path.realpath(file)
        if old:
            os.makedirs(backup, exist_ok=True)
            shutil.copy2(real, os.path.join(backup, "%s.%s" % (os.path.basename(file), time.strftime("%Y%m%d-%H%M%S"))))
        mode = os.stat(real).st_mode & 0o777 if old else 0o644
        atomic.write_bytes(real, new.encode("utf-8"))
        os.chmod(real, mode)
        print("written     %s (%d line%s)" % (tilde(file), len(xs), "" if len(xs) == 1 else "s"))
    record(a.new, a.state)
    if not chosen:
        print("nothing was written: the new defaults are yours")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

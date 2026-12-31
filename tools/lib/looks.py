"""YOUR LOOKS: the values a mockup's Save keeps beside your config, in config/looks.json. git does not see that folder, so a Save
never stands in the way of the next `git pull`.

    { "clock": { "values": { "monthParams": { "gap": 12 }, "demoParams": { "day": 3 } },
                 "shared": ["monthParams.gap"], "mockupOnly": ["demoParams.day"] } }

One entry per mockup, by its file's name (mockups/clock.qml): what each row of its lists is set to; `shared`, the rows whose value goes
to a component that other modules use too; `mockupOnly`, the rows the shell had no place for when they were saved. Who reads it: the mockup when it opens, and `lares deploy`, which lays the values over the copy
it makes (tools/dev/mockup_promote.py lay).

A file that is broken is never written over: every reader says what is wrong with it (Broken) and goes on without.
"""
import hashlib
import json
import os
import sys

import atomic

NAME = "looks.json"


class Broken(Exception):
    """The file is there and is not what this module writes."""


def default_path():
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config")
    return os.path.join(base, "quickshell", "config", NAME)


MARKS = ("shared", "mockupOnly")


def _checked(obj):
    if not isinstance(obj, dict):
        raise Broken("it holds no object of mockups")
    out = {}
    for name, one in obj.items():
        values = one.get("values") if isinstance(one, dict) else None
        if not isinstance(values, dict) or not all(isinstance(rows, dict) for rows in values.values()):
            raise Broken('"%s" has no "values" of lists' % name)
        out[name] = {"values": values}
        for mark in MARKS:
            keys = one.get(mark, [])
            if not isinstance(keys, list) or not all(isinstance(k, str) for k in keys):
                raise Broken('"%s" of "%s" is no list of rows' % (mark, name))
            out[name][mark] = keys
    return tidy(out)


def tidy(looks):
    """Without what is empty, and in one order: the same looks are the same text."""
    out = {}
    for name in sorted(looks):
        values = {lid: {p: rows[p] for p in sorted(rows)} for lid, rows in sorted(looks[name]["values"].items()) if rows}
        if values:
            out[name] = {"values": values}
            for mark in MARKS:
                keys = sorted({k for k in looks[name].get(mark, []) if k.partition(".")[2] in values.get(k.partition(".")[0], {})})
                if keys:
                    out[name][mark] = keys
    return out


def for_shell(looks):
    """The looks a deploy lays: without the rows only the mockup shows."""
    out = {}
    for name, one in looks.items():
        only = set(one.get("mockupOnly", []))
        out[name] = {"values": {lid: {p: v for p, v in rows.items() if "%s.%s" % (lid, p) not in only} for lid, rows in one["values"].items()},
                     "shared": one.get("shared", [])}
    return tidy(out)


def read(path):
    """The looks, {} when there is no file."""
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        return {}
    except (OSError, UnicodeDecodeError) as e:
        raise Broken(str(e))
    if not text.strip():
        return {}
    try:
        return _checked(json.loads(text))
    except ValueError as e:
        raise Broken("it does not parse: %s" % e)


def write(path, looks):
    """The whole file at once; no file when nothing is left. A link (a folder of dotfiles) stays a link."""
    path = os.path.realpath(path)
    looks = tidy(looks)
    if looks:
        atomic.write_bytes(path, (json.dumps(looks, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))
    elif os.path.exists(path):
        os.unlink(path)


def ident(looks):
    """Twelve characters that stand for what a deploy lays, "" for nothing: what a deployed copy's name ends in."""
    looks = for_shell(looks)
    if not looks:
        return ""
    return hashlib.sha256(json.dumps(looks, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()[:12]


def rows(looks, name):
    """[(list, prop, value)] of one mockup."""
    return [(lid, prop, v) for lid, props in looks.get(name, {}).get("values", {}).items() for prop, v in props.items()]


def counted(looks):
    """"3 values of clock, 1 of weather"."""
    return ", ".join("%d%s of %s" % (len(rows(looks, n)), (" value" if len(rows(looks, n)) == 1 else " values") if i == 0 else "", n)
                     for i, n in enumerate(sorted(looks)))


def main(argv):
    """looks.py ident|counted FILE; show FILE [the record of the deployed copy]; drop FILE MOCKUP...: what tools/shell/lares asks of the file."""
    verb, path, args = argv[1], argv[2], argv[3:]
    try:
        looks = read(path)
    except Broken as e:
        print("lares: %s is left out: %s" % (path, e), file=sys.stderr)
        return 1
    if verb == "ident":
        print(ident(looks))
    elif verb == "counted":
        print(counted(for_shell(looks)))
    elif verb == "show":
        try:
            with open(args[0], encoding="utf-8") as f:
                record = json.load(f)
        except (IndexError, OSError, ValueError):
            record = {}
        left = {(l["module"], l["row"]): l["why"] for l in record.get("left", [])}
        laid = {(n, lid, p): v for n in record.get("looks", {}) for lid, p, v in rows(record["looks"], n)}
        for name in looks:
            print("%s   mockups/%s.qml" % (name, name))
            for lid, prop, v in rows(looks, name):
                key = "%s.%s" % (lid, prop)
                if key in looks[name].get("mockupOnly", []):
                    said = "only the mockup shows it"
                elif (name, lid, prop) not in laid or laid[(name, lid, prop)] != v:
                    said = "not in the shell yet"
                else:
                    said = "not in the shell: " + left[(name, key)] if (name, key) in left else ""
                print("    %-34s %s%s" % (key, json.dumps(v, ensure_ascii=False), "    (%s)" % said if said else ""))
    elif verb == "drop":
        gone = [n for n in args if n not in looks]
        if gone:
            print("lares: nothing is kept of %s (there is: %s)" % (", ".join(gone), ", ".join(looks) or "nothing at all"), file=sys.stderr)
            return 1
        print("dropped: %s" % json.dumps({n: looks[n]["values"] for n in args}, ensure_ascii=False))
        write(path, {n: one for n, one in looks.items() if n not in args})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

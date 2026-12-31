"""notation.py -- a time and a date in the user's notation, for a tool whose words the shell shows (modules/common/locale/Notation.js is the same rule).

    style()                        { h12, lead, sep, month_first }: config/locale.jsonc's two formats, else the system's (LC_TIME)
    clock(h, m, style)             "15:05" | "3:05 pm"
    day(d, month, style[, year])   "24 Dec" | "Dec 24, 2026"          month 1..12

Names are English, whatever the locale.
"""
import locale
import os
import re

import jsonc

MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def _own():
    configFilesDir = os.environ.get("LARES_CONFIG_DIR") or os.path.join(
        os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"), "quickshell/config")
    try:
        v = jsonc.load(jsonc.resolve(os.path.join(configFilesDir, "locale.jsonc")))
    except (OSError, ValueError):
        v = None
    v = v if isinstance(v, dict) else {}
    return [v[k] if isinstance(v.get(k), str) else "" for k in ("timeFormat", "dateFormat")]


def _system():
    """The C library's, as Qt formats. LC_TIME is put back: strftime's names stay English."""
    try:
        if locale.setlocale(locale.LC_TIME, "").split(".")[0] in ("C", "POSIX"):          # nobody's choice: its month-first date is no notation
            return "HH:mm", "d MMMM"
        t, d = locale.nl_langinfo(locale.T_FMT), locale.nl_langinfo(locale.D_FMT)
    except locale.Error:
        t, d = "", ""
    finally:
        locale.setlocale(locale.LC_TIME, "C")
    half = re.search("%[rIlpP]", t)
    sep = re.search(r"%[HIkl]([^\s%\w])%M", t)
    m, n = re.search("%[-_0]?[mbBD]", d), re.search("%[-_0]?[de]", d)
    first = m and (m.group(0) == "%D" or n and m.start() < n.start())
    return ("h{}mm AP" if half else "HH{}mm").format(sep.group(1) if sep else ":"), "MMMM d" if first else "d MMMM"


def style():
    t, d = _own()
    if not (t and d):
        st, sd = _system()
        t, d = t or st, d or sd
    t, d = re.sub("'[^']*'", " ", t), re.sub("d{3,}", "", re.sub("'[^']*'", " ", d))
    hit = re.search(r"([hH]{1,2})([^\sa-zA-Z])m", t)
    return {"h12": bool(re.search("h", t, re.I) and re.search("a", t, re.I)), "lead": len(hit.group(1)) == 2 if hit else "hh" in t.lower(),
            "sep": hit.group(2) if hit else ":", "month_first": -1 < d.find("M") < d.find("d")}


def clock(h, m, st):
    shown = (h % 12 or 12) if st["h12"] else h
    return ("%02d" if st["lead"] else "%d") % shown + "%s%02d" % (st["sep"], m) + ("" if not st["h12"] else " am" if h < 12 else " pm")


def day(d, month, st, year=None):
    if st["month_first"]:
        return "%s %d" % (MONTHS[month - 1], d) + (", %d" % year if year else "")
    return "%d %s" % (d, MONTHS[month - 1]) + (" %d" % year if year else "")

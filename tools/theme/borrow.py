"""borrow.py -- what themectl takes from elsewhere: base16 / base24 colour schemes (tinted-theming's YAML) and matugen's templates.

A scheme has sixteen colours, a Lares theme ~185 in each of two modes: pairgen.py derives them, this file only says which of the sixteen is
the surface, the text, the accent ... (`mode_spec`). A scheme that has one mode gets the other made from it (`other_mode`).

A matugen template asks for Material's roles (`{{colors.primary.default.hex}}`); `roles` says which token of a theme each one is. The language is
matugen's: colour paths, its filters, `for`, `if`, `else`. What is not here (`blend`, `harmonize`, `include`, `palettes`) is an error that names
it: a half-filled file would be worse than none.
"""
import colorsys
import json
import os
import re

import pairgen as pg

BASES = ["base%02X" % i for i in range(16)]


class BorrowError(Exception):
    pass


# ============================================================================================================ schemes


def read_scheme(path):
    """{"name", "mode", "base00": "#rrggbb", ...} of a scheme file: today's (`palette:`) and the older flat one. Only `key: value` lines matter in
    either, so no YAML library is needed."""
    out = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = re.match(r"""\s*([A-Za-z0-9_]+)\s*:\s*(?:"([^"]*)"|'([^']*)'|([^#\s][^#]*?))\s*(?:#.*)?$""", line)
            if m:
                out[m[1]] = next(v for v in m.groups()[1:] if v is not None)
    bad = [b for b in BASES if not re.fullmatch(r"#?[0-9A-Fa-f]{6}", out.get(b, ""))]
    if bad:
        raise BorrowError("%s is no base16 scheme: %s %s not a colour" % (path, ", ".join(bad[:3]) + (" ..." if len(bad) > 3 else ""), "is" if len(bad) == 1 else "are"))
    c = {k: "#" + v.lstrip("#").upper() for k, v in out.items() if re.fullmatch(r"base[01][0-9A-F]", k) and re.fullmatch(r"#?[0-9A-Fa-f]{6}", v)}
    c["name"] = out.get("name") or out.get("scheme") or os.path.basename(path).rsplit(".", 1)[0]
    c["mode"] = "light" if pg.luminance(pg.hx(c["base00"])) > pg.luminance(pg.hx(c["base05"])) else "dark"
    return c


def _reads(c, ground, want):
    """C moved in lightness, its hue kept, until it has the contrast WANT on GROUND."""
    c, ground = pg.hx(c), pg.hx(ground)
    L, C, h = pg.lch(c)
    step = -0.01 if pg.luminance(ground) > 0.18 else 0.01
    while pg.contrast(c, ground) < want and 0 < L < 1:
        L += step
        c = pg.from_lch(L, C, h)
    return pg.tohex(c)


def other_mode(s):
    """The mode a scheme does not have: its greys from the other end, its colours at a lightness that reads there."""
    mode = "dark" if s["mode"] == "light" else "light"
    out = {"name": s["name"], "mode": mode}
    for i in range(8):
        out[BASES[i]] = s[BASES[7 - i]]
    L, C, h = pg.lch(pg.hx(s["base07"]))
    if mode == "light" and L < 0.94 or mode == "dark" and L > 0.30:       # a last grey that is no ground for this mode: one in the hue of the first
        L, C, h = (0.955 if mode == "light" else 0.26), *pg.lch(pg.hx(s["base00"]))[1:]
    ground = pg.from_lch(L, min(C, 0.03), h)
    text = pg.hx(out["base05"])
    out["base00"] = pg.tohex(ground)
    for i, t in ((1, 0.06), (2, 0.14), (3, 0.42), (4, 0.62)):
        out[BASES[i]] = pg.tohex(pg.mix(ground, text, t))
    for b in BASES[8:]:
        out[b] = _reads(s[b], out["base00"], 3.4 if mode == "light" else 4.0)
    return out


def _apart(cands, *others):
    """The first of CANDS that nobody takes for one of OTHERS ([(colour, distance)], CIEDE2000), else the one furthest from them."""
    def room(c):
        return min(pg.de2000(pg.hx(c), pg.hx(o)) / d for o, d in others)
    return next((c for c in cands if room(c) >= 1), max(cands, key=room))


def mode_spec(s, shipped):
    """pairgen's block for one scheme. The roles are base16's own (0B is what was added, so `ok`; 08 what was deleted, `error`; 0D a heading)."""
    mode, g = s["mode"], s["base00"]
    text = _reads(s["base05"], g, 5.5)
    muted = _reads(s["base04"], g, 4.6)
    if pg.contrast(pg.hx(muted), pg.hx(g)) > pg.contrast(pg.hx(text), pg.hx(g)):
        muted = _reads(pg.tohex(pg.mix(pg.hx(text), pg.hx(g), 0.2)), g, 4.6)
    red, orange, yellow, green, teal, blue, purple, brown = [s[b] for b in BASES[8:]]
    accent = _reads(blue, g, 2.6)
    sky, pink = pg.tohex(pg.mix(pg.hx(teal), pg.hx(blue), 0.5)), pg.tohex(pg.mix(pg.hx(purple), pg.hx(red), 0.4))
    tab = _apart([orange, yellow, red, green, purple, text], (accent, 25))
    locked = _apart([purple, teal, green, yellow, red, muted, text], (accent, 20), (tab, 20))
    bright = [s.get(b, d) for b, d in (("base12", red), ("base14", green), ("base13", yellow), ("base16", blue), ("base17", purple), ("base15", teal))]
    return {
        "surface": g, "textPrimary": text, "textMuted": muted, "textFaint": _reads(s["base03"], g, 2.4), "accent": accent, "ok": green, "warn": orange,
        "spill": yellow, "error": red, "terminalSelection": s["base02"],
        "hues": {"red": red, "orange": orange, "yellow": yellow, "green": green, "teal": teal, "sky": sky, "blue": blue, "purple": purple, "pink": pink,
                 "rose": brown, "gray": s["base03"]},
        "ansi": [g, red, green, yellow, blue, purple, teal, s["base05"], s["base03"]] + bright + [s["base07"]],
        "locked": locked, "set": {"hyprGroupTab": tab},
        "assets": {"gtkTheme": ["adw-gtk3", "Adwaita"] if mode == "light" else ["adw-gtk3-dark", "Adwaita-dark"],
                   "iconTheme": "Papirus-Light" if mode == "light" else "Papirus-Dark",
                   "vscodeTheme": "Light Modern" if mode == "light" else "Dark Modern",
                   "fastfetchLogo": min(shipped[mode], key=lambda x: pg.de2000(pg.hx(x[0]), pg.hx(accent)))[1]},
    }


def shipped_logos(themes_dir):
    """{mode: [(accent, logo)]} of the pairs Lares ships: a borrowed scheme takes the logo of the one whose accent is nearest."""
    out = {"light": [], "dark": []}
    for n in sorted(os.listdir(themes_dir)):
        if n.endswith(".json"):
            with open(themes_dir + "/" + n, encoding="utf-8") as f:
                doc = json.load(f)
            for mode in out:
                accent, logo = doc.get(mode, {}).get("accent", ""), doc.get("assets", {}).get(mode, {}).get("fastfetchLogo")
                if accent.startswith("#") and logo:
                    out[mode].append((accent, logo))
    return out


def pair(name, schemes, themes_dir):
    """-> (the theme file as an object, {btop theme's file name: its text}) for one scheme, or for a light and a dark one."""
    by = {}
    for s in schemes:
        if s["mode"] in by:
            raise BorrowError("both schemes are %s: give one of each, or one alone" % s["mode"])
        by[s["mode"]] = s
    note = "From %s (base16)." % " and ".join('"%s"' % s["name"] for s in schemes)
    for mode in pg.MODES:
        if mode not in by:
            by[mode] = other_mode(schemes[0])
            note += " The %s half was made from the other by themectl." % mode
    logos = shipped_logos(themes_dir)
    spec = {"title": schemes[0]["name"], "note": note}
    for mode in pg.MODES:
        spec[mode] = mode_spec(by[mode], logos)
        spec[mode]["assets"]["btopTheme"] = "%s-%s.theme" % (name, mode)
    doc = pg.build(name, spec)
    return doc, {"%s-%s.theme" % (name, mode): pg.btop_theme(name, mode, spec, doc[mode]) for mode in pg.MODES}


# ================================================================================================== matugen's templates

MARK = re.compile(r"\{\{\s*(?:colors|base16)\.|<\*\s*(?:for|if)\b")
PIECE = re.compile(r"<\*(.*?)\*>|\{\{(.*?)\}\}", re.S)
HEX = ("hex", "hex_stripped", "hex_alpha", "hex_alpha_stripped", "alpha_hex", "alpha_hex_stripped")
NAMED = {"red": "mdRed", "orange": "mdOrange", "yellow": "mdYellow", "green": "mdGreen", "teal": "mdTeal", "mint": "mdTeal", "sky": "llmData", "blue": "mdBlue",
         "purple": "mdPurple", "lavender": "mdPurple", "pink": "mdPink", "maroon": "llmOther"}


def is_matugen(text):
    return MARK.search(text) is not None


def roles(tok, mode):
    """({Material role: (r, g, b)}, {base16 name: (r, g, b)}) of a theme's resolved tokens TOK in MODE."""
    c = {k: tuple(x / 255 for x in v[:3]) for k, v in tok.items() if isinstance(v, (list, tuple))}
    s, text, accent = c["surface"], c["textPrimary"], c["accent"]
    second = pg.mix(accent, c["textMuted"], 0.5)
    third = c["mdPurple"] if pg.de2000(accent, c["mdPurple"]) >= 20 else c["mdTeal"]
    light, black = mode == "light", (0.0, 0.0, 0.0)
    r = {"source_color": accent, "surface_tint": accent, "background": s, "on_background": text, "surface": s, "on_surface": text, "on_surface_variant": c["textMuted"],
         "surface_variant": c["headerBox"], "surface_dim": c["headerBox"] if light else s, "surface_bright": s if light else c["buttonPlateauHover"],
         "surface_container_lowest": c["bevel"] if light else c["panelSunk"], "outline": c["textFaint"], "outline_variant": c["border"],
         "inverse_surface": text, "inverse_on_surface": s, "inverse_primary": pg.mix(accent, s, 0.4), "shadow": black, "scrim": black}
    for name, t in (("low", 0.03), ("", 0.05), ("high", 0.08), ("highest", 0.12)):
        r["surface_container" + ("_" + name if name else "")] = pg.mix(s, text, t)
    for name, col in (("primary", accent), ("secondary", second), ("tertiary", third), ("error", c["error"])):
        box = c["errorTint"] if name == "error" else pg.mix(s, col, 0.24 if light else 0.34)
        r.update({name: col, "on_" + name: max((s, text), key=lambda x: pg.contrast(x, col)), name + "_container": box, "on_%s_container" % name: text})
        if name != "error":
            r.update({name + "_fixed": box, name + "_fixed_dim": col, "on_%s_fixed" % name: text, "on_%s_fixed_variant" % name: c["textMuted"]})
    r.update({k: c[v] for k, v in NAMED.items() if v in c})
    b16 = dict(zip([b.lower() for b in BASES], [c[k] for k in ("surface", "headerBox", "terminalSelection", "textFaint", "textMuted", "textPrimary", "textPrimary", "bevel",
                                                                "mdRed", "mdOrange", "mdYellow", "mdGreen", "mdTeal", "mdBlue", "mdPurple", "llmOther")]))
    return dict(sorted(r.items())), b16


class Colour:
    def __init__(self, rgb, alpha=1.0, fmt=""):
        self.rgb, self.alpha, self.fmt = rgb, alpha, fmt

    def hsl(self):
        h, l, s = colorsys.rgb_to_hls(*self.rgb)
        return [h * 360, s * 100, l * 100]

    def at(self, hsl):
        h, s, l = hsl
        rgb = colorsys.hls_to_rgb(h % 360 / 360, max(0.0, min(100.0, l)) / 100, max(0.0, min(100.0, s)) / 100)
        return Colour(rgb, self.alpha, self.fmt)

    def text(self, fmt=None):
        fmt = fmt or self.fmt
        r, g, b = [int(pg.math.floor(v * 255 + 0.5)) for v in self.rgb]
        a, (h, s, l) = "%02X" % round(max(0.0, min(1.0, self.alpha)) * 255), self.hsl()
        alpha = "%g" % round(self.alpha, 2)
        out = {"hex": "#%02x%02x%02x" % (r, g, b), "hex_stripped": "%02x%02x%02x" % (r, g, b), "hex_alpha": "#%02X%02X%02X%s" % (r, g, b, a),
               "alpha_hex": "#%s%02X%02X%02X" % (a, r, g, b), "rgb": "rgb(%d, %d, %d)" % (r, g, b), "rgba": "rgba(%d, %d, %d, %s)" % (r, g, b, alpha),
               "hsl": "hsl(%.0f, %.0f%%, %.0f%%)" % (h, s, l), "hsla": "hsla(%.0f, %.0f%%, %.0f%%, %s)" % (h, s, l, alpha), "red": str(r), "green": str(g), "blue": str(b),
               "alpha": alpha, "hue": "%d" % h, "saturation": "%d" % s, "lightness": "%d" % l}
        out["hex_alpha_stripped"], out["alpha_hex_stripped"] = out["hex_alpha"][1:], out["alpha_hex"][1:]
        if fmt not in out:
            raise BorrowError('a colour has no "%s"' % fmt if fmt else "a colour needs a format (.hex)")
        return out[fmt]


def _filter(v, name, args):
    if name in ("replace", "lower_case"):
        s = v.text() if isinstance(v, Colour) else str(v)
        return s.replace(args[0], args[1]) if name == "replace" else s.lower()
    if name not in ("set_red", "set_green", "set_blue", "set_alpha", "set_hue", "set_saturation", "set_lightness", "lighten", "auto_lightness", "saturate", "invert",
                    "grayscale", "format"):
        raise BorrowError('the filter "%s" is not one themectl has' % name)
    if not isinstance(v, Colour):
        raise BorrowError('the filter "%s" is for a colour' % name)
    if name == "format":
        return v.text(args[0])
    if name == "invert":
        return Colour(tuple(1 - x for x in v.rgb), v.alpha, v.fmt)
    if name == "grayscale":
        return Colour(((max(v.rgb) + min(v.rgb)) / 2,) * 3, v.alpha, v.fmt)
    if name == "saturate" and args[1:] != ["hsl"]:
        raise BorrowError("saturate is there for hsl only")
    amount, hsl = float(args[0]), v.hsl()
    if name == "set_alpha":
        return Colour(v.rgb, amount, v.fmt)
    if name in ("set_red", "set_green", "set_blue"):
        rgb = list(v.rgb)
        rgb[("set_red", "set_green", "set_blue").index(name)] = max(0.0, min(255.0, amount)) / 255
        return Colour(tuple(rgb), v.alpha, v.fmt)
    if name.startswith("set_"):
        hsl[("set_hue", "set_saturation", "set_lightness").index(name)] = amount
    elif name == "saturate":
        hsl[1] += amount
    else:
        hsl[2] += -amount if name == "auto_lightness" and hsl[2] >= 50 else amount
    return v.at(hsl)


def _split(s, sep):
    """S at every SEP that is not inside quotes."""
    return [x.strip() for x in re.findall(r"""((?:"[^"]*"|'[^']*'|[^%s"'])*)(?:%s|$)""" % (re.escape(sep), re.escape(sep)), s)][:-1] or [s.strip()]


def _expr(src, scope):
    path, *filters = _split(src, "|")
    v = scope
    for part in re.split(r"\s*\.\s*", path):
        if isinstance(v, Colour) and not v.fmt:
            v = Colour(v.rgb, v.alpha, part)
            v.text()                                       # says so when it is no format
        elif isinstance(v, dict) and part in v:
            v = v[part]
        else:
            raise BorrowError('"%s" is not known' % path)
    for f in filters:
        name, _, rest = f.partition(":")
        args = [a[1:-1] if a[:1] in "\"'" and a[-1:] == a[:1] and len(a) > 1 else a for a in (_split(rest, ",") if rest.strip() else [])]
        try:
            v = _filter(v, name.strip(), args)
        except (IndexError, ValueError):
            raise BorrowError('"%s": the filter cannot use %s' % (path, args or "nothing"))
    return v


def render(text, tokens, mode, extra=None):
    """TEXT filled in for MODE. TOKENS: {"light": resolved tokens, "dark": ...}."""
    by = {m: roles(tokens[m], m) for m in pg.MODES}

    def col(which, k):
        return dict({m: Colour(by[m][which][k]) for m in pg.MODES}, default=Colour(by[mode][which][k]))
    scope = {"colors": {k: col(0, k) for k in by[mode][0]}, "base16": {k: col(1, k) for k in by[mode][1]}, "mode": mode, "is_dark_mode": mode == "dark", "image": ""}
    scope.update(extra or {})
    pieces, at = [], 0                                     # ("text" | "block" | "value", what, line)
    for m in PIECE.finditer(text):
        pieces += [("text", text[at:m.start()], 0), ("block", m[1].strip(), text.count("\n", 0, m.start()) + 1) if m[1] is not None else ("value", m[2].strip(), text.count("\n", 0, m.start()) + 1)]
        at = m.end()
    pieces.append(("text", text[at:], 0))

    def until(i, words):
        """The index of the piece that closes the block open at I, one of WORDS, blocks inside it skipped."""
        depth = 0
        for j in range(i, len(pieces)):
            if pieces[j][0] == "block":
                w = pieces[j][1].split()[0] if pieces[j][1] else ""
                if depth == 0 and w in words:
                    return j
                depth += 1 if w in ("for", "if") else -1 if w in ("endfor", "endif") else 0
        raise BorrowError("line %d: this block has no %s" % (pieces[i - 1][2], words[-1]))

    def run(i, end, scope):
        out = []
        while i < end:
            kind, what, line = pieces[i]
            i += 1
            try:
                if kind == "text":
                    out.append(what)
                elif kind == "value":
                    v = _expr(what, scope)
                    if isinstance(v, dict):
                        raise BorrowError('"%s" is no value' % what)
                    out.append(v.text() if isinstance(v, Colour) else str(v).lower() if isinstance(v, bool) else str(v))
                elif re.match(r"for\s", what):
                    m = re.fullmatch(r"for\s+(\w+)\s*,\s*(\w+)\s+in\s+([\w.]+)", what)
                    over = _expr(m[3], scope) if m else None
                    if not isinstance(over, dict):
                        raise BorrowError('"%s": only `for name, value in colors` (or base16) is there' % what)
                    stop = until(i, ("endfor",))
                    for n, (k, v) in enumerate(over.items()):
                        out.append(run(i, stop, dict(scope, **{m[1]: k, m[2]: v, "loop": {"index": n, "first": n == 0, "last": n == len(over) - 1}})))
                    i = stop + 1
                elif re.match(r"if\s", what):
                    m = re.fullmatch(r"if\s+(!|not\s)?\s*\{\{(.*?)\}\}", what)
                    yes = _expr(m[2].strip(), scope) if m else None
                    if not isinstance(yes, bool):
                        raise BorrowError('"%s": only a plain yes or no can be asked' % what)
                    mid = until(i, ("else", "endif"))
                    stop = mid if pieces[mid][1] == "endif" else until(mid + 1, ("endif",))
                    out.append(run(i, mid, scope) if yes != bool(m[1]) else run(mid + 1, stop, scope) if mid != stop else "")
                    i = stop + 1
                else:
                    raise BorrowError('"<* %s *>" is not known' % what)
            except BorrowError as e:
                raise BorrowError(str(e) if str(e).startswith("line ") else "line %d: %s" % (line, e))
        return "".join(out)
    return run(0, len(pieces), scope)

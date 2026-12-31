.pragma library

// =============================================================================
// TerminalScreen.js -- the page a full-screen program draws in the update's terminal: an editor on a PKGBUILD, a pager on a diff.
//
// Everything else the run prints is lines, and TerminalBackend keeps those. Such a program says when it takes the whole terminal (the
// alternate screen, ESC[?1049h) and when it leaves; in between it addresses CELLS, so a page of cells is kept here: what TERM
// xterm-256color promises (update-run.sh sets it) less the mouse, the bell, tab stops of its own and every query (no answer is typed
// into the run: it could land in the question after the program).
//
//   create(cols, rows)        a blank page
//   feed(s, text, sgr)        -> what came after the program left the page ("" while it stays); s.left says it did.
//                             sgr(pen, params) applies a colour sequence to a pen: the caller's, one copy of the colours
//   resize(s, cols, rows)     the program is told by the terminal and draws again
//   segments(s, y)            -> [{ text, fg, bg, bold, ... }], the row as TerminalBackend draws its lines
//   s.x, s.y, s.cursor        the cursor and whether it shows; s.dirty[y] rows to draw again
//   s.appKeys, s.paste        how the program wants its arrows (ESC O A) and pasted text (between ESC[200~ and ESC[201~)
//
// PURE, no Qt: tools/dev/update_terminal_cases.js feeds it what nano, less and nvim print and compares the page with nvim's terminal.
// =============================================================================

var PLAIN = { fg: null, bg: null, bold: false, dim: false, italic: false, underline: false, reverse: false };

function create(cols, rows) {
    var s = { cols: cols, rows: rows, lines: [], dirty: [], x: 0, y: 0, wrap: false, top: 0, bottom: rows - 1, pen: PLAIN,
              saved: null, cursor: true, appKeys: false, paste: false, autowrap: true, insert: false,
              graphics: [false, false], shift: 0, last: "", hold: "", left: false };
    for (var i = 0; i < rows; i++) s.lines.push(_blank(s));
    _touch(s, 0, rows - 1);
    return s;
}

function resize(s, cols, rows) {
    for (var y = 0; y < s.lines.length; y++) {
        var l = s.lines[y];
        l.c.length = Math.min(l.c.length, cols);
        l.p.length = l.c.length;
        while (l.c.length < cols) { l.c.push(" "); l.p.push(PLAIN); }
    }
    s.cols = cols;
    s.rows = rows;
    s.lines.length = Math.min(s.lines.length, rows);
    while (s.lines.length < rows) s.lines.push(_blank(s));
    s.top = 0;
    s.bottom = rows - 1;
    s.dirty = [];
    _touch(s, 0, rows - 1);
    _go(s, s.x, s.y);
}

function segments(s, y) {
    var l = s.lines[y], n = l.c.length, out = [], at = 0;
    while (n > 0 && l.c[n - 1] === " " && !l.p[n - 1].bg && !l.p[n - 1].reverse && !l.p[n - 1].underline) n--;
    for (var x = 1; x <= n; x++)
        if (x === n || l.p[x] !== l.p[at]) {
            out.push(Object.assign({}, l.p[at], { text: l.c.slice(at, x).join("") }));
            at = x;
        }
    return out;
}

// ---- the page -------------------------------------------------------------------------------------------------------------
function _blank(s) {
    var p = s.pen && s.pen.bg ? Object.assign({}, PLAIN, { bg: s.pen.bg }) : PLAIN, c = [], q = [];
    for (var i = 0; i < s.cols; i++) { c.push(" "); q.push(p); }
    return { c: c, p: q };
}
function _touch(s, a, b) {
    for (var y = a; y <= b; y++) s.dirty[y] = true;
}
function _go(s, x, y) {
    s.x = Math.max(0, Math.min(s.cols - 1, x));
    s.y = Math.max(0, Math.min(s.rows - 1, y));
    s.wrap = false;
}
function _erase(s, y, from, to) {
    var b = _blank(s), l = s.lines[y];
    for (var x = Math.max(0, from); x <= Math.min(s.cols - 1, to); x++) { l.c[x] = " "; l.p[x] = b.p[x]; }
    s.dirty[y] = true;
}
// Rows [top..bottom] move by n: up (n > 0: the first ones go) or down.
function _scroll(s, top, bottom, n) {
    for (var i = Math.min(Math.abs(n), bottom - top + 1); i > 0; i--) {
        s.lines.splice(n > 0 ? top : bottom, 1);
        s.lines.splice(n > 0 ? bottom : top, 0, _blank(s));
    }
    _touch(s, top, bottom);
}
// Cells from x on the cursor's row move by n: right (n > 0) or left.
function _shift(s, n) {
    var l = s.lines[s.y], b = _blank(s);
    for (var i = Math.min(Math.abs(n), s.cols - s.x); i > 0; i--) {
        l.c.splice(n > 0 ? s.cols - 1 : s.x, 1);
        l.p.splice(n > 0 ? s.cols - 1 : s.x, 1);
        l.c.splice(n > 0 ? s.x : s.cols - 1, 0, " ");
        l.p.splice(n > 0 ? s.x : s.cols - 1, 0, b.p[0]);
    }
    s.dirty[s.y] = true;
}
function _down(s) {
    s.wrap = false;
    if (s.y === s.bottom) _scroll(s, s.top, s.bottom, 1);
    else if (s.y < s.rows - 1) s.y++;
}
function _up(s) {
    s.wrap = false;
    if (s.y === s.top) _scroll(s, s.top, s.bottom, -1);
    else if (s.y > 0) s.y--;
}

// ---- characters -----------------------------------------------------------------------------------------------------------
var BOX = { j: "┘", k: "┐", l: "┌", m: "└", n: "┼", q: "─", t: "├", u: "┤", v: "┴", w: "┬", x: "│", a: "▒", "`": "◆", "~": "·",
            f: "°", g: "±", o: "⎺", s: "⎽", y: "≤", z: "≥", "{": "π", "|": "≠", "}": "£" };

function _width(cp) {
    if ((cp >= 0x300 && cp <= 0x36f) || (cp >= 0x200b && cp <= 0x200f) || (cp >= 0xfe00 && cp <= 0xfe0f)) return 0;
    return (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7a3)
        || (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe30 && cp <= 0xfe6f) || (cp >= 0xff00 && cp <= 0xff60)
        || (cp >= 0xffe0 && cp <= 0xffe6) || (cp >= 0x1f300 && cp <= 0x1faff) || (cp >= 0x20000 && cp <= 0x3fffd) ? 2 : 1;
}
function _put(s, ch) {
    if (s.graphics[s.shift] && BOX[ch]) ch = BOX[ch];
    var w = _width(ch.codePointAt(0));
    if (w === 0) {
        var px = s.wrap ? s.x : s.x - 1;
        if (px >= 0) { s.lines[s.y].c[px] += ch; s.dirty[s.y] = true; }
        return;
    }
    if (s.autowrap && (s.wrap || s.x + w > s.cols)) { _down(s); s.x = 0; }
    if (s.insert) _shift(s, w);
    var l = s.lines[s.y];
    l.c[s.x] = ch;
    l.p[s.x] = s.pen;
    if (w === 2 && s.x + 1 < s.cols) { l.c[s.x + 1] = ""; l.p[s.x + 1] = s.pen; }
    s.dirty[s.y] = true;
    s.last = ch;
    s.wrap = s.x + w >= s.cols;
    s.x = Math.min(s.cols - 1, s.x + w);
}

// ---- the stream -----------------------------------------------------------------------------------------------------------
function feed(s, text, sgr) {
    text = s.hold + text;
    s.hold = "";
    var i = 0, n = text.length;
    while (i < n) {
        var ch = text.charAt(i), code = text.charCodeAt(i);
        if (code === 0x1b) {
            var len = _escape(s, text, i, sgr);
            if (len === 0) { s.hold = text.substring(i); return ""; }       // cut by the end of the chunk: the rest comes
            i += len;
            if (s.left) return text.substring(i);
            continue;
        }
        if (code >= 0xd800 && code <= 0xdbff) {
            if (i + 1 >= n) { s.hold = ch; return ""; }
            ch += text.charAt(++i);
        }
        i++;
        if (code >= 0x20 && code !== 0x7f) _put(s, ch);
        else if (code === 0x0d) _go(s, 0, s.y);
        else if (code >= 0x0a && code <= 0x0c) _down(s);
        else if (code === 0x08) _go(s, s.x - 1, s.y);
        else if (code === 0x09) _go(s, (Math.floor(s.x / 8) + 1) * 8, s.y);
        else if (code === 0x0e) s.shift = 1;
        else if (code === 0x0f) s.shift = 0;
    }
    return "";
}

// One escape sequence at `i`: its length, 0 when it is not all there yet.
function _escape(s, t, i, sgr) {
    var k = t.charAt(i + 1);
    if (k === "") return 0;
    if (k === "[") {
        for (var j = i + 2; j < t.length; j++) {
            var c = t.charCodeAt(j);
            if (c >= 0x40 && c <= 0x7e) { _csi(s, t.substring(i + 2, j), t.charAt(j), sgr); return j + 1 - i; }
        }
        return 0;
    }
    if (k === "]" || k === "P" || k === "X" || k === "^" || k === "_") {     // a string: a title, a query. Not shown, not answered
        var end = /\x07|\x1b\\/g;
        end.lastIndex = i + 2;
        var m = end.exec(t);
        return m ? m.index + m[0].length - i : 0;
    }
    if (k === "(" || k === ")") {
        if (i + 2 >= t.length) return 0;
        s.graphics[k === "(" ? 0 : 1] = t.charAt(i + 2) === "0";
        return 3;
    }
    if (k === "*" || k === "+" || k === "#" || k === " ") return i + 2 >= t.length ? 0 : 3;
    if (k === "7") s.saved = { x: s.x, y: s.y, pen: s.pen };
    else if (k === "8") _restore(s);
    else if (k === "D") _down(s);
    else if (k === "E") { _down(s); s.x = 0; }
    else if (k === "M") _up(s);
    return 2;
}
function _restore(s) {
    var v = s.saved || { x: 0, y: 0, pen: PLAIN };
    s.pen = v.pen;
    _go(s, v.x, v.y);
}

function _csi(s, params, f, sgr) {
    var mark = params.charAt(0);
    if (mark === "?" && (f === "h" || f === "l")) {
        params.substring(1).split(";").forEach(function (p) { _mode(s, p, f === "h"); });
        return;
    }
    if (/[^0-9;:]/.test(params)) return;                                    // a private one, or a query
    if (f === "m") {
        s.pen = Object.assign({}, s.pen);
        sgr(s.pen, params);
        return;
    }
    var a = params.split(";").map(function (p) { return parseInt(p) || 0; });
    var n = Math.max(1, a[0]), y;
    switch (f) {
    case "A": _go(s, s.x, Math.max(s.y >= s.top ? s.top : 0, s.y - n)); break;
    case "B": case "e": _go(s, s.x, Math.min(s.y <= s.bottom ? s.bottom : s.rows - 1, s.y + n)); break;
    case "C": case "a": _go(s, s.x + n, s.y); break;
    case "D": _go(s, s.x - n, s.y); break;
    case "E": _go(s, 0, s.y + n); break;
    case "F": _go(s, 0, s.y - n); break;
    case "G": case "`": _go(s, n - 1, s.y); break;
    case "H": case "f": _go(s, Math.max(1, a[1] || 1) - 1, n - 1); break;
    case "d": _go(s, s.x, n - 1); break;
    case "I": _go(s, (Math.floor(s.x / 8) + n) * 8, s.y); break;
    case "Z": _go(s, (Math.ceil(s.x / 8) - n) * 8, s.y); break;
    case "J":
        if (a[0] === 0) _erase(s, s.y, s.x, s.cols - 1);
        if (a[0] === 1) _erase(s, s.y, 0, s.x);
        for (y = 0; y < s.rows; y++)
            if (a[0] >= 2 || (a[0] === 0 && y > s.y) || (a[0] === 1 && y < s.y)) _erase(s, y, 0, s.cols - 1);
        break;
    case "K": _erase(s, s.y, a[0] === 0 ? s.x : 0, a[0] === 1 ? s.x : s.cols - 1); break;
    case "X": _erase(s, s.y, s.x, s.x + n - 1); break;
    case "@": _shift(s, n); break;
    case "P": _shift(s, -n); break;
    case "L": case "M":
        if (s.y >= s.top && s.y <= s.bottom) { _scroll(s, s.y, s.bottom, f === "M" ? n : -n); _go(s, 0, s.y); }
        break;
    case "S": _scroll(s, s.top, s.bottom, n); break;
    case "T": _scroll(s, s.top, s.bottom, -n); break;
    case "b": for (y = 0; y < Math.min(n, s.cols * s.rows) && s.last !== ""; y++) _put(s, s.last); break;
    case "r":
        s.top = n - 1;
        s.bottom = Math.min(s.rows, a[1] || s.rows) - 1;
        if (s.top >= s.bottom) { s.top = 0; s.bottom = s.rows - 1; }
        _go(s, 0, 0);
        break;
    case "s": s.saved = { x: s.x, y: s.y, pen: s.pen }; break;
    case "u": _restore(s); break;
    case "h": case "l": if (a.indexOf(4) >= 0) s.insert = f === "h"; break;
    }
}

function _mode(s, p, on) {
    switch (p) {
    case "1": s.appKeys = on; break;
    case "7": s.autowrap = on; break;
    case "25": s.cursor = on; break;
    case "2004": s.paste = on; break;
    case "47": case "1047": case "1049": if (!on) s.left = true; break;
    }
}

.pragma library

// =============================================================================
// Linkify.js -- bare web addresses of a notification body made links.
//
//   linkify(styled) -> styled
//
// Takes what NotifyMarkup.sanitize returns (StyledText: b, i, u, a href, <br>; a text run holds only &amp; &lt; &gt; and the space
// entities, never a raw "<" or ">") and wraps every bare http(s):// address and every www. host in <a href>. KDE Connect forwards a
// phone's notification as plain text, so its "https://..." arrived as words.
//
//   * Text inside an <a>...</a> is left alone (no link in a link); tags are never touched.
//   * The address ends at a space (raw, or one of the space entities), at &lt; / &gt; and at a double quote; ". , ; : ! ? ' "" and a
//     closing ")" or "]" with no opening one inside the address are punctuation of the sentence, not of the address; balanced
//     parentheses stay (a Wikipedia title). They go back as text after the link.
//   * A www. address gets https:// in its href; the words shown are the ones written.
//   * It must look like an address: "e.g.", "file.txt", "www." alone and "http://" alone stay words.
//
// Pure: no Qt, loadable under node (tools/dev/notif_linkify_cases.js).
// =============================================================================

var _CAND = /(?:https?:\/\/|www\.)(?:&amp;|[^\s&<>"])+/gi;
var _LEAD = /[A-Za-z0-9@\/.\-_]/;

function _raw(s) {
    return s.replace(/&amp;/g, "&");
}
function _esc(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}
function _count(s, c) {
    var n = 0;
    for (var i = 0; i < s.length; i++)
        if (s.charAt(i) === c)
            n++;
    return n;
}

// The address of a raw candidate, with what trails it: { url, rest } or null.
function _trim(u) {
    var rest = "";
    for (;;) {
        var c = u.charAt(u.length - 1);
        var cut = false;
        if (".,;:!?'\"".indexOf(c) >= 0 && c !== "")
            cut = true;
        else if (c === ")" && _count(u, ")") > _count(u, "("))
            cut = true;
        else if (c === "]" && _count(u, "]") > _count(u, "["))
            cut = true;
        if (!cut)
            break;
        rest = c + rest;
        u = u.substring(0, u.length - 1);
    }
    var scheme = /^https?:\/\//i.exec(u);
    if (scheme) {
        if (u.length === scheme[0].length)
            return null;
    } else if (!/^www\.[A-Za-z0-9\-]+\.[A-Za-z0-9]/i.test(u)) {
        return null;
    }
    return { url: u, rest: rest };
}

function _href(u) {
    var h = /^www\./i.test(u) ? "https://" + u : u;
    return h.replace(/["'<>`\s]/g, function (c) {
        return c === "'" ? "%27" : encodeURIComponent(c);
    });
}

function _run(text) {
    var out = "", at = 0, m;
    _CAND.lastIndex = 0;
    while ((m = _CAND.exec(text)) !== null) {
        if (m.index > 0 && /^www\./i.test(m[0]) && _LEAD.test(text.charAt(m.index - 1)))
            continue;
        if (m.index > 0 && /^https?:/i.test(m[0]) && /[A-Za-z0-9]/.test(text.charAt(m.index - 1)))
            continue;
        var t = _trim(_raw(m[0]));
        if (!t)
            continue;
        out += text.substring(at, m.index) + "<a href=\"" + _href(t.url) + "\">" + _esc(t.url) + "</a>" + _esc(t.rest);
        at = m.index + m[0].length;
    }
    return out + text.substring(at);
}

function linkify(styled) {
    if (styled === undefined || styled === null || styled === "")
        return "";
    var parts = String(styled).split(/(<[^>]*>)/);
    var out = "", inLink = false;
    for (var i = 0; i < parts.length; i++) {
        var p = parts[i];
        if (p.charAt(0) === "<" && p.charAt(p.length - 1) === ">") {
            var l = p.toLowerCase();
            if (l.indexOf("<a ") === 0 || l === "<a>")
                inLink = true;
            else if (l === "</a>")
                inLink = false;
            out += p;
        } else {
            out += inLink ? p : _run(p);
        }
    }
    return out;
}

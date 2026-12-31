.pragma library

// =============================================================================
// Notation.js -- a time and a date in the user's notation. Pure: no Qt, loadable under node.
//
// Texts are written as the shell always wrote them, "ddd d MMM yyyy, HH:mm", and come out in the STYLE that is handed in:
//
//   text(at, pattern, style)     at: ms or a Date     "Thu 24 Dec 2026, 15:05" | "Thu Dec 24, 2026, 3:05 pm"
//        reads dddd ddd, "d MMMM" / "d MMM" (+ " yyyy" / " yy"), MMMM MMM yyyy, dd/MM, HH:mm HH:mm:ss; anything else stands as it is
//   clock(h, m, style[, s])      "15:05" | "3:05 pm"
//   figures(h, m, style)         the same without am / pm: a clock that is looked at now
//   hour(h, style)               an axis: "15" | "3pm"
//   day(d, month0, style[, year])  "24 Dec" | "Dec 24, 2026"
//
// STYLE: { h12, lead, sep, monthFirst }, read from two Qt formats by fromFormats(time, date); none = 24 hours, the day first.
// QML takes it from the singleton (Notation.style, Notation.text(at, pattern)); a library file gets it as an argument.
//
// Names are English, whatever the locale: the shell's wording is English everywhere.
// =============================================================================

var DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
var DAYS_LONG = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
var MONTHS_LONG = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

var DEFAULT = { h12: false, lead: true, sep: ":", monthFirst: false };

function _two(n) {
    return (n < 10 ? "0" : "") + n;
}

// "h:mm Ap" and "dddd, MMMM d, yyyy" -> the style. Qt's own rule for the hours: 1-12 only where the format has an AM / PM.
function fromFormats(time, date) {
    var bare = function (f) { return String(f || "").replace(/'[^']*'/g, " "); };
    var t = bare(time), d = bare(date).replace(/d{3,}/g, "");
    var hit = /([hH]{1,2})([^\sa-zA-Z])m/.exec(t);
    var month = d.indexOf("M"), day = d.indexOf("d");
    return {
        h12: /h/i.test(t) && /a/i.test(t),
        lead: hit ? hit[1].length === 2 : !/(^|[^hH])[hH]([^hH]|$)/.test(t),
        sep: hit ? hit[2] : ":",
        monthFirst: month >= 0 && day >= 0 && month < day
    };
}

function figures(h, m, style) {
    var s = style || DEFAULT;
    var shown = s.h12 ? (h % 12 === 0 ? 12 : h % 12) : h;
    return (s.lead ? _two(shown) : shown) + s.sep + _two(m);
}

function clock(h, m, style, sec) {
    var s = style || DEFAULT;
    return figures(h, m, s) + (sec === undefined ? "" : s.sep + _two(sec)) + (s.h12 ? (h < 12 ? " am" : " pm") : "");
}

function hour(h, style) {
    return style && style.h12 ? (h % 12 === 0 ? 12 : h % 12) + (h < 12 ? "am" : "pm") : _two(h);
}

function _day(d, name, style, year) {
    var y = year === undefined ? "" : year;
    return style && style.monthFirst ? name + " " + d + (y === "" ? "" : ", " + y) : d + " " + name + (y === "" ? "" : " " + y);
}

function day(d, month, style, year) {
    return _day(d, MONTHS[month], style, year);
}

function text(at, pattern, style) {
    var t = typeof at === "number" ? new Date(at) : at;
    if (!t || isNaN(t.getTime()))
        return "";
    var s = style || DEFAULT, d = t.getDate(), mo = t.getMonth(), y = t.getFullYear();
    return pattern.replace(/d (MMMM|MMM)( yyyy| yy)?|dddd|ddd|MMMM|MMM|yyyy|dd\/MM|HH:mm:ss|HH:mm/g, function (tok, month, year) {
        if (month)
            return _day(d, (month === "MMMM" ? MONTHS_LONG : MONTHS)[mo], s, year === " yyyy" ? y : year === " yy" ? _two(y % 100) : undefined);
        switch (tok) {
        case "dddd": return DAYS_LONG[t.getDay()];
        case "ddd": return DAYS[t.getDay()];
        case "MMMM": return MONTHS_LONG[mo];
        case "MMM": return MONTHS[mo];
        case "yyyy": return String(y);
        case "dd/MM": return s.monthFirst ? _two(mo + 1) + "/" + _two(d) : _two(d) + "/" + _two(mo + 1);
        case "HH:mm:ss": return clock(t.getHours(), t.getMinutes(), s, t.getSeconds());
        default: return clock(t.getHours(), t.getMinutes(), s);
        }
    });
}

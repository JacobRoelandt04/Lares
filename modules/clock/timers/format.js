.pragma library

// =============================================================================
// format.js -- the timers' figures as text.
// Shapes, not values, decide a figure's width (DigitCells): "25:00" and
// "1:05:00" are two shapes; nothing else changes a width.
// =============================================================================

function _two(n) {
    return (n < 10 ? "0" : "") + n;
}

// A countdown: seconds rounded UP (a timer shows 0:01 until it is done),
// "m:ss" under an hour, "h:mm:ss" from one.
function countdown(ms) {
    const s = Math.max(0, Math.ceil(ms / 1000));
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    return h > 0 ? h + ":" + _two(m) + ":" + _two(sec) : _two(m) + ":" + _two(sec);
}

// A stopwatch: hundredths under an hour ("mm:ss.cc"), "h:mm:ss" from one.
function stopwatch(ms) {
    const t = Math.max(0, Math.floor(ms / 10));
    const s = Math.floor(t / 100), hundredth = t % 100;
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    return h > 0 ? h + ":" + _two(m) + ":" + _two(sec) : _two(m) + ":" + _two(sec) + "." + _two(hundredth);
}

// A lap: in the stopwatch's own form.
function lap(ms) {
    return stopwatch(ms);
}

// Whole-second elapsed lap time for the calm stopwatch caption ("00:12" or "1:02:15").
function lapSec(ms) {
    const s = Math.max(0, Math.floor(ms / 1000));
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    return h > 0 ? h + ":" + _two(m) + ":" + _two(sec) : _two(m) + ":" + _two(sec);
}

// "in 2 d 4 h", "in 8 h 12 min", "in 5 min", "in under a minute".
function until(ms) {
    const m = Math.max(0, Math.ceil(ms / 60000));
    if (m < 1)
        return "in under a minute";
    if (m >= 1440) {
        const d = Math.floor(m / 1440), hh = Math.floor((m % 1440) / 60);
        return "in " + d + " d" + (hh > 0 ? " " + hh + " h" : "");
    }
    const h = Math.floor(m / 60), r = m % 60;
    return "in " + (h > 0 ? h + " h" + (r > 0 ? " " + r + " min" : "") : r + " min");
}

// Human duration for notifications: "30 s", "1 min 30 s", "5 min", "1 h 30 min".
function duration(ms) {
    const s = Math.max(0, Math.round(ms / 1000));
    if (s < 60)
        return s + " s";
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    if (h > 0)
        return h + " h" + (m > 0 ? " " + m + " min" : "");
    return sec === 0 ? m + " min" : m + " min " + sec + " s";
}

// A preset's label: "45 s", "5 min", "1:30" (a minute and a half), "1 h",
// "1 h 30".
function preset(ms) {
    const s = Math.round(ms / 1000);
    if (s < 60)
        return s + " s";
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    if (h > 0)
        return h + " h" + (m > 0 ? " " + _two(m) : "");
    return sec === 0 ? m + " min" : m + ":" + _two(sec);
}

function minutes(ms) {
    return Math.round(ms / 60000) + " min";
}

// Parse a user-typed alarm time into { hour: 0..23, minute: 0..59 } or null.
// Accepts "7", "0730", "730", "7:30", "18.45", "7 30", "7pm", "7:30 pm", "12am".
function parseAlarm(raw) {
    if (!raw)
        return null;
    let s = String(raw).trim().toLowerCase();
    if (s.length === 0)
        return null;
    let mer = "";
    const mm = s.match(/\s*(am|pm|a|p)$/);
    if (mm) {
        mer = mm[1].charAt(0);
        s = s.slice(0, s.length - mm[0].length).trim();
    }
    let h = -1, m = 0;
    const sep = s.match(/^(\d{1,2})[:.\s](\d{1,2})$/);
    if (sep) {
        h = parseInt(sep[1], 10);
        m = parseInt(sep[2], 10);
    } else if (/^\d{1,4}$/.test(s)) {
        if (s.length <= 2) {
            h = parseInt(s, 10);
            m = 0;
        } else {
            h = parseInt(s.slice(0, s.length - 2), 10);
            m = parseInt(s.slice(s.length - 2), 10);
        }
    } else {
        return null;
    }
    if (isNaN(h) || isNaN(m) || m < 0 || m >= 60)
        return null;
    if (mer === "a" || mer === "p") {
        if (h < 1 || h > 12)
            return null;
        if (mer === "a")
            h = h === 12 ? 0 : h;
        else
            h = h === 12 ? 12 : h + 12;
    } else if (h < 0 || h > 23) {
        return null;
    }
    return { hour: h, minute: m };
}

// Parse a user-typed countdown duration into ms (0..maxMs) or -1 if invalid.
// Accepts "5" (minutes), "45s", "1m30s", "1h 30m", "1h30", "2.5m", "1:30", "1:05:30".
function parseCountdown(raw, maxMs) {
    if (!raw)
        return -1;
    const s = String(raw).trim().toLowerCase();
    if (s.length === 0)
        return -1;
    const cap = maxMs > 0 ? maxMs : 12 * 3600000;
    // Colon form: mm:ss or h:mm:ss
    if (s.indexOf(":") >= 0) {
        const parts = s.split(":");
        if (parts.length !== 2 && parts.length !== 3)
            return -1;
        const nums = parts.map(p => /^\d+$/.test(p.trim()) ? parseInt(p.trim(), 10) : NaN);
        if (nums.some(n => isNaN(n) || n < 0))
            return -1;
        const sec = parts.length === 2
            ? nums[0] * 60 + nums[1]
            : nums[0] * 3600 + nums[1] * 60 + nums[2];
        const ms = sec * 1000;
        return ms <= cap ? ms : -1;
    }
    // Plain number -> whole/decimal minutes
    if (/^\d+(\.\d+)?$/.test(s)) {
        const ms = Math.round(parseFloat(s) * 60000);
        return ms >= 0 && ms <= cap ? ms : -1;
    }
    // Unit tokens: e.g. "1h 30m 15s", "1h30", "90s", "2.5m"
    const re = /(\d+(?:\.\d+)?)\s*(h|hr|hrs|m|min|mins|s|sec|secs)?/g;
    let totalMs = 0, consumed = "", lastUnit = "", match;
    while ((match = re.exec(s)) !== null) {
        const val = parseFloat(match[1]);
        let u = match[2] || "";
        if (!u) {
            if (lastUnit === "h") u = "m";
            else if (lastUnit === "m") u = "s";
            else return -1;
        }
        const c = u.charAt(0);
        lastUnit = c;
        totalMs += val * (c === "h" ? 3600000 : c === "m" ? 60000 : 1000);
        consumed += match[0];
    }
    if (consumed.replace(/\s+/g, "") !== s.replace(/\s+/g, ""))
        return -1;
    const rounded = Math.round(totalMs / 1000) * 1000;
    return rounded >= 0 && rounded <= cap ? rounded : -1;
}

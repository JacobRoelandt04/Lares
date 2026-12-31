.pragma library

// =============================================================================
// pomo_history.js -- pure daily/weekly/historical Pomodoro performance tracking.
//
// Tracks completed focus sessions and break-adherence accuracy (with forgiving
// tolerances so slightly overshooting or returning a few seconds early still
// reads as 100% accurate). No Qt dependencies; runs identically in QV4 and Node.
//
// Persisted shape (pomo-history.json):
//   {
//     version: 1,
//     days: {
//       "YYYY-MM-DD": {
//         sessions: int,
//         focusMs: real,
//         breaks: [{
//           at, kind: "short"|"long", plannedMs, actualMs, score,
//           excused: bool, reason: ""|"ended"|"away"|"paused"|"manual"
//         }]
//       }
//     },
//     pendingBreak: null | {
//       focusEndedAt, date, kind, plannedMs, breakEndedAt, recordedIdx,
//       awayAfterDueMs, awaySince
//     }
//   }
// =============================================================================

var MAX_DAYS = 400;
var VALID_REASONS = { "": true, ended: true, away: true, paused: true, manual: true };

function _p2(n) {
    return (n < 10 ? "0" : "") + n;
}

function dateKey(ms) {
    var d = new Date(ms);
    return d.getFullYear() + "-" + _p2(d.getMonth() + 1) + "-" + _p2(d.getDate());
}

function dateKeyOfYMD(y, m, d) {
    var dt = new Date(y, m, d);
    return dt.getFullYear() + "-" + _p2(dt.getMonth() + 1) + "-" + _p2(dt.getDate());
}

function parseDateKey(str) {
    if (!str || str.length < 10)
        return null;
    var p = str.split("-");
    if (p.length !== 3)
        return null;
    return new Date(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10));
}

function empty() {
    return { version: 1, days: {}, pendingBreak: null };
}

function _normBreak(b) {
    var excused = !!b.excused;
    var reason = excused && VALID_REASONS[b.reason] ? b.reason : (excused ? "manual" : "");
    return {
        at: b.at,
        kind: b.kind,
        plannedMs: b.plannedMs,
        actualMs: b.actualMs,
        score: b.score,
        excused: excused,
        reason: reason
    };
}

function _cloneDay(day) {
    if (!day)
        return { sessions: 0, focusMs: 0, breaks: [] };
    return {
        sessions: day.sessions || 0,
        focusMs: day.focusMs || 0,
        breaks: (day.breaks || []).map(_normBreak)
    };
}

function _clone(hist) {
    var src = hist && hist.days ? hist : empty();
    var days = {};
    for (var k in src.days)
        days[k] = _cloneDay(src.days[k]);
    var pb = src.pendingBreak ? Object.assign({ awayAfterDueMs: 0, awaySince: 0 }, src.pendingBreak) : null;
    return { version: 1, days: days, pendingBreak: pb };
}

function _prune(days) {
    var keys = Object.keys(days).sort();
    while (keys.length > MAX_DAYS) {
        delete days[keys.shift()];
    }
}

// ---- Break adherence scoring -----------------------------------------------
// Grace tolerances where accuracy stays 100%:
//   overshoot  : max(60 s, 20% of planned)  -> 5 min allows +1m (to 6m); 30 min allows +6m (to 36m)
//   undershoot : max(30 s, 10% of planned)  -> 5 min allows -30s (to 4m 30s); 30 min allows -3m (to 27m)
// Beyond grace, accuracy decays linearly to 0 over one planned break length
// (or over planned - graceUnder on the short side, so skipping at 0s scores 0).
function graceOverMs(plannedMs) {
    return Math.max(60000, Math.round(plannedMs * 0.20));
}

function graceUnderMs(plannedMs) {
    return Math.min(plannedMs * 0.5, Math.max(30000, Math.round(plannedMs * 0.10)));
}

// Tighter work-block boundary: returning after more than 2x planned (minimum
// 20 min for short breaks, 60 min for a 30 min long break) begins a fresh work
// block rather than penalizing the previous break as an overshoot.
function maxBreakWindowMs(plannedMs) {
    return Math.max(plannedMs * 2, 20 * 60000);
}

function breakScore(plannedMs, actualMs) {
    if (!(plannedMs > 0) || !isFinite(actualMs) || actualMs < 0)
        return 1;
    var over = graceOverMs(plannedMs);
    var under = graceUnderMs(plannedMs);
    if (actualMs >= plannedMs - under && actualMs <= plannedMs + over)
        return 1;
    if (actualMs > plannedMs + over) {
        var excess = actualMs - (plannedMs + over);
        return Math.max(0, 1 - excess / Math.max(60000, plannedMs));
    }
    var deficit = (plannedMs - under) - actualMs;
    var span = Math.max(30000, plannedMs - under);
    return Math.max(0, 1 - deficit / span);
}

// "ok" (>= 90%), "warn" (>= 70%), "bad" (< 70%), "none" (null).
// Uses the same rounded integer percentage that fmtPct() displays so a displayed
// "90%" always matches its colour tier.
function accuracyTier(avg) {
    if (avg === null || avg === undefined || !isFinite(avg))
        return "none";
    var pct = Math.round(avg * 100);
    if (pct >= 90)
        return "ok";
    if (pct >= 70)
        return "warn";
    return "bad";
}

function _addAwaySpan(pb, fromMs, toMs) {
    if (!pb || !(toMs > fromMs))
        return;
    var dueAt = pb.breakEndedAt > 0 ? pb.breakEndedAt : (pb.focusEndedAt + pb.plannedMs);
    var start = Math.max(fromMs, dueAt);
    if (toMs > start)
        pb.awayAfterDueMs = (pb.awayAfterDueMs || 0) + (toMs - start);
}

function _makeEntry(atMs, kind, plannedMs, actualMs, excused, reason) {
    var score = breakScore(plannedMs, actualMs);
    return {
        at: atMs,
        kind: kind,
        plannedMs: plannedMs,
        actualMs: actualMs,
        score: score,
        excused: !!excused,
        reason: excused ? (VALID_REASONS[reason] && reason !== "" ? reason : "manual") : ""
    };
}

// ---- Transitions -----------------------------------------------------------
// A focus phase ran to completion (not skipped).
function recordFocusDone(hist, atMs, focusMs, nextBreakKind, nextBreakPlannedMs, isAway) {
    var h = _clone(hist);
    var key = dateKey(atMs);
    var d = h.days[key] || { sessions: 0, focusMs: 0, breaks: [] };
    d.sessions += 1;
    d.focusMs += Math.max(0, focusMs || 0);
    h.days[key] = d;
    _prune(h.days);
    if (nextBreakKind && nextBreakPlannedMs > 0) {
        h.pendingBreak = {
            focusEndedAt: atMs,
            date: key,
            kind: nextBreakKind,
            plannedMs: nextBreakPlannedMs,
            breakEndedAt: 0,
            recordedIdx: -1,
            awayAfterDueMs: 0,
            awaySince: isAway ? atMs : 0
        };
    }
    return h;
}

// Screen lock or system suspend started / ended while a break is pending.
function recordAwayStart(hist, atMs) {
    if (!hist || !hist.pendingBreak || hist.pendingBreak.awaySince > 0)
        return hist || empty();
    var h = _clone(hist);
    h.pendingBreak.awaySince = atMs;
    return h;
}

function recordAwayEnd(hist, atMs) {
    if (!hist || !hist.pendingBreak || !(hist.pendingBreak.awaySince > 0))
        return hist || empty();
    var h = _clone(hist);
    _addAwaySpan(h.pendingBreak, h.pendingBreak.awaySince, atMs);
    h.pendingBreak.awaySince = 0;
    return h;
}

function recordAwaySpan(hist, fromMs, toMs) {
    if (!hist || !hist.pendingBreak || !(toMs > fromMs))
        return hist || empty();
    var h = _clone(hist);
    _addAwaySpan(h.pendingBreak, fromMs, toMs);
    return h;
}

// A break phase finished naturally or was skipped early.
// For a long break, `continueCycle` (default false) distinguishes ending the
// cycle cleanly (recorded muted/excused as "ended" with pendingBreak cleared,
// so walking away never penalizes) from opting into another cycle (pendingBreak
// stays open until the next focus starts, stops, or goes away).
function recordBreakDone(hist, atMs, kind, plannedMs, skipped, continueCycle) {
    var h = _clone(hist);
    var pb = h.pendingBreak;
    if (skipped) {
        var sKey = pb ? pb.date : dateKey(atMs);
        var sPlanned = pb ? pb.plannedMs : plannedMs;
        var sActual = pb ? Math.max(0, atMs - pb.focusEndedAt) : 0;
        var sd = h.days[sKey] || { sessions: 0, focusMs: 0, breaks: [] };
        // Dismissing a long break when not continuing into another cycle is
        // stopping for now, not cutting rest short before more work.
        var excused = kind === "long" && !continueCycle;
        sd.breaks.push(_makeEntry(atMs, kind, sPlanned, sActual, excused, excused ? "ended" : ""));
        h.days[sKey] = sd;
        h.pendingBreak = null;
        return h;
    }
    if (kind === "long") {
        if (continueCycle) {
            if (pb)
                pb.breakEndedAt = atMs;
            return h;
        }
        var lKey = pb ? pb.date : dateKey(atMs);
        var lPlanned = pb ? pb.plannedMs : plannedMs;
        var lActual = pb ? Math.max(0, atMs - pb.focusEndedAt) : lPlanned;
        var ld = h.days[lKey] || { sessions: 0, focusMs: 0, breaks: [] };
        ld.breaks.push(_makeEntry(atMs, "long", lPlanned, lActual, true, "ended"));
        h.days[lKey] = ld;
        h.pendingBreak = null;
        return h;
    }
    if (pb)
        pb.breakEndedAt = atMs;
    return h;
}

// Explicit "Stop here" mid-cycle or after a long break: cleanly ends the work
// block with no penalty. If a break actually ran (or was in progress), log it
// muted/ungraded ("ended" for long breaks, "paused" for short breaks).
function recordBlockStopped(hist, atMs, hadActiveBreak, activeKind, activePlannedMs) {
    if (!hist)
        return empty();
    var h = _clone(hist);
    var pb = h.pendingBreak;
    if (pb) {
        if (pb.awaySince > 0) {
            _addAwaySpan(pb, pb.awaySince, atMs);
            pb.awaySince = 0;
        }
        if (pb.breakEndedAt > 0 || hadActiveBreak) {
            var kind = pb.kind || activeKind || "short";
            var planned = pb.plannedMs || activePlannedMs || 0;
            if (planned > 0) {
                var actual = pb.breakEndedAt > 0
                    ? Math.max(0, pb.breakEndedAt - pb.focusEndedAt)
                    : Math.max(0, atMs - pb.focusEndedAt);
                var reason = kind === "long" ? "ended" : "paused";
                var d = h.days[pb.date] || { sessions: 0, focusMs: 0, breaks: [] };
                var entry = _makeEntry(atMs, kind, planned, actual, true, reason);
                if (pb.recordedIdx >= 0 && pb.recordedIdx < d.breaks.length)
                    d.breaks[pb.recordedIdx] = entry;
                else
                    d.breaks.push(entry);
                h.days[pb.date] = d;
            }
        }
        h.pendingBreak = null;
    }
    return h;
}

// The next focus phase started (manually or auto-advanced).
function recordFocusStarted(hist, atMs) {
    var h = _clone(hist);
    var pb = h.pendingBreak;
    if (!pb)
        return h;
    if (pb.awaySince > 0) {
        _addAwaySpan(pb, pb.awaySince, atMs);
        pb.awaySince = 0;
    }
    var actual = Math.max(0, atMs - pb.focusEndedAt);
    var awayMs = pb.awayAfterDueMs || 0;
    var over = graceOverMs(pb.plannedMs);
    h.pendingBreak = null;

    // Past the tighter work-block window -> separate work block, no penalty.
    if (actual > maxBreakWindowMs(pb.plannedMs)) {
        if (pb.breakEndedAt > 0) {
            var ld = h.days[pb.date] || { sessions: 0, focusMs: 0, breaks: [] };
            var awayWin = awayMs > 0;
            var loggedActual = awayWin ? actual : Math.max(0, pb.breakEndedAt - pb.focusEndedAt);
            var wEntry = _makeEntry(pb.breakEndedAt, pb.kind, pb.plannedMs, loggedActual, true, awayWin ? "away" : "ended");
            if (pb.recordedIdx >= 0 && pb.recordedIdx < ld.breaks.length)
                ld.breaks[pb.recordedIdx] = wEntry;
            else
                ld.breaks.push(wEntry);
            h.days[pb.date] = ld;
        }
        return h;
    }

    // Excuse overshoots caused by screen lock or system suspend past the break
    // end (either the active desk overshoot fits within grace, or the machine
    // stayed locked/asleep past the entire grace window).
    var isOvershoot = actual > pb.plannedMs + over;
    var excusedAway = isOvershoot && awayMs > 0 && ((actual - awayMs) <= (pb.plannedMs + over) || awayMs >= over);
    var d = h.days[pb.date] || { sessions: 0, focusMs: 0, breaks: [] };
    var entry = _makeEntry(atMs, pb.kind, pb.plannedMs, actual, excusedAway, excusedAway ? "away" : "");
    if (pb.recordedIdx >= 0 && pb.recordedIdx < d.breaks.length)
        d.breaks[pb.recordedIdx] = entry;
    else
        d.breaks.push(entry);
    h.days[pb.date] = d;
    return h;
}

function toggleBreakExcused(hist, key, idx) {
    if (!hist || !hist.days || !hist.days[key])
        return hist || empty();
    var h = _clone(hist);
    var list = h.days[key].breaks;
    if (!list || idx < 0 || idx >= list.length)
        return h;
    var b = list[idx];
    b.excused = !b.excused;
    b.reason = b.excused ? "manual" : "";
    return h;
}

function clearPending(hist) {
    if (!hist || !hist.pendingBreak)
        return hist || empty();
    var h = _clone(hist);
    h.pendingBreak = null;
    return h;
}

// Validate & normalize parsed JSON from disk.
function ingest(raw) {
    if (!raw || typeof raw !== "object" || raw.version !== 1 || !raw.days || typeof raw.days !== "object")
        return empty();
    var out = empty();
    for (var k in raw.days) {
        if (!/^\d{4}-\d{2}-\d{2}$/.test(k))
            continue;
        var src = raw.days[k];
        if (!src || typeof src !== "object")
            continue;
        var breaks = [];
        if (Array.isArray(src.breaks)) {
            for (var i = 0; i < src.breaks.length; i++) {
                var b = src.breaks[i];
                if (!b || !(b.plannedMs > 0))
                    continue;
                var actual = Math.max(0, Number(b.actualMs) || 0);
                var excused = !!b.excused;
                var reason = excused && VALID_REASONS[b.reason] && b.reason !== "" ? b.reason : (excused ? "manual" : "");
                breaks.push({
                    at: Number(b.at) || 0,
                    kind: b.kind === "long" ? "long" : "short",
                    plannedMs: Number(b.plannedMs),
                    actualMs: actual,
                    score: breakScore(Number(b.plannedMs), actual),
                    excused: excused,
                    reason: reason
                });
            }
        }
        var sess = Math.max(0, Math.round(Number(src.sessions) || 0));
        var fms = Math.max(0, Number(src.focusMs) || 0);
        if (sess > 0 || breaks.length > 0)
            out.days[k] = { sessions: sess, focusMs: fms, breaks: breaks };
    }
    if (raw.pendingBreak && raw.pendingBreak.focusEndedAt > 0 && raw.pendingBreak.plannedMs > 0) {
        out.pendingBreak = {
            focusEndedAt: Number(raw.pendingBreak.focusEndedAt),
            date: String(raw.pendingBreak.date || dateKey(raw.pendingBreak.focusEndedAt)),
            kind: raw.pendingBreak.kind === "long" ? "long" : "short",
            plannedMs: Number(raw.pendingBreak.plannedMs),
            breakEndedAt: Number(raw.pendingBreak.breakEndedAt) || 0,
            recordedIdx: Number(raw.pendingBreak.recordedIdx) >= 0 ? Number(raw.pendingBreak.recordedIdx) : -1,
            awayAfterDueMs: Math.max(0, Number(raw.pendingBreak.awayAfterDueMs) || 0),
            awaySince: Math.max(0, Number(raw.pendingBreak.awaySince) || 0)
        };
    }
    _prune(out.days);
    return out;
}

// ---- Queries & summaries ---------------------------------------------------
function _gradedBreaks(breaks) {
    if (!breaks || breaks.length === 0)
        return { count: 0, sum: 0 };
    var count = 0, sum = 0;
    for (var i = 0; i < breaks.length; i++) {
        if (breaks[i].excused)
            continue;
        sum += breaks[i].score;
        count++;
    }
    return { count: count, sum: sum };
}

function daySummary(hist, key) {
    var d = hist && hist.days ? hist.days[key] : null;
    if (!d)
        return { date: key, sessions: 0, focusMs: 0, breakCount: 0, totalBreaks: 0, breakAvg: null, breaks: [] };
    var g = _gradedBreaks(d.breaks);
    return {
        date: key,
        sessions: d.sessions || 0,
        focusMs: d.focusMs || 0,
        breakCount: g.count,
        totalBreaks: d.breaks ? d.breaks.length : 0,
        breakAvg: g.count > 0 ? g.sum / g.count : null,
        breaks: d.breaks || []
    };
}

function weekSummary(hist, dateObj, weekStart) {
    var dt = dateObj instanceof Date ? dateObj : (typeof dateObj === "string" ? parseDateKey(dateObj) : new Date(dateObj));
    if (!dt)
        dt = new Date();
    var back = ((dt.getDay() - weekStart) + 7) % 7;
    var start = new Date(dt.getFullYear(), dt.getMonth(), dt.getDate() - back);
    var days = [];
    var sessions = 0, focusMs = 0, scoreSum = 0, breakCount = 0, maxSessions = 0;
    for (var i = 0; i < 7; i++) {
        var cur = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i);
        var k = dateKeyOfYMD(cur.getFullYear(), cur.getMonth(), cur.getDate());
        var s = daySummary(hist, k);
        days.push(s);
        sessions += s.sessions;
        focusMs += s.focusMs;
        if (s.sessions > maxSessions)
            maxSessions = s.sessions;
        for (var j = 0; j < s.breaks.length; j++) {
            if (s.breaks[j].excused)
                continue;
            scoreSum += s.breaks[j].score;
            breakCount++;
        }
    }
    return {
        from: days[0].date,
        to: days[6].date,
        sessions: sessions,
        focusMs: focusMs,
        breakCount: breakCount,
        breakAvg: breakCount > 0 ? scoreSum / breakCount : null,
        maxSessions: maxSessions,
        days: days
    };
}

function monthSummary(hist, year, month) {
    var sessions = 0, focusMs = 0, scoreSum = 0, breakCount = 0, maxSessions = 0, activeDays = 0;
    var dim = new Date(year, month + 1, 0).getDate();
    for (var d = 1; d <= dim; d++) {
        var s = daySummary(hist, dateKeyOfYMD(year, month, d));
        if (s.sessions > 0)
            activeDays++;
        sessions += s.sessions;
        focusMs += s.focusMs;
        if (s.sessions > maxSessions)
            maxSessions = s.sessions;
        for (var j = 0; j < s.breaks.length; j++) {
            if (s.breaks[j].excused)
                continue;
            scoreSum += s.breaks[j].score;
            breakCount++;
        }
    }
    return {
        sessions: sessions,
        focusMs: focusMs,
        activeDays: activeDays,
        breakCount: breakCount,
        breakAvg: breakCount > 0 ? scoreSum / breakCount : null,
        maxSessions: maxSessions
    };
}

// Overlay map for MonthWeekRow across previous, current, and next month so
// swiping months keeps both departing and arriving weeks smoothly tinted.
function overlayMap(hist, viewYear, viewMonth) {
    if (!hist || !hist.days)
        return {};
    var m = monthSummary(hist, viewYear, viewMonth);
    var scale = Math.max(4, m.maxSessions);
    var a = new Date(viewYear, viewMonth - 1, 1 - 7);
    var b = new Date(viewYear, viewMonth + 1, 1 + 42);
    var out = {};
    for (var cur = new Date(a.getFullYear(), a.getMonth(), a.getDate());
         cur <= b;
         cur = new Date(cur.getFullYear(), cur.getMonth(), cur.getDate() + 1)) {
        var k = dateKeyOfYMD(cur.getFullYear(), cur.getMonth(), cur.getDate());
        var s = daySummary(hist, k);
        if (s.sessions > 0) {
            out[k] = {
                f: Math.min(1, s.sessions / scale),
                sessions: s.sessions,
                breakAvg: s.breakAvg,
                tier: accuracyTier(s.breakAvg)
            };
        }
    }
    return out;
}

// ---- Formatting ------------------------------------------------------------
function fmtFocus(ms) {
    var mins = Math.round((ms || 0) / 60000);
    if (mins < 1)
        return "0m";
    var h = Math.floor(mins / 60), m = mins % 60;
    return h > 0 ? (h + "h" + (m > 0 ? " " + m + "m" : "")) : (m + "m");
}

function fmtShortDur(ms) {
    var s = Math.max(0, Math.round((ms || 0) / 1000));
    if (s < 60)
        return s + "s";
    var m = Math.floor(s / 60), r = s % 60;
    return r > 0 ? (m + "m " + r + "s") : (m + "m");
}

function fmtBreakDelta(plannedMs, actualMs, score) {
    if (score >= 0.999)
        return "on time";
    var diff = Math.round((actualMs - plannedMs) / 1000);
    var sign = diff >= 0 ? "+" : "-";
    var abs = Math.abs(diff);
    var m = Math.floor(abs / 60), s = abs % 60;
    if (m === 0)
        return sign + s + "s";
    return sign + m + "m" + (s >= 10 ? " " + s + "s" : "");
}

function fmtBreakReason(reason) {
    if (reason === "ended")
        return "ended";
    if (reason === "away")
        return "away";
    if (reason === "paused")
        return "stopped";
    return "excused";
}

function fmtBreakLabel(b) {
    if (!b)
        return "";
    if (b.excused && (b.reason === "ended" || b.reason === "paused") && Math.abs(b.actualMs - b.plannedMs) < 1000)
        return fmtShortDur(b.plannedMs);
    return fmtShortDur(b.plannedMs) + " \u2192 " + fmtShortDur(b.actualMs);
}

function fmtPct(avg) {
    if (avg === null || avg === undefined || !isFinite(avg))
        return "--";
    return Math.round(avg * 100) + "%";
}

// ---- Deterministic mock history for mockups & previews ---------------------
function seedMockHistory(refMs) {
    var h = empty();
    var ref = new Date(refMs);
    var rng = function (seed) {
        var a = seed >>> 0;
        return function () {
            a = (a + 0x6D2B79F5) >>> 0;
            var t = a;
            t = Math.imul(t ^ (t >>> 15), t | 1);
            t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
            return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
        };
    };
    for (var offset = 0; offset < 60; offset++) {
        var d = new Date(ref.getFullYear(), ref.getMonth(), ref.getDate() - offset);
        var dow = d.getDay();
        var r = rng(d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate());
        var active = (dow >= 1 && dow <= 5) ? (r() < 0.82) : (r() < 0.45);
        if (offset === 0)
            active = true;
        if (!active)
            continue;
        var sessions = offset === 0 ? 4 : Math.max(1, Math.min(7, Math.round(1.5 + r() * 4.5)));
        var breaks = [];
        for (var i = 0; i < sessions; i++) {
            var isLong = (i + 1) % 4 === 0;
            var planned = isLong ? 30 * 60000 : 5 * 60000;
            var roll = r();
            var actual;
            var excused = false;
            var reason = "";
            if (isLong && i === sessions - 1) {
                actual = planned;
                excused = true;
                reason = "ended";
            } else if (roll < 0.55) {
                actual = planned + Math.round((r() * 0.18) * planned);          // within tolerance -> 100%
            } else if (roll < 0.78) {
                actual = planned + Math.round((0.25 + r() * 0.55) * planned);   // modest overshoot
            } else if (roll < 0.86) {
                actual = planned + Math.round((1.5 + r() * 1.5) * planned);     // locked/away overshoot
                excused = true;
                reason = "away";
            } else if (roll < 0.93) {
                actual = Math.round(planned * (0.2 + r() * 0.55));              // cut break short
            } else {
                actual = planned + Math.round((0.9 + r() * 0.7) * planned);     // long overshoot
            }
            breaks.push(_makeEntry(d.getTime() + (9 + i) * 3600000, isLong ? "long" : "short", planned, actual, excused, reason));
        }
        var key = dateKeyOfYMD(d.getFullYear(), d.getMonth(), d.getDate());
        h.days[key] = { sessions: sessions, focusMs: sessions * 25 * 60000, breaks: breaks };
    }
    return h;
}

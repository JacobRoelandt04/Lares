pragma ComponentBehavior: Bound

import QtQuick

// What the calendar's views ask of a source of events, whatever fills it: CalendarService (the feeds) and MockCalendarData (fixed scenarios)
// both stand on it, so a rule about days, lanes and marks is written once.
//   - calendars : [{ id, name, color }]
//   - events    : [{ uid, calendarId, title, description, location, start: Date, end: Date, allDay }]     (the hidden calendars' left out)
//   - getEventsForDay(date) -> [event + totalDays, dayIndex]   (several days first, then all-day, then by start)
//   - countForDay(date) -> int
//   - getMultiDaySlots(year, month) -> { uid: lane }
//   - getMarksLayout(date, viewYear, viewMonth) -> the three rows of a day square
//   - calendarById(id) -> calendar | null
Item {
    id: base

    property var calendars: []
    property var events: []
    // [{name, reason}] per calendar whose last fetch failed; the other calendars' events stay in `events`.
    property var failedFeeds: []

    // Calendar ids left out of `events` (CalendarVisibilityStore, through ClockPopupContent).
    property var hiddenCalendarIds: []

    // Bumped on every events change so per-cell marks-layout bindings in
    // MonthWeekRow have a reactive dependency to refresh on (function-call
    // bindings don't otherwise carry through cache invalidation).
    property int _revision: 0

    signal changed()

    // the events of the calendars on show
    function _shown(all, hidden) {
        if (!hidden || hidden.length === 0) return all;
        return all.filter(e => hidden.indexOf(e.calendarId) < 0);
    }
    // `events` is another list: every day, lane and mark worked out from the old one goes
    function _forget() {
        base._dayCache = {};
        base._slotCache = {};
        base._marksCache = {};
        base._revision++;
    }

    function _dayOnly(d) {
        return new Date(d.getFullYear(), d.getMonth(), d.getDate());
    }

    // Treat end-at-midnight as end-of-previous-day (standard ICS convention,
    // Proton uses this for events that "end on day X") so single-day events
    // aren't accidentally classed as two-day events.
    function _endDayEffective(e) {
        if (!e || !e.end) return e.start;
        let end = e.end;
        // no duration: its own day (at midnight, the step back below would end it the day before it starts and no day would list it)
        if (end <= e.start) return e.start;
        if (end.getHours() === 0 && end.getMinutes() === 0 && end.getSeconds() === 0) {
            return new Date(end.getTime() - 1);
        }
        return end;
    }

    // Numeric day key (y*10000 + m*100 + d) used by the hot path to avoid
    // allocating Date objects for every event/query comparison.
    function _dayKeyOf(d) {
        return d.getFullYear() * 10000 + (d.getMonth() + 1) * 100 + d.getDate();
    }

    // Ensure an event carries precomputed numeric day bounds + ms. Attached
    // lazily the first time we scan the event, cached on the event itself,
    // so rebuilding the event list automatically refreshes (new objects).
    function _ensureKeys(e) {
        if (e._startKey !== undefined) return;
        let s = base._dayOnly(e.start);
        let f = base._dayOnly(base._endDayEffective(e));
        e._startKey = base._dayKeyOf(s);
        e._endKey   = base._dayKeyOf(f);
        e._startMs  = s.getTime();
        e._endMs    = f.getTime();
    }

    // Per-day lookup cache: during a
    // month slide, getEventsForDay is hit hundreds of times per frame
    // (18 MonthWeekRow tiles × 42 cells for slot scan + per-cell dayEvents
    // binding), so memoising the second-and-later call for each unique day
    // turns O(N·events) into O(1).
    property var _dayCache: ({})

    function getEventsForDay(date) {
        if (!date) return [];
        let dayKey = date.getFullYear() * 10000
                   + (date.getMonth() + 1) * 100
                   + date.getDate();
        let cached = base._dayCache[dayKey];
        if (cached !== undefined) return cached;
        let result = base._computeEventsForDay(date);
        base._dayCache[dayKey] = result;
        return result;
    }

    function _computeEventsForDay(date) {
        const events = base.events;
        let queryKey = base._dayKeyOf(date);
        let queryMs  = base._dayOnly(date).getTime();
        let out = [];
        for (let i = 0; i < events.length; i++) {
            let e = events[i];
            base._ensureKeys(e);
            if (queryKey < e._startKey || queryKey > e._endKey) continue;

            let totalDays = Math.round((e._endMs - e._startMs) / 86400000) + 1;
            let dayIndex  = Math.round((queryMs - e._startMs) / 86400000);

            out.push({
                uid: e.uid,
                title: e.title,
                description: e.description,
                location: e.location,
                start: e.start,
                end: e.end,
                allDay: e.allDay,
                calendarId: e.calendarId,
                totalDays: totalDays,
                dayIndex: dayIndex
            });
        }
        out.sort(function(a, b) {
            let aMulti = a.totalDays > 1;
            let bMulti = b.totalDays > 1;
            if (aMulti !== bMulti) return aMulti ? -1 : 1;
            if (a.allDay !== b.allDay) return a.allDay ? -1 : 1;
            return a.start - b.start;
        });
        return out;
    }

    function countForDay(date) {
        return base.getEventsForDay(date).length;
    }

    // Multi-day slot-lane map for a month view. Each
    // MonthWeekRow would otherwise recompute this independently (6× per month, with 42
    // getEventsForDay calls each). The result is deterministic per
    // (year, month) — the 42-day scan window always covers every event
    // whose visible row exists in that month — so caching at data-source
    // level keeps all 6 rows of one month sharing a single computation.
    property var _slotCache: ({})

    // Per-cell marks layout cache. Key is compound (dayKey, viewYear,
    // viewMonth) because an event that spans a month boundary can sit in
    // a different lane of the slot map depending on which month's 42-day
    // view is doing the lane-packing — so the cache mustn't collapse
    // e.g. "April 1 viewed in April" with "April 1 viewed in March".
    property var _marksCache: ({})

    function getMultiDaySlots(year, month) {
        let key = year * 100 + month;
        let cached = base._slotCache[key];
        if (cached !== undefined) return cached;
        let result = base._computeMultiDaySlots(year, month);
        base._slotCache[key] = result;
        return result;
    }

    // The slot-lane result is invariant of weekStart (it keys on event
    // uid→lane-index, derived from calendar-day sort), so the 42-cell
    // walk starts from a fixed Monday-anchored grid here for consistency
    // regardless of caller's weekStart.
    function _computeMultiDaySlots(year, month) {
        let firstDow = new Date(year, month, 1).getDay();
        let leadingBlanks = ((firstDow - 1) + 7) % 7;   // Mon-anchored
        let seen = {};
        let events = [];
        for (let r = 0; r < 6; r++) {
            for (let c = 0; c < 7; c++) {
                let dayOffset = r * 7 + c - leadingBlanks;
                let d = new Date(year, month, 1 + dayOffset);
                let evs = base.getEventsForDay(d);
                for (let i = 0; i < evs.length; i++) {
                    let e = evs[i];
                    if (!e.totalDays || e.totalDays <= 1) continue;
                    if (seen[e.uid]) continue;
                    seen[e.uid] = true;
                    base._ensureKeys(e);
                    events.push({
                        uid: e.uid,
                        rawMs: e.start.getTime(),
                        startKey: e._startKey,
                        endKey:   e._endKey
                    });
                }
            }
        }
        events.sort(function(a, b) {
            if (a.rawMs !== b.rawMs) return b.rawMs - a.rawMs;
            return b.endKey - a.endKey;
        });
        let lanes = [[], [], []];
        let rowMap = {};
        for (let i = 0; i < events.length; i++) {
            let ev = events[i];
            let placed = -1;
            for (let li = 0; li < 3; li++) {
                let conflict = false;
                for (let j = 0; j < lanes[li].length; j++) {
                    let other = lanes[li][j];
                    if (other.endKey < ev.startKey || other.startKey > ev.endKey) continue;
                    conflict = true;
                    break;
                }
                if (!conflict) {
                    lanes[li].push(ev);
                    placed = li;
                    break;
                }
            }
            rowMap[ev.uid] = placed < 0 ? -1 : (2 - placed);
        }
        return rowMap;
    }

    // Per-cell marks layout (dots/lines rendered in a day square) —
    // function of that day's events + the slot map for the month the
    // cell is being viewed inside. Same caching semantics as the others.
    function getMarksLayout(date, viewYear, viewMonth) {
        let dayKey = base._dayKeyOf(date);
        let ck = dayKey * 10000 + viewYear * 100 + viewMonth;
        let cached = base._marksCache[ck];
        if (cached !== undefined) return cached;
        let result = base._computeMarksLayout(
            base.getEventsForDay(date), base.getMultiDaySlots(viewYear, viewMonth));
        base._marksCache[ck] = result;
        return result;
    }

    function _computeMarksLayout(dayEvents, slotMap) {
        let multi = [];
        let single = [];
        for (let i = 0; i < dayEvents.length; i++) {
            let e = dayEvents[i];
            if (e.totalDays && e.totalDays > 1) {
                let rr = slotMap[e.uid];
                if (rr === undefined || rr < 0) continue;
                multi.push({ev: e, row: rr});
            } else {
                single.push(e);
            }
        }
        single.sort(function(a, b) { return a.start - b.start; });

        let rows = [null, null, null];
        for (let i = 0; i < multi.length; i++) {
            let rr = multi[i].row;
            if (rows[rr]) continue;
            rows[rr] = { kind: "line", ev: multi[i].ev, truncated: false,
                         extraDot: null, extraPlus: false };
        }
        let linesUsed = (rows[0] ? 1 : 0) + (rows[1] ? 1 : 0) + (rows[2] ? 1 : 0);
        if (linesUsed === 3 && single.length > 0 && rows[0].kind === "line") {
            rows[0].truncated = true;
            if (single.length === 1) rows[0].extraDot = single[0];
            else rows[0].extraPlus = true;
            single = [];
        }
        let idx = 0;
        for (let i = 0; i < 3; i++) {
            if (rows[i]) continue;
            let remaining = single.length - idx;
            let count = Math.min(3, remaining);
            let events = [];
            for (let j = 0; j < count; j++) events.push(single[idx + j]);
            rows[i] = { kind: "dots", count: count, events: events };
            idx += count;
        }
        let extras = single.length - idx;
        if (extras > 0) {
            for (let i = 2; i >= 0; i--) {
                let rr = rows[i];
                if (rr && rr.kind === "dots" && rr.count > 0) {
                    rr.events[rr.count - 1] = { overflow: true, calendarId: "" };
                    break;
                }
            }
        }
        return rows;
    }

    function calendarById(id) {
        const cals = base.calendars;
        for (let i = 0; i < cals.length; i++) {
            if (cals[i].id === id) return cals[i];
        }
        return null;
    }
}

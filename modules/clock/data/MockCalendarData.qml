pragma ComponentBehavior: Bound

import QtQuick

// =============================================================================
// MockCalendarData.qml
//
// Hardcoded stand-in for CalendarService (which fetches ICS from
// proton share links and parses them); both are a CalendarDays.
//
// Events are seeded around 2026-04-23 so every
// mockup scenario is covered: empty days, single-dot, full-grid (9 dots),
// overflow (+), multi-calendar mixes, all-day, cross-month spillover.
// =============================================================================
CalendarDays {
    id: root

    calendars: [
        { id: "personal", name: "Personal", color: "#1E66F5" },
        { id: "work",     name: "Work",     color: "#40A02B" },
        { id: "family",   name: "Family",   color: "#EA76CB" },
        { id: "misc",     name: "Misc",     color: "#FE640B" }
    ]

    readonly property var _allEvents: _buildEvents()
    events: root._shown(root._allEvents, root.hiddenCalendarIds)
    onEventsChanged: {
        root._forget();
        root.changed();
    }

    // ------------------------------------------------------------------
    // Private: construct mock event set. Pure JS, single call on creation.
    // ------------------------------------------------------------------
    function _ev(uid, calId, title, y, mo, d, startH, startM, durMin, allDay, desc, loc) {
        let s = new Date(y, mo, d, startH || 0, startM || 0, 0);
        let e = new Date(s.getTime() + (durMin || 60) * 60000);
        return {
            uid: uid, calendarId: calId, title: title,
            description: desc || "", location: loc || "",
            start: s, end: e, allDay: !!allDay
        };
    }

    function _buildEvents() {
        let Y = 2026, M = 3; // April
        let list = [];

        // --- Cross-month spillover (March) ---
        list.push(_ev("m1", "work",     "Quarterly planning",    Y, M-1, 30,  9, 30, 90, false, "Q2 roadmap review", "HQ / Room 4"));
        list.push(_ev("m2", "personal", "Dentist",               Y, M-1, 30, 16,  0, 45, false, "Cleaning", "Dr. Peeters"));

        // --- April 2 (Thu) — multi-calendar mix ---
        list.push(_ev("a1", "work",     "Standup",               Y, M,  2,  9,  0, 15, false, "", ""));
        list.push(_ev("a2", "work",     "Client call — Acme",    Y, M,  2, 11,  0, 60, false, "Renewal discussion", "Meet link"));
        list.push(_ev("a3", "family",   "Lunch with mom",        Y, M,  2, 12, 30, 75, false, "", "Café Central"));
        list.push(_ev("a4", "personal", "Gym",                   Y, M,  2, 18, 30, 60, false, "Leg day", "Basic-Fit"));

        // --- April 7 (Tue) — single personal ---
        list.push(_ev("a5", "personal", "Haircut",               Y, M,  7, 15,  0, 30, false, "", "Barbershop"));

        // --- April 9 (Thu) — all-day conference ---
        list.push(_ev("a6", "work",     "DevCon 2026",           Y, M,  9,  0,  0,  0, true,  "Full-day conference", "Antwerp Expo"));
        list.push(_ev("a7", "personal", "Drinks w/ Sam",         Y, M,  9, 20,  0, 90, false, "", "De Kroeg"));

        // --- April 14 (Tue) — exactly 9 events (max visible dots) ---
        for (let i = 0; i < 9; i++) {
            let cal = ["work", "personal", "family", "misc"][i % 4];
            list.push(_ev("b" + i, cal, "Slot " + (i+1), Y, M, 14, 8 + i, 0, 45, false, "", ""));
        }

        // --- April 15 (Wed) — 11 events (overflow "+") ---
        for (let i = 0; i < 11; i++) {
            let cal = ["work", "misc", "personal", "family"][i % 4];
            list.push(_ev("c" + i, cal, "Task " + (i+1), Y, M, 15, 7 + i, 0, 30, false, "", ""));
        }

        // --- April 17 (Fri) — single dot ---
        list.push(_ev("a8", "misc", "Car inspection", Y, M, 17, 10,  0, 60, false, "", "Garage Delta"));

        // --- April 21 (Tue) — all-day vacation start ---
        list.push(_ev("a9", "personal", "Vacation begins",       Y, M, 21,  0,  0,  0, true, "Out of office", ""));

        // --- April 23 (Thu) — TODAY, mixed ---
        list.push(_ev("t1", "work",     "1:1 with manager",      Y, M, 23, 10,  0, 30, false, "", "Office"));
        list.push(_ev("t2", "family",   "Dinner at home",        Y, M, 23, 19,  0, 90, false, "Pasta night", ""));

        // --- April 27 (Mon) — recurring-looking standup ---
        list.push(_ev("a10", "work", "Standup", Y, M, 27, 9, 0, 15, false, "", ""));

        // --- April 30 (Thu) — end-of-month review ---
        list.push(_ev("a11", "work", "Budget review", Y, M, 30, 14, 0, 60, false, "Q1 actuals vs forecast", "Boardroom"));

        // --- May 4 (Mon) — cross-month next ---
        list.push(_ev("n1", "personal", "Optometrist", Y, M+1, 4, 11, 0, 30, false, "", ""));

        // --- Multi-day events (to exercise spanning rendering) ---
        // Apr 5–6: overnight hackathon (timed, 14h, spans 2 calendar days)
        list.push(_ev("md1", "misc", "Overnight hackathon", Y, M, 5, 20, 0, 60*14, false, "24h creative jam", "Antwerp"));

        // Apr 10–13: weekend trip (timed, 62h, spans 4 calendar days)
        list.push(_ev("md2", "personal", "Weekend trip", Y, M, 10, 18, 0, 60*62, false, "Away for the weekend", "Brugge"));

        // Apr 17–23: family vacation (all-day, 7 days)
        list.push(_ev("md3", "family", "Family vacation", Y, M, 17, 0, 0, 60*24*7, true, "Beach trip", "Spain"));

        // Apr 20–22: tech summit (timed, 58h, spans 3 calendar days)
        list.push(_ev("md4", "work", "Tech Summit", Y, M, 20, 9, 0, 60*58, false, "Industry conference", "Brussels"));

        return list;
    }
}

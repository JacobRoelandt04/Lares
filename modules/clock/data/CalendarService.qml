pragma ComponentBehavior: Bound

import QtQuick
import QtQml

// =============================================================================
// CalendarService.qml
//
// The calendars' events as the views ask for them (CalendarDays), from the feeds:
// `events` is every feed's occurrences together.
//
// Internally it instantiates one CalendarFeed per config entry; each feed
// manages its own disk cache, network fetch, parse, and RRULE expansion.
// Emits `changed` whenever the aggregated event list changes.
// =============================================================================
CalendarDays {
    id: root

    // --- Injected CalendarConfig instance ---
    property var config: null

    property bool loading: false
    property string lastError: ""

    onHiddenCalendarIdsChanged: root._recompute()

    // Calendars list (for colour lookup) comes directly from config entries.
    calendars: root.config ? root.config.entries : []

    // ======================================================================
    // Feed instantiator — one CalendarFeed per config entry. Feeds are
    // non-visual Items; Instantiator tracks them as QObjects.
    // ======================================================================
    Instantiator {
        id: feedHolder
        model: root.config ? root.config.entries : []
        delegate: CalendarFeed {
            id: feed
            required property var modelData
            calendarEntry: modelData
            // Events actually changed → heavy rebuild is justified.
            onEventsChanged: root._recompute()
            // Loading / error state updates are cheap; no reason to rebuild
            // the full aggregate events array (and fire `changed`, which
            // drives the AppointmentList silent sync). Keep them isolated.
            onLoadingChanged: root._updateMeta()
            onLastErrorChanged: root._updateMeta()
        }
        onObjectAdded:  (i, obj) => root._recompute()
        onObjectRemoved: (i, obj) => root._recompute()
    }

    function _updateMeta() {
        let anyLoading = false;
        let lastErr = "";
        for (let i = 0; i < feedHolder.count; i++) {
            let f = feedHolder.objectAt(i) as CalendarFeed;
            if (!f) continue;
            if (f.loading) anyLoading = true;
            if (f.lastError) lastErr = f.lastError;
        }
        root.loading = anyLoading;
        root.lastError = lastErr;
        // the calendars whose feed failed and holds nothing newer than its cache (cleared when the feed loads again)
        const failed = [];
        for (let i = 0; i < feedHolder.count; i++) {
            const f = feedHolder.objectAt(i) as CalendarFeed;
            if (f && f.lastError)
                failed.push({ name: f.calendarEntry && f.calendarEntry.name ? f.calendarEntry.name : "calendar", reason: f.lastError });
        }
        if (JSON.stringify(failed) !== JSON.stringify(root.failedFeeds))
            root.failedFeeds = failed;
    }

    function _recompute() {
        let all = [];
        for (let i = 0; i < feedHolder.count; i++) {
            let f = feedHolder.objectAt(i) as CalendarFeed;
            if (!f) continue;
            let evs = f.events;
            for (let j = 0; j < evs.length; j++) all.push(evs[j]);
        }
        root.events = root._shown(all, root.hiddenCalendarIds);
        root._forget();
        root._updateMeta();
        root.changed();
    }

    // Force a round-trip fetch on every feed.
    function refresh() {
        for (let i = 0; i < feedHolder.count; i++) {
            let f = feedHolder.objectAt(i) as CalendarFeed;
            if (f) f.refresh();
        }
    }

    // Dynamic expansion window — when the user navigates far from today,
    // the caller (ClockPopupContent) calls this with a window centred on
    // the viewed month so recurring events remain materialised for the
    // visible grid. CalendarFeed re-expands whenever its expandStart /
    // expandEnd change, so setting the same values is a no-op.
    function setViewWindow(start, end) {
        for (let i = 0; i < feedHolder.count; i++) {
            let f = feedHolder.objectAt(i) as CalendarFeed;
            if (f) {
                f.expandStart = start;
                f.expandEnd = end;
            }
        }
    }
}

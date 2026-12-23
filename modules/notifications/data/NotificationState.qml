pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"

// =============================================================================
// NotificationState.qml -- what the notification module remembers between
// runs that is not a notification (history.json holds those).
//
// $XDG_STATE_HOME/lares/notifications/state.json (`statePath`):
//   { version: 1, dnd, lastOpenedMs, hoursAt }   hoursAt: the start or end of the quiet hours (dnd.hours) that was last
//   followed, ms (a switch by hand after it stands until the next one)   (an older file also has lastGroup: unread now, the manager opens on the
//   group that last received a notification)
// How it is read and written: StateFile.
// =============================================================================
StateFile {
    id: root

    statePath: root.stateHome + "/notifications/state.json"

    property bool dnd: false
    property real lastOpenedMs: 0
    property real hoursAt: 0

    onDndChanged: root.save()
    onLastOpenedMsChanged: root.save()
    onHoursAtChanged: root.save()

    // ---- Private -------------------------------------------------------------
    function toState(): var {
        return {
            version: 1,
            dnd: root.dnd,
            lastOpenedMs: root.lastOpenedMs,
            hoursAt: root.hoursAt
        };
    }

    function fromState(o: var): var {
        if (typeof o.dnd === "boolean")
            root.dnd = o.dnd;
        if (typeof o.lastOpenedMs === "number" && isFinite(o.lastOpenedMs))
            root.lastOpenedMs = o.lastOpenedMs;
        if (typeof o.hoursAt === "number" && isFinite(o.hoursAt))
            root.hoursAt = o.hoursAt;
        return true;
    }
}

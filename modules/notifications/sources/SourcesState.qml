pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"

// =============================================================================
// SourcesState.qml -- what the notification sources remember between runs.
//
// $XDG_STATE_HOME/lares/notifications/sources.json (`statePath`):
//   { "version": 1, "<section>": { ... }, ... }
// one section per source (the system update's last nudge and boot, the stocks'
// latches, the calendar's reminded events, the failed units already announced).
// A section is a plain object the source owns; this file knows nothing in it.
//
//   get(section)        a deep COPY of the section ({} when there is none)
//   put(section, obj)   replaces it and schedules the write
// How it is read and written (flush, persist): StateFile.
// =============================================================================
StateFile {
    id: root

    statePath: root.stateHome + "/notifications/sources.json"

    function get(section) {
        const v = root._data[section];
        return v === undefined ? ({}) : JSON.parse(JSON.stringify(v));
    }

    function put(section, obj) {
        root._data[section] = JSON.parse(JSON.stringify(obj === undefined ? {} : obj));
        root.save();
    }

    // ---- Private -------------------------------------------------------------
    property var _data: ({})

    function toState(): var {
        return Object.assign({ version: 1 }, root._data);
    }

    function fromState(o: var): var {
        const d = {};
        for (const k in o)
            if (k !== "version" && o[k] !== null && typeof o[k] === "object" && !Array.isArray(o[k]))
                d[k] = o[k];
        root._data = d;
        return true;
    }
}

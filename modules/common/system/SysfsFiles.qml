pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

// =============================================================================
// SysfsFiles.qml -- small /proc and /sys files, read as they are NOW: `read(path)` -> the text, "" when there is none.
//
// READ, DO NOT FORK. A FileView per path (created on first use with its path in the initial properties, never repointed) and `reload()` with
// `text()` is a read(), where a `cat` per poll would be ~115,000 processes a day for a file that barely moves.
//
// `blockAllReads`: a FileView's reload() is ASYNCHRONOUS even with `blockLoading` (that one only holds the FIRST load): reload() then text()
// answers with the PREVIOUS load, a whole poll late (measured: two reloads in a row, both read the content as of the load before them). With
// `blockAllReads` every reload blocks until it has read. So this is for files that answer at once, never for one on a disk that may sleep.
//
// SOME OF THESE FILES ARE FIRMWARE: a battery's `uevent` is an ACPI call into the embedded controller (~3 ms). Who reads one paces itself
// (the EC rule, docs/contracts/silicon.md section 15).
// =============================================================================
Item {
    id: root

    function read(path) {
        if (typeof path !== "string" || path === "")
            return "";
        let v = root._views[path];
        if (!v) {
            v = viewComp.createObject(root, { path: path });
            root._views[path] = v;
        }
        v.reload();
        return v.text();
    }

    property var _views: ({})
    Component {
        id: viewComp
        FileView { blockLoading: true; blockAllReads: true; printErrors: false; watchChanges: false }
    }
}

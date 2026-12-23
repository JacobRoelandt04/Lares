pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// =============================================================================
// StateFile.qml -- what a module remembers between runs, in a JSON file the shell writes itself (never a hand-edited config: ConfigFile).
//
// A module's state is a type that stands on this one:
//   StateFile {
//       id: root
//       statePath: root.stateHome + "/stocks/state.json"
//       property string tab: "holdings"
//       onTabChanged: root.save()
//       function toState(): var { return { version: 1, tab: root.tab }; }
//       function fromState(o: var): var { if (typeof o.tab === "string") root.tab = o.tab; return true; }
//   }
//
//   statePath       the file (a host or a probe sets another)
//   persist         false: in memory only (a mock, a probe that wants a clean start)
//   loaded          the file has been read, or found missing
//   ensureLoaded()  the read, made once by whoever comes first: this object's completion, or the owner that needs the state at ITS
//                   completion (a parent's onCompleted runs before its children's)
//   save()          something changed: written 300 ms after the last call
//   flush()         written now
//   toState()       the object to write
//   fromState(o)    takes a file's object over (never called for a missing or broken file); false: not a state of ours, the first change
//                   replaces it
//
// Read synchronously (blockLoading: no waiting for onLoaded, which a missing file never sends). Written atomically, and only when the text
// differs from the last one read or written. FileView makes a missing directory by itself. A write still waiting when the object goes (a
// shell restart) is made then, and waited for.
// =============================================================================
Item {
    id: base
    visible: false

    property bool persist: true
    property string statePath: ""
    readonly property string stateHome: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/lares"
    readonly property bool loaded: base._loaded

    function toState(): var {
        return {};
    }
    function fromState(o: var): var {
        return false;
    }

    function ensureLoaded(): void {
        if (base._read)
            return;
        base._read = true;
        if (base.persist)
            base._take(file.text());
        base._loaded = true;
    }

    function save(): void {
        if (base.persist && base._loaded)
            writeTimer.restart();
    }

    function flush(): void {
        if (!base.persist || !base._loaded)
            return;
        writeTimer.stop();
        const txt = base._text();
        if (txt === base._known)
            return;
        base._known = txt;
        file.setText(txt);
    }

    // ---- private ----
    property bool _read: false
    property bool _loaded: false
    property string _known: ""       // the text last read or written

    function _text(): string {
        return JSON.stringify(base.toState(), null, 1) + "\n";
    }

    function _take(txt: string): void {
        let o = null;
        try {
            o = JSON.parse(txt);
        } catch (e) {
            return;
        }
        if (o && typeof o === "object" && !Array.isArray(o) && base.fromState(o) !== false)
            base._known = base._text();
    }

    Timer {
        id: writeTimer
        interval: 300
        onTriggered: base.flush()
    }

    FileView {
        id: file
        path: base.persist ? base.statePath : ""
        blockLoading: true
        atomicWrites: true
        printErrors: false
        watchChanges: false
    }

    Component.onCompleted: base.ensureLoaded()
    Component.onDestruction: {
        if (writeTimer.running)
            base.flush();
        file.waitForJob();
    }
}

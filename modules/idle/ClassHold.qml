pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "ClassRules.js" as Rules

// =============================================================================
// ClassHold.qml -- watches mapped and focused Hyprland windows against idle.jsonc
// `autoClasses`, reporting the strongest active class rule and its app name.
//
// LIVE (`live: true` and at least one non-"off" rule in `rules`): connects to
// Hyprland's socket2 (`Hyprland.rawEvent`) and reads `hyprctl -j activewindow`
// plus `hyprctl -j clients` (batched, debounced, one-in-flight) on window open/close
// and when focus moves to an unseen address, plus a slow fallback poll (`pollMs`)
// for applications that assign their window class after mapping. When `rules` is
// empty, no listener or process runs.
//
// NOT LIVE (`live: false`): Hyprland is never touched. `simulate(mode, who)`,
// `setFakeWindows(windows, activeAddress)`, or `handleEvent` + `applyReading`
// drive the matcher directly for probes.
// =============================================================================
Item {
    id: root

    property bool live: false
    property bool held: false
    property var rules: ({})
    property var appLookup: null
    property int pollMs: 15000
    readonly property string mark: root._mark
    property var queryCommand: ["sh", "-c", "hyprctl -j activewindow; echo '" + root._mark + "'; hyprctl -j clients"]

    property var fakeWindows: []
    property string fakeActiveAddress: ""

    readonly property var _parsedRules: Rules.parseRules(root.rules)
    readonly property bool watching: root.live && Rules.hasRules(root._parsedRules)

    readonly property bool active: root._matched.rank > 0
    readonly property string mode: root._matched.mode
    readonly property int rank: root._matched.rank
    readonly property string firstWho: {
        const cls = root._matched.cls;
        if (cls === "")
            return "";
        const info = root.appLookup ? root.appLookup.app(cls) : null;
        return info && info.resolved && info.name !== "" ? info.name : cls;
    }

    function simulate(mode: var, who: var): void {
        if (mode === false || mode === undefined || mode === null || mode === "" || mode === "off") {
            root._simMode = "";
            root._simWho = "";
        } else {
            root._simMode = String(mode);
            root._simWho = who ? String(who) : "";
        }
        root._recompute();
    }

    function setFakeWindows(windows: var, activeAddress: var): void {
        root._replayed = false;
        root.fakeWindows = windows instanceof Array ? windows : [];
        root.fakeActiveAddress = activeAddress !== undefined && activeAddress !== null ? String(activeAddress) : "";
        root._recompute();
    }

    function refresh(): void {
        root._requery();
    }

    function handleEvent(eventName: string, data: string): void {
        switch (eventName) {
        case "activewindowv2": {
            const addr = Rules.normAddr(data);
            if (addr === root._active)
                return;
            root._activeSeq = ++root._seq;
            root._active = addr;
            root._recompute();
            if (addr !== "" && !root._clients[addr])
                root._requery();
            return;
        }
        case "openwindow":
        case "closewindow": {
            const addr = Rules.normAddr(String(data).split(",")[0]);
            if (addr !== "") {
                root._addrSeq[addr] = ++root._seq;
                delete root._clients[addr];
                root._recompute();
            }
            root._requery();
            return;
        }
        }
    }

    function beginReading(): void {
        root._runSeq = root._seq;
    }

    function applyReading(activeText: string, clientsText: string): bool {
        const cls = Rules.parseClients(clientsText);
        if (cls === null)
            return false;
        const newer = seq => seq !== undefined && seq > root._runSeq;
        const clients = {};
        for (let i = 0; i < cls.length; i++) {
            const c = cls[i];
            if (newer(root._addrSeq[c.address]))
                continue;
            clients[c.address] = c;
        }
        const actAddr = Rules.parseActive(activeText);
        if (!newer(root._activeSeq))
            root._active = actAddr;
        root._clients = clients;
        root._replayed = true;
        root._recompute();
        return true;
    }

    property var _matched: ({ active: false, mode: "", rank: 0, cls: "", ruleKey: "" })
    property string _simMode: ""
    property string _simWho: ""
    property bool _replayed: false
    property var _clients: ({})
    property string _active: ""
    property int _seq: 0
    property int _runSeq: 0
    property int _activeSeq: 0
    property var _addrSeq: ({})
    property bool _busy: false
    property bool _again: false
    readonly property string _mark: "@@QS_IDLE_CLASS_" + Math.floor(Math.random() * 1000000000) + "@@"

    function _clientList(): var {
        const out = [];
        for (const a in root._clients)
            out.push(root._clients[a]);
        return out;
    }

    function _recompute(): void {
        if (root.held)
            return;
        let next;
        if (root._simMode !== "") {
            const r = Rules.RANK[root._simMode];
            next = r !== undefined && r > 0
                ? { active: true, mode: root._simMode, rank: r, cls: root._simWho, ruleKey: "" }
                : { active: false, mode: "", rank: 0, cls: "", ruleKey: "" };
        } else {
            const useLive = root.live || root._replayed;
            const list = useLive ? root._clientList() : root.fakeWindows;
            const activeAddr = useLive ? root._active : root.fakeActiveAddress;
            next = Rules.match(root._parsedRules, list, activeAddr);
        }
        if (next.active !== root._matched.active || next.mode !== root._matched.mode
                || next.cls !== root._matched.cls || next.ruleKey !== root._matched.ruleKey)
            root._matched = next;
    }

    function _requery(): void {
        if (!root.watching || root.held)
            return;
        if (root._busy) {
            root._again = true;
            return;
        }
        debounce.restart();
    }

    function _run(): void {
        if (!root.watching || root.held)
            return;
        if (root._busy) {
            root._again = true;
            return;
        }
        if (reader.running) {
            debounce.restart();
            return;
        }
        root._busy = true;
        root.beginReading();
        reader.running = true;
    }

    function _readText(text: string): void {
        const parts = text.split(root._mark);
        if (parts.length >= 2)
            root.applyReading(parts[0], parts[1]);
        root._busy = false;
        if (root._again) {
            root._again = false;
            debounce.restart();
        }
    }

    on_ParsedRulesChanged: root._recompute()
    onFakeWindowsChanged: root._recompute()
    onFakeActiveAddressChanged: root._recompute()
    onHeldChanged: {
        if (!root.held) {
            root._recompute();
            if (root.watching)
                root._requery();
        }
    }
    onWatchingChanged: {
        if (!root.watching) {
            debounce.stop();
            root._clients = ({});
            root._active = "";
            root._busy = false;
            root._again = false;
            root._recompute();
        }
    }
    Component.onCompleted: root._recompute()

    Timer {
        id: debounce
        interval: 25
        onTriggered: root._run()
    }

    Timer {
        interval: root.pollMs
        repeat: true
        running: root.watching && !root.held
        onTriggered: root._requery()
    }

    Process {
        id: reader
        command: root.queryCommand
        stdout: StdioCollector {
            onStreamFinished: root._readText(this.text)
        }
        onExited: (exitCode, exitStatus) => {
            if (root._busy && exitCode !== 0) {
                root._busy = false;
                if (root._again) {
                    root._again = false;
                    debounce.restart();
                }
            }
        }
    }

    LazyLoader {
        active: root.watching
        component: Scope {
            Connections {
                target: Hyprland
                function onRawEvent(ev) {
                    root.handleEvent(ev.name, ev.data);
                }
            }
            Component.onCompleted: root._run()
        }
    }
}

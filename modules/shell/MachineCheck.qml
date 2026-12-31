pragma ComponentBehavior: Bound

import QtQuick

import "../common/system"

// =============================================================================
// MachineCheck.qml -- the shell's look at the machine as it starts: `lares doctor --json` brings the machine file up to date
// (tools/shell/lares-doctor.py has the rules), and other hardware than the last look found is ONE notification. One per shell.
//
//   live       a mock shell looks at nothing
//   inSight    the user can see the shell. Until then the news waits: a toast that comes under the lock may end in "5 notifications
//              while the screen was locked"
//   notifier   a DesktopNotifier-like: notify(key, spec)
// =============================================================================
Item {
    id: root

    property bool live: false
    property bool inSight: false
    property var notifier: null
    property var command: [RepoRoot.dir + "/tools/shell/lares", "doctor", "--json"]

    // { title, lines } not told yet
    property var _news: null
    onInSightChanged: root._tell()
    function _tell(): void {
        const n = root._news;
        if (!n || !root.inSight || !root.notifier)
            return;
        root._news = null;
        root.notifier.notify("machine", { title: n.title, body: n.lines.concat("What works now: lares doctor").join("\n"), icon: "\u{F04D9}" });     // md-stethoscope
    }

    Timer {
        id: look
        interval: 0
        running: root.live
        onTriggered: lane.run(root.command, res => root._looked(res))
    }
    ProcLane {
        id: lane
        timeoutMs: 30000
    }
    function _looked(res: var): void {
        let said = null;
        try {
            said = JSON.parse(res.out).look;
        } catch (e) {
            console.warn("MachineCheck: `lares doctor --json` gave no answer: " + (res.err.trim() || "exit " + res.code));
            return;
        }
        if (said.error !== "")
            console.warn("MachineCheck: the machine file cannot be written: " + said.error);
        Machine.reload();
        root._news = said.news;
        root._tell();
        // the first minute of a boot: this look does not count yet
        if (said.early > 0) {
            look.interval = said.early * 1000;
            look.start();
        }
    }
}

pragma ComponentBehavior: Bound

import QtQuick
import "../../common/components"
import "../../common/system"
import "PowerProfiles.js" as PP

// =============================================================================
// PowerProfilesClient.qml -- the profiles where the root helper has none to give: power-profiles-daemon switches them, for whoever sits at the
// machine and without a password. The members are HelperClient's, for the one thing the two share, so SiliconService takes either.
//
//   wanted                 the host needs it. Until then nothing is asked: the first call starts the daemon where it is installed
//   refresh()              ask again (the host's status beat): how a daemon that is installed later is found
//   ok / why / status      it answered and can set something / why not / PowerProfiles.parse's status
//   replaceApply(patch)    switch to patch.profile, `settleMs` after the last such call; ends in one `wrote`, HelperClient's
//   statusRead(status, fromWrite)      a read; one that began before a switch is thrown away
//
// Other programs' changes come from one `gdbus monitor`, which runs from the first answer on.
// =============================================================================
Item {
    id: root

    property string bus: "system"
    property bool wanted: false
    property int settleMs: 300
    property alias timeoutMs: lane.timeoutMs

    readonly property bool ok: root.wanted && root._status !== null
    readonly property string why: root._why
    readonly property var status: root._status
    readonly property bool applyPending: root._next !== null
    readonly property bool pending: root.applyPending || root._writing

    signal statusRead(var status, bool fromWrite)
    signal statusFailed(string why)
    signal wrote(var result)

    function refresh(): void {
        if (root._reading)
            root._again = true;
        else if (root.wanted && !root.pending)
            root._read(false, null);
    }

    function replaceApply(patch: var): void {
        root._next = { name: patch.profile, word: root._status.profileWords[patch.profile] };
        settle.restart();
    }

    // ---- Private ---------------------------------------------------------------
    property var _status: null
    property string _why: "power-profiles-daemon has not been asked yet"
    property var _next: null            // the switch that waits to be sent: { name, word (the daemon's) }
    property bool _writing: false
    property bool _reading: false
    property bool _again: false         // something changed while a read was out, which may be older than that
    property bool _met: false           // it has answered once

    onWantedChanged: {
        if (!root.wanted)
            root._status = null;        // it is not kept current from here on
        root.refresh();
    }
    Component.onCompleted: root.refresh()

    ProcLane { id: lane }

    Timer {
        id: settle
        interval: root.settleMs
        onTriggered: root._write()
    }

    // `done`: the switch this read ends, null for a plain one
    function _read(fromWrite: bool, done: var): void {
        root._reading = true;
        lane.run(PP.readArgv(root.bus), res => {
            root._reading = false;
            if (fromWrite || !root.pending)
                root._take(PP.parse(res), fromWrite, done);
            if (root._again) {
                root._again = false;
                root.refresh();
            }
        });
    }

    function _take(r: var, fromWrite: bool, done: var): void {
        root._why = r.ok ? "" : r.why;
        root._status = r.ok ? r.status : null;
        root._met = root._met || r.ok;
        if (r.ok)
            root.statusRead(r.status, fromWrite);
        else
            root.statusFailed(r.why);
        if (done)
            done(r);
    }

    function _write(): void {
        if (root._writing || root._next === null)
            return;
        const name = root._next.name, word = root._next.word;
        root._next = null;
        root._writing = true;
        lane.run(PP.setArgv(root.bus, word), res => {
            root._read(true, r => {
                root._writing = false;
                const refused = res.timedOut || res.code !== 0 ? PP.errorOf(res) : "";
                const got = r.ok ? r.status.values.profile : "";
                const why = refused !== "" ? refused : !r.ok ? r.why : got !== name ? "The profile reads back " + got + ", not " + name : "";
                root.wrote({ kind: "apply", zone: "cpu", patch: { profile: name }, ok: why === "", why: why });
                if (!settle.running)
                    root._write();
            });
        });
    }

    SupervisedStream {
        what: "PowerProfilesClient: the signal monitor"
        enabled: root.wanted && root._met
        command: PP.monitorArgv(root.bus)
        onLine: text => {
            const said = PP.monitorSays(text);
            if (said === "changed") {
                root.refresh();
            } else if (said === "lost") {
                root._status = null;
                root._why = "power-profiles-daemon is not running";
                root.statusFailed(root._why);
            }
        }
    }
}

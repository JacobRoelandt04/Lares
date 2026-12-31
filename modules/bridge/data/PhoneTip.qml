pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "../../common/components"
import "../../common/system"

// =============================================================================
// PhoneTip.qml -- a phone Lares has no drawing of is a plain one, and nobody finds the editor (mockups/phone.qml) by themselves. Bridge's popup on such a
// phone says so in ONE notification, at most once a day, until one of its two buttons is clicked.
//
//   service    the BridgeService: its current device, its designs and whether its popup is open
//   notifier   a DesktopNotifier-like: notify(key, spec), and the signal action(key, id)
// =============================================================================
Item {
    id: root
    visible: false

    property bool live: false
    property var service: null
    property var notifier: null
    property var command: [RepoRoot.dir + "/tools/shell/lares", "phone"]
    // a phone that has just come is plain until its name and its design are read
    property int settleMs: 3000

    readonly property var _plain: {
        const s = root.live && root.service && root.service.popupOpen ? root.service : null;
        const dev = s ? s.current : null;
        if (!dev || dev.type !== "phone" || dev.skin !== "generic" || !s.designs || s.designs.keyFor(dev, s.settings.devices) !== "")
            return null;
        // (somebody who wrote a skin for it in bridge.jsonc knows)
        return (s.settings.devices[dev.key] || s.settings.devices[dev.name] || {}).skin ? null : dev;
    }
    Timer {
        interval: root.settleMs
        running: root._plain !== null && !told.done
        onTriggered: {
            const today = Qt.formatDate(new Date(), "yyyy-MM-dd");
            if (told.day === today || !root.notifier)
                return;
            told.day = today;
            told.phone = root._plain.name;
            told.save();
            root.notifier.notify("draw", {
                title: "Draw your own phone",
                body: "Lares has no picture of " + told.phone + ". By hand: lares phone",
                actions: [{ id: "draw", label: "Draw it" }, { id: "never", label: "Not again" }]
            });
        }
    }
    Connections {
        target: root.notifier
        function onAction(key: string, id: string): void {
            if (key !== "draw")
                return;
            told.done = true;
            told.save();
            if (id === "draw")
                Quickshell.execDetached(root.command.concat([told.phone]));
        }
    }
    StateFile {
        id: told
        persist: root.live
        statePath: stateHome + "/bridge/phone-tip.json"
        property string day: ""
        property string phone: ""
        property bool done: false
        function toState(): var { return { day: told.day, phone: told.phone, done: told.done }; }
        function fromState(o: var): var {
            told.day = String(o.day || "");
            told.phone = String(o.phone || "");
            told.done = o.done === true;
            return true;
        }
    }
}

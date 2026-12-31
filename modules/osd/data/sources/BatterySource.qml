pragma ComponentBehavior: Bound

import QtQuick

// =============================================================================
// BatterySource.qml -- the battery crossing its low-charge line, or reaching
// full. The reader decides when (BatteryData's `batteryEvent`: "low" and "full",
// once per crossing); this only turns the event into a card.
// The card is drawn on the pack the charge limit leaves (`target`: the backend's
// `targetPercent`, 100 when it has none): full at 80 with the limit on, as the
// bar's track is.
//
//   signal request(var req)    one partial CONTRACT section 1 request
//
// `live: false` has no sysfs: simulate(event, percent) is the event.
// `backend` hands in the shell's ONE battery reader (a BatteryData). With none the feature is absent: unlike the other sources
// this one never builds its own (a battery's uevent is a call into the embedded controller), and a hosted one says so once in the
// log, because there it is a wiring fault.
// =============================================================================
Item {
    id: root

    property bool live: true
    property var backend: null

    signal request(var req)

    function _event(event, percent) {
        root.request({
            kind: "battery",
            key: "battery",
            source: "external",
            battery: { percent: Math.max(0, Math.min(100, Math.round(percent))), event: event,
                       target: root.backend && root.backend.targetPercent > 0 ? root.backend.targetPercent : 100 }
        });
    }

    function simulate(event, percent) {
        root._event(event, percent);
    }

    property bool shellHosted: false
    Component.onCompleted: {
        if (root.shellHosted && root.live && root.backend === null)
            console.warn("OsdService: shell-hosted but the battery source got no backend; it stays absent");
    }

    Connections {
        target: root.live ? root.backend : null
        ignoreUnknownSignals: true
        function onBatteryEvent(kind) {
            if (kind === "low" || kind === "full")
                root._event(kind, root.backend.percent);
        }
    }
}

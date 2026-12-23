pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland

// =============================================================================
// LtopWindows.qml -- pid -> window for ltop's app mode and icon column, from Quickshell's own Hyprland IPC (no hyprctl
// fork): the toplevels' `lastIpcObject` (pid, class, title, address), refreshed every 3 s while `wanted` (a popup shows
// the process list). `focus(address)` focuses a window (a click on an app's row). Made by LtopOwner and handed to the
// service as its `windowReader`.
// =============================================================================
QtObject {
    id: wr

    property bool wanted: false
    property var windows: ({})

    function read(): void {
        const out = {};
        const vals = Hyprland.toplevels.values;
        for (let i = 0; i < vals.length; i++) {
            const o = vals[i].lastIpcObject || {};
            if (o.pid > 0)
                out[o.pid] = { cls: String(o["class"] || ""), title: String(o.title || ""), address: String(o.address || "") };
        }
        wr.windows = out;
    }
    function focus(address: string): void {
        Hyprland.dispatch('hl.dsp.focus({ window = "address:' + address.replace(/[^0-9a-fA-Fx]/g, "") + '" })');
    }

    property Timer _poll: Timer {
        interval: 3000
        repeat: true
        triggeredOnStart: true
        running: wr.wanted
        onTriggered: Hyprland.refreshToplevels()
    }
    property Connections _seen: Connections {
        target: Hyprland.toplevels
        enabled: wr.wanted
        function onValuesChanged() {
            wr.read();
        }
    }
}

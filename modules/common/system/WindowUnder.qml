import QtQuick
import Quickshell.Io

// =============================================================================
// WindowUnder.qml -- "which window has the focus, now?", asked once as a popup is about to take the keyboard from it.
//
//     WindowUnder { id: under; onAnswered: w => owner.openOver(w) }     // under.ask()
//
// `answered(w)`: w is Hyprland's own record ({ address, class, title, fullscreen, ... }), or null: no window, or no answer.
// One `hyprctl -j activewindow` and not `Hyprland.activeToplevel`: one authoritative answer taken at the moment it matters, never a
// cached property. A question in flight is not asked again.
// =============================================================================
Item {
    id: root

    // no answer by then is "none" (0: it is waited for)
    property int timeoutMs: 0
    readonly property bool asking: query.running && (root.timeoutMs === 0 || giveUp.running)
    signal answered(w: var)

    function ask(): void {
        if (root.asking)
            return;
        // the last question was given up on and still hangs: another would hang behind it
        if (query.running) {
            root.answered(null);
            return;
        }
        query.running = true;
        if (root.timeoutMs > 0)
            giveUp.restart();
    }

    Process {
        id: query
        command: ["hyprctl", "activewindow", "-j"]
        // the collector's text is whole when its stream ends, which is not ordered against the exit
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.timeoutMs > 0 && !giveUp.running)
                    return;
                giveUp.stop();
                let w = null;
                try {
                    w = JSON.parse(this.text || "{}");
                } catch (e) {
                    w = null;
                }
                root.answered(w && typeof w.address === "string" && w.address !== "" ? w : null);
            }
        }
    }
    Timer {
        id: giveUp
        interval: root.timeoutMs
        onTriggered: root.answered(null)
    }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
// not used by name: a Quickshell built without one of them does not start the shell, and then this does not load either
import Quickshell.Hyprland
import Quickshell.Wayland
import "../common/components"
import "cursor"
import "scale"
import "scale/ScaleConfig.js" as ScaleConfig
import "../panorama/data/PanoramaModel.js" as PanoramaModel
import "ShellLayout.js" as Layout
import "."          // explicitly and LAST (ShellMain says why)

// =============================================================================
// ShellUnseen.qml -- the shell's body with nothing of it on a screen: what `lares doctor` loads to answer "does the shell start here".
//
// shell.qml takes it instead of ShellMain where LARES_UNSEEN is set, on Qt's offscreen platform: no compositor is needed and none hears of it.
// The services are the mocks, whatever SHELL_SERVICES says: no name on a bus, no sound, nothing written but under XDG_STATE_HOME, and no
// program but a `gdbus monitor` that listens to logind and ends with the shell. The frame is the real one, in a plain window, so every file of the shell, every type of Qt and of Quickshell and every
// module they import is loaded here as ShellMain does it. What it cannot try is the windows themselves (ShellScreen: Quickshell has no
// PanelWindow outside a compositor) and the live services.
//
// LARES_UNSEEN is the monitors as JSON, [{ name, width, height, scale }] ([] is fine): the frame gets the size of the first, and for
// each the console says how big the shell would be there (`LARES scale <name> <k>`, by the user's lares.jsonc where the caller has put a
// copy in the mock's config folder). Then come the two words of every start: `LARES ready screens=1` once a whole frame has gone through, and
// ShellServices' `LARES settled` once the popups a start builds ahead (ShellFrame.prewarmEntries) have each been made.
// =============================================================================
Scope {
    id: root

    // shell.qml sets these on whatever body it makes (ShellMain has what they are)
    property real startMs: 0
    property real buildMs: 0
    property real rootMs: 0
    function tellStart(): void {
        console.log("LARES start root=" + Math.round(root.rootMs) + " load=" + Math.round(root.buildMs - root.startMs));
    }

    readonly property var monitors: {
        try {
            const l = JSON.parse(Quickshell.env("LARES_UNSEEN"));
            return Array.isArray(l) ? l : [];
        } catch (e) {
            return [];
        }
    }
    readonly property var first: root.monitors[0] || { name: "unseen", width: 1920, height: 1080, scale: 1 }
    readonly property ShellFrame shown: frame.item as ShellFrame
    property bool told: false

    // Device px per design px, as ShellScale works it out for a live monitor.
    function scaleOn(m: var): real {
        const need = Layout.needed(shellServices.shellConfig.config, m.name);
        return ScaleConfig.configured(ShellScale.parsed, m.name, "frame", { width: m.width, height: m.height, scale: m.scale,
                                                                          need: need, cast: PanoramaModel.isCast(m.name) });
    }
    function tell(): void {
        if (root.told || !root.shown || !root.shown.whole)
            return;
        root.told = true;
        for (const m of root.monitors)
            console.info("LARES scale " + m.name + " " + Number(root.scaleOn(m).toFixed(3)));
        console.info("LARES ready screens=1");
    }

    ShellServices {
        id: shellServices
        mode: "mock"
        windowless: true
    }
    FloatingWindow {
        implicitWidth: root.first.width
        implicitHeight: root.first.height
        visible: true

        ScaleRoot {
            id: scaled
            factor: shellServices.ready ? root.scaleOn(root.first) : 1
            hostWidth: root.first.width
            hostHeight: root.first.height

            Loader {
                id: frame
                anchors.fill: parent
                active: shellServices.ready
                sourceComponent: Component {
                    ShellFrame {
                        services: shellServices
                        screenName: root.first.name
                        frameScale: scaled.factor
                        prewarmQuietMs: 0       // no pointer to wait for
                    }
                }
            }
        }
        CursorCover {
            anchors.fill: parent
        }
        Connections {
            target: frame.Window.window
            function onFrameSwapped() {
                root.tell();
            }
        }
    }
}

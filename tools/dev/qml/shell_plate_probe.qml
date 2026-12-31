//@ pragma Env QSG_DISTANCEFIELD_ANTIALIASING=gray
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/components"
import "modules/common/theme"
import "modules/shell"

// =============================================================================
// shell_plate_probe.qml -- a real floating popup (the shell's frame with its bars hidden, mock services) and, under it, a ShellPlate of the
// same size on the same ground, offscreen. Run by tools/dev/shell_plate_probe.sh, which compares the two edges pixel for pixel.
// K = device px per frame px, RATIO = the popups' ratio (the plate stands under the same one). OUT = the picture. Prints
// `SHP boxes <popup x y w h> <plate y>` in device px. Without OUT (a bare smoke load) it quits at once.
// =============================================================================
ShellRoot {
    id: root

    readonly property string out: Quickshell.env("OUT") || ""
    readonly property real k: Number(Quickshell.env("K") || "1")
    readonly property real ratio: Number(Quickshell.env("RATIO") || "1")
    readonly property var frame: ld.item

    FloatingWindow {
        id: win
        implicitWidth: Math.ceil(1300 * root.k)
        implicitHeight: Math.ceil(720 * root.k)
        visible: root.out !== ""
        color: "#6E90B0"
        ShellServices {
            id: mock
            mode: "mock"
            windowless: true
        }
        Item {
            id: stage
            width: win.width
            height: win.height
            Rectangle {
                anchors.fill: parent
                color: "#6E90B0"
            }
            Item {
                id: scaled
                width: 1300
                height: 720
                scale: root.k
                transformOrigin: Item.TopLeft
                Loader {
                    id: ld
                    anchors.fill: parent
                    active: root.out !== "" && mock.ready
                    sourceComponent: Component {
                        ShellFrame {
                            services: mock
                            screenName: "eDP-1"
                            renderScale: root.k
                            popupRatio: root.ratio
                        }
                    }
                }
                Item {
                    id: under
                    visible: false
                    scale: root.ratio
                    transformOrigin: Item.TopLeft
                    ShellPlate {
                        id: plate
                        ratio: root.ratio
                    }
                }
            }
        }
    }

    // "" -> "hide" -> "open" -> "shot"
    property string _ph: ""
    property int _n: 0
    Timer {
        interval: 100
        repeat: true
        running: root.out !== ""
        onTriggered: {
            const f = root.frame;
            if (!f || !f.ready)
                return;
            root._n++;
            const p = f.engine.thePopup;
            if (root._ph === "") {
                mock.focus.setFocused("eDP-1");
                mock.barsShown = false;
                root._ph = "hide";
            } else if (root._ph === "hide" && f.hideT >= 1) {
                f.owners.weather.toggle();
                root._ph = "open";
                root._n = 0;
            } else if (root._ph === "open" && p.phase === "open" && root._n > 15) {
                // a whole number of device px lower at 1.25 as well
                const dy = Math.ceil((p.popH + 60) / 4) * 4;
                under.x = p.popX;
                under.y = p.popY + dy;
                plate.width = p.popW / root.ratio;
                plate.height = p.popH / root.ratio;
                under.visible = true;
                console.log("SHP boxes " + [p.popX, p.popY, p.popW, p.popH, under.y].map(v => v * root.k).join(" "));
                root._ph = "shot";
                root._n = 0;
            } else if (root._ph === "shot" && root._n === 5) {
                stage.grabToImage(r => {
                    r.saveToFile(root.out);
                    console.log("SHP done");
                    Qt.quit();
                });
            }
        }
    }
    Component.onCompleted: {
        if (root.out === "")
            Qt.callLater(Qt.quit);
    }
}

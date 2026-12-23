//@ pragma Env QSG_DISTANCEFIELD_ANTIALIASING=gray
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "modules/windowtray"

// =============================================================================
// title_fade_probe.qml -- a cut window title's end fade covers what its clip lets through, to the device pixel.
// (feedback/window+tray.md "Truncation fadout can sometimes misalign": the last stroke of an `n` stood unfaded past the
// fade's end.) Runner: tools/dev/title_fade_probe.sh; the judge is tools/dev/title_fade.py.
//
// A TextMorph cut at `maxWidth` (the bar's 360, a long title, MAGENTA ink on a dark ground) stands in a cell at each of
// PHASES sub-pixel x phases under the frame scale SCALE. Prints one CELL line per cell (the title's right end in the
// window's DEVICE px), then grabs the window to OUT and prints SAVED.
//
// Env: SCALE (1.25), PHASES (count, 64), FONT (Audiowide), TEXT, OUT, MODE (grab: one PNG of the content to OUT, offscreen |
// hold: a real window in the nested Hyprland, prints READY and stays for the runner's shot; a green 8 x 8 square in the
// window's corner is the shot's origin). A bare smoke (no OUT, MODE grab) quits at once.
// =============================================================================
Scope {
    id: root
    readonly property real frameScale: Number(Quickshell.env("SCALE") || "1.25")
    readonly property int phases: Number(Quickshell.env("PHASES") || "64")
    readonly property string outPath: Quickshell.env("OUT") || ""
    readonly property string mode: Quickshell.env("MODE") || "grab"
    readonly property bool bare: root.mode === "grab" && root.outPath === ""
    readonly property string fontName: Quickshell.env("FONT") || "Audiowide"
    readonly property string title: Quickshell.env("TEXT") || "laptop_btrfs_luks2_uki_execution_plan.md and more words to cut"
    readonly property real cellW: 400
    readonly property real cellH: 28
    readonly property color ground: "#0d1828"

    FloatingWindow {
        id: win
        implicitWidth: Math.ceil(root.cellW * root.frameScale) + 8
        implicitHeight: Math.ceil(root.cellH * root.frameScale * root.phases) + 16
        color: root.ground
        Item {
            id: body
            width: win.width
            height: win.height
            Rectangle {
                width: 8
                height: 8
                color: "#00ff00"
            }
            Repeater {
                id: rep
                model: root.phases
                delegate: Item {
                    id: cell
                    required property int index
                    readonly property real phase: cell.index / root.phases
                    x: 0
                    y: 8 + cell.index * root.cellH * root.frameScale
                    width: root.cellW
                    height: root.cellH
                    scale: root.frameScale
                    transformOrigin: Item.TopLeft
                    readonly property alias morph: tm
                    TextMorph {
                        id: tm
                        // a whole design px plus the phase in DEVICE px (the frame's scale and the window's ratio): the right end
                        // then walks every 1/PHASES of a device px, ties on a half pixel included
                        x: 10 + cell.phase / (root.frameScale * (win.devicePixelRatio || 1))
                        y: 6
                        text: root.title
                        key: "k"
                        fontFamily: root.fontName
                        pixelSize: 13
                        bold: true
                        color: "#ff00ff"
                        maxWidth: 360
                        endFade: 24
                        ground: root.ground
                        renderScale: root.frameScale * (win.devicePixelRatio || 1)
                    }
                }
            }
        }
    }

    Timer {
        interval: 0
        running: root.bare
        onTriggered: {
            console.log("TITLE_FADE bare run (no OUT): nothing to judge");
            Qt.quit();
        }
    }
    Timer {
        interval: 1500
        running: !root.bare
        onTriggered: {
            const dpr = win.devicePixelRatio || 1;
            for (let i = 0; i < rep.count; i++) {
                const c = rep.itemAt(i), t = c.morph; // qmllint disable missing-property
                const a = t.mapToItem(body, 0, 0), b = t.mapToItem(body, t.width, t.height);
                let band = null;
                for (let k = 0; k < t.children.length; k++)
                    if (t.children[k].objectName === "endFadeBand")
                        band = t.children[k];
                const be = band ? band.mapToItem(body, band.width, 0).x * dpr : -1;
                // qmllint disable missing-property
                console.log("CELL " + JSON.stringify({ i: i, phase: c.phase, dpr: dpr, x0: a.x * dpr, y0: a.y * dpr, x1: b.x * dpr, y1: b.y * dpr,
                    bandEnd: be, bandOn: !!band && band.visible && band.opacity > 0.99, truncated: t.truncated }));
                // qmllint enable missing-property
            }
            console.log("READY");
            if (root.mode !== "grab")
                return;
            body.grabToImage(r => {
                r.saveToFile(root.outPath);
                console.log("SAVED " + root.outPath);
                quit.start();
            });
        }
    }
    Timer {
        id: quit
        interval: 0
        onTriggered: Qt.quit()
    }
}

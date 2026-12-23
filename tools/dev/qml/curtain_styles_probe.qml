pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "modules/shell/CurtainFade.js" as CurtainFade

// =============================================================================
// tools/dev/qml/curtain_styles_probe.qml -- the renderer of tools/dev/curtain_styles_probe.sh (read that header first). It draws a list of JOBS
// (env JOBS: a JSON file) with the curtain's real shaders and saves one PNG of each; tools/dev/curtain_styles.py judges the pictures.
//
// A job: { id, kind, out, style, w, h, ox, oy, seed, soft, shader, frag?, ps?, rects? }
//   kind "grid"    one cell per progress of `ps` (w x h each, five to a row), the old picture under the shader
//   kind "rects"   for each rect [x0, y0, x1, y1] two cells (progress a - eps and b + eps of CurtainFade.bounds), drawn by the LIVE shader at
//                  the rect's own place in the window: the rects check (localFade against the shader)
//   kind "pic"     the picture alone (`dark` false: the old one the shaders cut, true: the new one under it in the filmstrip)
//   shader         "standalone" (curtain_<style>.frag) | "live" (curtain_ghost.frag: the include the live curtain's three halves share) | "variant" (curtain_ghost_<style>.frag: the one-style pack the shell loads)
//   frag           an absolute path of a pack to draw instead (the compile-cost measurement)
// Prints `CSP RECTS <id> <json>` (each rect's a, b and whether its two states were drawn), `CSP SAVED <id> <ms>` and `CSP DONE`.
// =============================================================================
Scope {
    id: root

    property var jobs: []
    property int idx: -1
    property var job: null
    property var cells: []
    property real jobStart: 0
    readonly property string shaderDir: "file://" + Quickshell.shellDir + "/modules/common/components/shaders/"

    FileView {
        id: jobFile
        path: Quickshell.env("JOBS") || ""
        blockLoading: true
        printErrors: false
    }

    function cellsOf(j: var): var {
        const out = [];
        if (j.kind === "grid") {
            for (let i = 0; i < j.ps.length; i++)
                out.push({ p: j.ps[i], x: (i % 5) * j.w, y: Math.floor(i / 5) * j.h, w: j.w, h: j.h, px: 0, py: 0 });
        } else if (j.kind === "rects") {
            const meta = [];
            for (let k = 0; k < j.rects.length; k++) {
                const r = j.rects[k];
                const ab = CurtainFade.bounds(j.style, j.w, j.h, j.ox, j.oy, j.soft, r[0], r[1], r[2], r[3]);
                const eps = 0.004;
                const lowOk = ab[0] - eps >= 0, highOk = ab[1] + eps <= 1;
                meta.push({ a: ab[0], b: ab[1], lowOk: lowOk, highOk: highOk });
                for (let s = 0; s < 2; s++) {
                    const n = 2 * k + s;
                    const ok = s === 0 ? lowOk : highOk;
                    out.push({ p: ok ? (s === 0 ? ab[0] - eps : ab[1] + eps) : -1, x: (n % 8) * 260, y: Math.floor(n / 8) * 260, w: r[2] - r[0], h: r[3] - r[1], px: r[0], py: r[1] });
                }
            }
            console.log("CSP RECTS " + j.id + " " + JSON.stringify(meta));
        } else {
            out.push({ p: 0, x: 0, y: 0, w: j.w, h: j.h, px: 0, py: 0 });
        }
        return out;
    }

    function next(): void {
        root.idx++;
        if (root.idx >= root.jobs.length) {
            console.log("CSP DONE");
            quitT.start();
            return;
        }
        const j = root.jobs[root.idx];
        root.jobStart = Date.now();
        root.job = j;
        root.cells = root.cellsOf(j);
        root.swaps = 0;
        grabT.restart();
    }

    property int swaps: 0
    // the sheet's size: every cell's far corner
    readonly property size extent: {
        let w = 1, h = 1;
        for (let i = 0; i < root.cells.length; i++) {
            w = Math.max(w, root.cells[i].x + root.cells[i].w);
            h = Math.max(h, root.cells[i].y + root.cells[i].h);
        }
        return Qt.size(w, h);
    }

    Component.onCompleted: {
        const t = jobFile.text();
        try {
            root.jobs = JSON.parse(t);
        } catch (e) {
            console.log("CSP FAIL jobs unreadable: " + e);
        }
        Qt.callLater(root.next);
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 400
        implicitHeight: 300
        color: "black"

        Connections {
            target: win.contentItem.Window.window
            function onFrameSwapped() {
                root.swaps++;
            }
        }

        // The pictures (old, new) are generated, never the user's wallpaper.
        component Picture: Item {
            id: pic
            property bool dark: false
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: pic.dark ? "#1B2A3A" : "#F4EFE6" }
                    GradientStop { position: 1.0; color: pic.dark ? "#0E1822" : "#D9E4F2" }
                }
            }
            Repeater {
                model: 24 * 14
                Rectangle {
                    id: blk
                    required property int index
                    readonly property int cx: blk.index % 24
                    readonly property int cy: Math.floor(blk.index / 24)
                    readonly property real hh: ((blk.cx * 7 + blk.cy * 13) % 17) / 17
                    visible: (blk.cx * 5 + blk.cy * 3) % 4 !== 0
                    x: blk.cx * pic.width / 24 + 3
                    y: blk.cy * pic.height / 14 + 3
                    width: pic.width / 24 - 6
                    height: pic.height / 14 - 6
                    radius: 3
                    color: Qt.hsla(blk.hh, pic.dark ? 0.55 : 0.5, pic.dark ? 0.34 : 0.7, 1)
                }
            }
            Rectangle {
                x: pic.width * 0.25
                y: pic.height * 0.3
                width: pic.width * 0.5
                height: pic.height * 0.4
                radius: 18
                color: pic.dark ? "#22364B" : "#FBF8F1"
                border.width: 3
                border.color: pic.dark ? "#4FB3BF" : "#E07A5F"
            }
        }

        Picture {
            id: picOld
            width: root.job ? root.job.w : 640
            height: root.job ? root.job.h : 360
            dark: false
        }
        ShaderEffectSource {
            id: oldTex
            sourceItem: picOld
            hideSource: true
            live: true
            visible: false
            textureSize: Qt.size(Math.max(1, picOld.width), Math.max(1, picOld.height))
        }

        // The sheet: what is grabbed. It stands transparent, so a grab's alpha is the shader's coverage.
        Item {
            id: sheet
            width: root.extent.width
            height: root.extent.height

            Picture {
                visible: root.job !== null && root.job.kind === "pic"
                width: root.job ? root.job.w : 1
                height: root.job ? root.job.h : 1
                dark: root.job !== null && root.job.dark === true
            }
            Repeater {
                model: root.job && root.job.kind !== "pic" ? root.cells : []
                ShaderEffect {
                    id: fx
                    required property var modelData
                    readonly property var jb: root.job
                    visible: fx.modelData.p >= 0
                    x: fx.modelData.x
                    y: fx.modelData.y
                    width: fx.modelData.w
                    height: fx.modelData.h
                    property var src: oldTex
                    property var source: oldTex
                    property vector2d size: Qt.vector2d(fx.jb.w, fx.jb.h)
                    property vector2d origin: Qt.vector2d(fx.jb.ox, fx.jb.oy)
                    property real progress: fx.modelData.p
                    property real soft: fx.jb.soft
                    property real seed: fx.jb.seed
                    property real style: CurtainFade.styleIndex(fx.jb.style)
                    property vector4d place: Qt.vector4d(fx.modelData.px, fx.modelData.py, fx.modelData.w, fx.modelData.h)
                    fragmentShader: fx.jb.frag ? "file://" + fx.jb.frag
                        : root.shaderDir + (fx.jb.shader === "live" ? "curtain_ghost" : fx.jb.shader === "variant" ? "curtain_ghost_" + fx.jb.style : "curtain_" + fx.jb.style) + ".frag.qsb"
                }
            }
        }
    }

    // wait for the effects to have been drawn (four presented frames, at most 360 ms: an offscreen window presents only what changed), then grab
    Timer {
        id: grabT
        interval: 60
        repeat: true
        property int waited: 0
        onTriggered: {
            waited += interval;
            if (root.swaps < 4 && waited < 360)
                return;
            waited = 0;
            stop();
            const j = root.job;
            sheet.grabToImage(r => {
                r.saveToFile(j.out);
                console.log("CSP SAVED " + j.id + " " + (Date.now() - root.jobStart));
                root.next();
            });
        }
    }
    Timer {
        id: quitT
        interval: 0
        onTriggered: Qt.quit()
    }
}

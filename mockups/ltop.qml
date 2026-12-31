pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import Quickshell

import "modules/common/mockup"
import "modules/common/theme"
import "modules/ltop"
import "modules/ltop/data"

// =============================================================================
// mockups/ltop.qml -- ltop, the system monitor (docs/ltop.md), on the stage as it goes into the bar's popup, fed by
// LtopMock (a synthetic laptop: 16 cores, an iGPU, a sleeping dGPU, an NPU, ~30 processes with windows). The live
// daemon is behind the Run tab's two clicks (it only reads: ltopd sends a signal only after the confirm).
//
//   LTOP_SCENE=<words>   a scripted state for grabs: any of tree apps filter help confirm signals detail dots blocks
//                        single noinvert proconly boxes gpuawake select options iomode paused nocmd cmd pending nocores
//                        (space separated)
//   LTOP_SIZE=<w>x<h>    the popup's size (default 880x864, btop's)
//   SHEET_GRAB=<png>     the stage alone (MockupWindow)
// =============================================================================
MockupWindow {
    id: win

    moduleId: "ltop"
    title: "ltop"
    content: stageRow
    target: pop

    lists: ({
            layoutParams: win.layoutParams
        })
    tabDefs: [
        {
            name: "Run",
            page: runPage
        },
        {
            name: "Layout",
            lists: ["layoutParams"]
        }
    ]

    LtopService {
        id: svc
        mock: !win.liveOn
        live: win.liveOn
        config: win.cfg
        // ltop is open here, with no owner to say so
        Component.onCompleted: svc.holdRate()
    }
    property bool liveOn: false
    property bool liveArmed: false

    property var cfg: ({
            graphSymbol: "smooth",
            cpu: { graphUpper: "total", graphLower: "total", invertLower: true, singleGraph: false },
            gpu: { graphUpper: "util", graphLower: "util", invertLower: true, singleGraph: false }
        })

    // The popup, and its detail beside it while open: the engine slides it out of the popup's end (docs/contracts/
    // gooey_engine.md, the secondary); here it stands on its own surface, flush, so its content can be judged.
    readonly property Item detail: detailLoader.item as Item
    Item {
        id: stageRow
        implicitWidth: pop.implicitWidth + (win.detail ? win.detail.implicitWidth : 0)
        implicitHeight: Math.max(pop.implicitHeight, win.detail ? win.detail.implicitHeight : 0)
        LtopPopup {
            id: pop
            width: implicitWidth
            height: implicitHeight
            service: svc
            config: win.cfg
            savedSize: {
                const z = (Quickshell.env("LTOP_SIZE") || "880x864").split("x");
                return { w: Number(z[0]) || 880, h: Number(z[1]) || 864, shift: 0 };
            }
        }
        Rectangle {
            visible: !!win.detail
            x: pop.implicitWidth
            y: Math.round(Math.max(0, Math.min(stageRow.implicitHeight - height, pop.secondaryAnchor.y - height / 2)))
            width: win.detail ? win.detail.implicitWidth : 0
            height: win.detail ? win.detail.implicitHeight : 0
            color: Theme.surface
            Loader {
                id: detailLoader
                active: pop.secondaryOpen
                sourceComponent: pop.secondaryComponent
            }
            // the engine hands the secondary's root the key it shows (GooeyEngine: `it.secondaryKey = S.key`): the same here
            Binding {
                target: detailLoader.item
                property: "secondaryKey"
                value: pop.secondaryKey
                when: !!detailLoader.item
            }
        }
    }

    // ---- scripted states (LTOP_SCENE) ------------------------------------------------------------------------------------
    readonly property var scene: (Quickshell.env("LTOP_SCENE") || "").split(/[ ,]+/).filter(x => x !== "")
    function has(w) {
        return win.scene.indexOf(w) >= 0;
    }
    Timer {
        // after the mock's history and first process rows have landed
        interval: 600
        running: win.scene.length > 0
        onTriggered: {
            const c = JSON.parse(JSON.stringify(win.cfg));
            if (win.has("dots"))
                c.graphSymbol = "dots";
            if (win.has("blocks"))
                c.graphSymbol = "blocks";
            if (win.has("single"))
                c.cpu.singleGraph = c.gpu.singleGraph = true;
            if (win.has("noinvert"))
                c.cpu.invertLower = c.gpu.invertLower = false;
            win.cfg = c;
            if (win.has("gpuawake"))
                svc.mockDgpuAwake = true;
            if (win.has("proconly"))
                pop.shown = ["proc"];
            for (const one of ["cpu", "mem", "net", "disks", "gpu"])
                if (win.has("only" + one))
                    pop.shown = [one];
            if (win.has("boxes"))
                pop.shown = ["cpu", "gpu", "mem", "net", "sensors", "disks", "npu"];
            if (win.has("tree"))
                pop.act("tree", "");
            if (win.has("apps"))
                pop.act("apps", "");
            if (win.has("filter")) {
                pop.act("filter", "");
                for (const ch of "fire")
                    pop.act("filter-type", ch);
            }
            if (win.has("select") || win.has("confirm") || win.has("signals") || win.has("detail")) {
                pop.act("select-home", "");
                pop.act("select-down", "");
                pop.act("select-down", "");
            }
            if (win.has("confirm"))
                pop.act("terminate", "");
            if (win.has("signals"))
                pop.act("signals", "");
            if (win.has("help"))
                pop.act("help", "");
            if (win.has("iomode"))
                pop.act("io-mode", "");
            if (win.has("paused"))
                pop.act("pause", "");
            if (win.has("cmd") && pop.procCols.indexOf("cmd") < 0)
                pop.toggleColumn("cmd");
            if (win.has("options"))
                pop.act("options", "");
            // the list before its first scan landed (the skeleton)
            if (win.has("pending"))
                pop._listReady = false;
            if (win.has("nocores"))
                pop.act("core-graphs", "");
            if (win.has("detail"))
                pop.act("detail", "");
            if (win.has("resizebench"))
                benchTimer.start();
        }
    }
    // resizebench: a drag's path (liveSize, as PopupEdgeResize sets it) stepped 4 px a step from 760 to 1400 wide and
    // back, one step a frame. Prints the synchronous cost of each step (the bindings' cascade, in ms) and, once done,
    // LTOP_BENCH median / p90 / max; the render split is Qt's own (QSG_RENDER_TIMING=1, read by the runner).
    property int _bi: 0
    property var _bms: []
    Timer {
        id: benchTimer
        interval: 16
        repeat: true
        onTriggered: {
            const n = 160;
            if (win._bi >= 2 * n) {
                benchTimer.stop();
                const a = win._bms.slice().sort((x, y) => x - y);
                console.log("LTOP_BENCH steps " + a.length + " median " + a[Math.floor(a.length / 2)] + " p90 " + a[Math.floor(a.length * 0.9)] + " max " + a[a.length - 1] + " sum " + a.reduce((x, y) => x + y, 0));
                Qt.callLater(Qt.quit);
                return;
            }
            const k = win._bi < n ? win._bi : 2 * n - win._bi;
            const t0 = Date.now();
            pop.liveSize = { w: 760 + 4 * k, h: 700 + 2 * k, shift: 0 };
            pop.forceActiveFocus();
            void pop.implicitWidth;
            win._bms.push(Date.now() - t0);
            win._bi++;
        }
    }

    pages: [
        MockupPage {
            id: runPage

            TipGroup {
                title: "Scenarios"
                blurb: "The mock daemon's world, and the view's modes."
            }
            TipRow {
                tip: "How busy the mock machine is: every core, the temperatures and the battery's draw follow it."
                Layout.fillWidth: true
                Label {
                    text: "load"
                }
                Slider {
                    Layout.fillWidth: true
                    from: 0
                    to: 1
                    value: 0.35
                    onMoved: svc.mockLoad = value
                }
            }
            TipRow {
                tip: "The view's three modes: btop's flat list and tree, and ltop's one row per app."
                Layout.fillWidth: true
                spacing: 6
                Button {
                    text: "flat"
                    onClicked: pop.mode = "flat"
                }
                Button {
                    text: "tree"
                    onClicked: pop.mode = "tree"
                }
                Button {
                    text: "apps"
                    onClicked: pop.mode = "apps"
                }
                Button {
                    text: "help"
                    onClicked: pop.act("help", "")
                }
            }
            TipRow {
                tip: "graphSymbol in config/ltop.jsonc: smooth (filled curves), dots (btop's braille) or blocks."
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: ["smooth", "dots", "blocks"]
                    delegate: Button {
                        required property string modelData
                        text: modelData
                        onClicked: {
                            const c = JSON.parse(JSON.stringify(win.cfg));
                            c.graphSymbol = modelData;
                            win.cfg = c;
                        }
                    }
                }
            }
            TipRow {
                tip: "invertLower and singleGraph (cpu and gpu): the lower half hangs from the middle line (the user's look), or one graph over the whole box."
                Layout.fillWidth: true
                CheckBox {
                    text: "invert lower"
                    checked: true
                    onToggled: {
                        const c = JSON.parse(JSON.stringify(win.cfg));
                        c.cpu.invertLower = c.gpu.invertLower = checked;
                        win.cfg = c;
                    }
                }
                CheckBox {
                    text: "single graph"
                    onToggled: {
                        const c = JSON.parse(JSON.stringify(win.cfg));
                        c.cpu.singleGraph = c.gpu.singleGraph = checked;
                        win.cfg = c;
                    }
                }
            }

            TipGroup {
                title: "Live"
                blurb: "The real ltopd on /run/lares/ltop.sock (installed by lares setup). Two clicks: arm, then connect."
            }
            TipRow {
                tip: "Reads the machine through the real daemon. Nothing is sent to a process unless you confirm a signal."
                Layout.fillWidth: true
                Button {
                    text: win.liveArmed ? "Connect" : "Arm live"
                    enabled: !win.liveOn
                    onClicked: win.liveArmed ? win.liveOn = true : win.liveArmed = true
                }
                Button {
                    text: "Back to the mock"
                    enabled: win.liveOn || win.liveArmed
                    onClicked: {
                        win.liveOn = false;
                        win.liveArmed = false;
                    }
                }
            }

            TipGroup {
                title: "State"
                blurb: "What the content believes right now."
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "daemon " + svc.status + "   history " + svc.histLen + "   rows " + pop.rows.length + "   mode " + pop.mode + "   boxes " + pop.shown.join(" ") + "   size " + pop.implicitWidth + " x " + pop.implicitHeight
                color: "#8A8A8C"
            }
        }
    ]

    readonly property var layoutParams: [
        {
            label: "padding",
            prop: "pad",
            group: "Layout",
            blurb: "The popup's frame around the boxes.",
            tip: "Space between the popup's edge and its boxes. 12 is the shell's popup padding on every side.",
            val: 12,
            from: 4,
            to: 24,
            step: 1
        },
        {
            label: "box hue",
            prop: "boxHueShare",
            group: "Layout",
            tip: "How much of its colour each box's carved shadow carries (btop's coloured boxes, kept subtle). 0 is the plain material, 1 the hue itself; 0.4 reads as a tint on both grounds. The shipped value is config/ltop.jsonc `boxHues`.",
            val: 0.4,
            from: 0,
            to: 1,
            step: 0.05
        }
    ]
}

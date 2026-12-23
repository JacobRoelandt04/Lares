pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import "modules/common/components"
import "modules/common/mockup"
import "modules/common/theme"
import "ltop_style" as S
import "ltop_style/FakeData.js" as D

// =============================================================================
// mockups/ltop_style_skeuo.qml -- ltop, STYLE STILL 2 of 2: the skeuomorphic look, "the
// instrument rack". A low-effort still for choosing a direction (feedback/general.md, "Visuals"):
// fixed fake numbers, no collector, no clock. The popup is one carved instrument panel:
//   cpu      a chart recorder (a carved paper well, the trace engraved into it, a stylus riding the
//            live edge) beside a bank of carved grooves, one per core, each lit to its load
//   memory   carved tube gauges with engraved ticks; disks as carved rings (CarvedRing)
//   sensors  round needle gauges, the needle and its hub standing proud
//   net      two small strip recorders, down and up
//   gpu/npu  segment meters: a row of carved cells, lit from the left
//   proc     a carved ledger, engraved hairlines between rows, the selected row a raised tab
// Same 860 x 720 as the dense still, so the density cost shows side by side.
// The other look: mockups/ltop_style_dense.qml.
// =============================================================================
MockupWindow {
    id: win

    moduleId: "ltop_style_skeuo"
    title: "ltop style: instrument rack"
    content: rack
    target: rack

    lists: ({
            rackParams: win.rackParams
        })
    tabDefs: [
        {
            name: "Run",
            page: runPage
        },
        {
            name: "Rack",
            lists: ["rackParams"]
        }
    ]

    Item {
        id: rack

        implicitWidth: 860
        implicitHeight: 720

        property real grooveWidth: 14
        readonly property real gap: 12
        readonly property int selected: 3

        function mix(a: color, b: color, f: real): color {
            return Qt.rgba(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, 1);
        }
        function grad(v: real): color {
            return v < 0.5 ? rack.mix(Theme.ok, Theme.warn, v * 2) : rack.mix(Theme.warn, Theme.error, (v - 0.5) * 2);
        }

        // ---- the parts --------------------------------------------------------------------------
        // A panel: a carved plate the instruments are set into, its name engraved at the top left.
        component Panel: Item {
            id: pnl
            property string name: ""
            default property alias body: pin.data
            ShadowBox {
                anchors.fill: parent
                baseRadius: 14
                surfaceColor: Theme.surface
                backgroundColor: Theme.panelSunk
                shadowColor: Theme.border
                bevelColor: Theme.bevel
                bevelWidth: 1
                shadowWidth: 3
            }
            Engraved {
                x: 14
                y: 9
                text: pnl.name
                size: 10
            }
            Item {
                id: pin
                anchors.fill: parent
                anchors.margins: 12
                anchors.topMargin: 26
            }
        }
        // Text cut into the plate: a light lip under a dark letter.
        component Engraved: Item {
            id: eg
            property string text: ""
            property real size: 11
            property string family: "Audiowide"
            property color ink: Theme.textMuted
            implicitWidth: et.implicitWidth
            implicitHeight: et.implicitHeight
            Text {
                x: 0
                y: 1
                text: eg.text
                font.family: eg.family
                font.pixelSize: eg.size
                color: Theme.bevel
            }
            Text {
                id: et
                text: eg.text
                font.family: eg.family
                font.pixelSize: eg.size
                color: eg.ink
            }
        }
        // A round needle gauge: carved dial, engraved ticks over 240 degrees, needle and hub raised.
        component Gauge: Item {
            id: gg
            property real value: 0.5
            property string label: ""
            property string figure: ""
            width: 74
            height: 82
            readonly property real d: 64
            ShadowBox {
                id: dial
                x: (gg.width - gg.d) / 2
                width: gg.d
                height: gg.d
                baseRadius: gg.d / 2
                surfaceColor: Theme.panelSunk
                backgroundColor: Theme.listBox
                shadowColor: Theme.border
                bevelColor: Theme.bevel
                bevelWidth: 1
                shadowWidth: 3
                Repeater {
                    model: 13
                    delegate: Rectangle {
                        id: tk
                        required property int index
                        readonly property real a: -120 + tk.index * 20
                        width: 1.5
                        height: tk.index % 3 === 0 ? 7 : 4
                        x: gg.d / 2 - width / 2
                        y: 5
                        color: tk.index >= 10 ? Theme.error : Theme.textFaint
                        transform: Rotation {
                            origin.x: tk.width / 2
                            origin.y: gg.d / 2 - 5
                            angle: tk.a
                        }
                    }
                }
                // The needle's shadow, then the needle: a raised blade.
                Rectangle {
                    width: 3
                    height: gg.d / 2 - 9
                    radius: 1.5
                    x: gg.d / 2 - 1.5 + 1.5
                    y: 9 + 2
                    color: Qt.rgba(Theme.shadowDeep.r, Theme.shadowDeep.g, Theme.shadowDeep.b, 0.55)
                    transform: Rotation {
                        origin.x: 1.5
                        origin.y: gg.d / 2 - 9
                        angle: -120 + 240 * gg.value
                    }
                }
                Rectangle {
                    width: 3
                    height: gg.d / 2 - 9
                    radius: 1.5
                    x: gg.d / 2 - 1.5
                    y: 9
                    color: rack.grad(gg.value)
                    transform: Rotation {
                        origin.x: 1.5
                        origin.y: gg.d / 2 - 9
                        angle: -120 + 240 * gg.value
                    }
                }
                ShadowBox {
                    raised: true
                    x: gg.d / 2 - 6
                    y: gg.d / 2 - 6
                    width: 12
                    height: 12
                    baseRadius: 6
                    surfaceColor: Theme.listBox
                    backgroundColor: Theme.surface
                    shadowColor: Theme.border
                    bevelColor: Theme.bevel
                    bevelWidth: 1
                    shadowWidth: 2
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: gg.d - 20
                    text: gg.figure
                    font.family: "Audiowide"
                    font.pixelSize: 9
                    color: Theme.textPrimary
                }
            }
            Engraved {
                anchors.horizontalCenter: parent.horizontalCenter
                y: gg.d + 3
                text: gg.label
                size: 9
                family: "Inter"
            }
        }
        // A segment meter: carved cells lit from the left.
        component Segments: Row {
            id: sg
            property real value: 0.3
            property int cells: 20
            property real cellW: 9
            spacing: 3
            Repeater {
                model: sg.cells
                delegate: ShadowBox {
                    id: cel
                    required property int index
                    readonly property bool lit: (cel.index + 0.5) / sg.cells < sg.value
                    width: sg.cellW
                    height: 12
                    baseRadius: 3
                    surfaceColor: Theme.panelSunk
                    backgroundColor: cel.lit ? rack.grad(cel.index / (sg.cells - 1)) : Theme.listBox
                    shadowColor: Theme.border
                    bevelColor: Theme.bevel
                    bevelWidth: 1
                    shadowWidth: cel.lit ? 1 : 2
                }
            }
        }
        // A strip recorder: carved paper with a faint grid, the trace engraved, the stylus raised at the live edge.
        component Recorder: Item {
            id: rec
            property var values: []
            property bool invert: false
            ShadowBox {
                id: paper
                anchors.fill: parent
                anchors.rightMargin: 14
                baseRadius: 8
                surfaceColor: Theme.panelSunk
                backgroundColor: Theme.listBox
                shadowColor: Theme.border
                bevelColor: Theme.bevel
                bevelWidth: 1
                shadowWidth: 3
                Repeater {
                    model: 4
                    delegate: Rectangle {
                        required property int index
                        x: 4
                        width: paper.width - 8
                        y: (index + 1) * paper.height / 5
                        height: 1
                        color: Theme.border
                        opacity: 0.6
                    }
                }
                Repeater {
                    model: 11
                    delegate: Rectangle {
                        required property int index
                        y: 4
                        height: paper.height - 8
                        x: (index + 1) * paper.width / 12
                        width: 1
                        color: Theme.border
                        opacity: 0.35
                    }
                }
                S.Graph {
                    anchors.fill: parent
                    anchors.margins: 6
                    values: rec.values
                    invert: rec.invert
                    engraved: true
                }
            }
            // The stylus: a raised arm from the right, its tip on the trace's last sample.
            readonly property real lastY: {
                const v = rec.values.length ? rec.values[rec.values.length - 1] : 0;
                const h = paper.height - 12;
                return 6 + (rec.invert ? v * h : h - v * h);
            }
            ShadowBox {
                raised: true
                x: paper.width - 8
                y: rec.lastY - 4
                width: 22
                height: 8
                baseRadius: 4
                surfaceColor: Theme.panelSunk
                backgroundColor: Theme.surface
                shadowColor: Theme.border
                bevelColor: Theme.bevel
                bevelWidth: 1
                shadowWidth: 3
            }
            Rectangle {
                x: paper.width - 10
                y: rec.lastY - 2
                width: 4
                height: 4
                radius: 2
                color: Theme.accent
            }
        }

        // ---- cpu: the recorder and the core bank -----------------------------------------------
        Panel {
            id: cpuPanel
            x: rack.gap
            y: rack.gap
            width: 470
            height: 220
            name: "CPU  ·  " + D.cpuName
            Recorder {
                anchors.fill: parent
                anchors.bottomMargin: 2
                values: D.cpuTotal
            }
            Column {
                x: 12
                y: 8
                Text {
                    text: D.cpuPct + "%"
                    font.family: "Audiowide"
                    font.pixelSize: 22
                    color: Theme.textPrimary
                }
                Text {
                    text: D.cpuGhz + "  ·  " + D.cpuTemp + " °C"
                    font.family: "Inter"
                    font.pixelSize: 10
                    color: Theme.textMuted
                }
            }
        }
        Panel {
            id: bankPanel
            x: cpuPanel.x + cpuPanel.width + rack.gap
            y: rack.gap
            width: rack.width - x - rack.gap
            height: 220
            name: "CORES"
            Row {
                id: bank
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: (parent.width - D.cores.length * rack.grooveWidth) / (D.cores.length - 1)
                Repeater {
                    model: D.cores
                    delegate: Column {
                        id: core
                        required property var modelData
                        spacing: 4
                        S.Meter {
                            width: rack.grooveWidth
                            height: 130
                            vertical: true
                            ground: Theme.panelSunk
                            value: core.modelData.pct / 100
                        }
                        Engraved {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: String(core.modelData.id)
                            size: 8
                            family: "Inter"
                        }
                    }
                }
            }
            Row {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 14
                Engraved {
                    text: "BAT " + D.battery.pct + "%  " + D.battery.watts
                    size: 9
                    family: "Inter"
                }
                Engraved {
                    text: "load " + D.load
                    size: 9
                    family: "Inter"
                }
            }
        }

        // ---- left column ---------------------------------------------------------------------
        readonly property real leftW: 360
        readonly property real lowerY: cpuPanel.y + cpuPanel.height + rack.gap

        Panel {
            id: memPanel
            x: rack.gap
            y: rack.lowerY
            width: rack.leftW
            height: 150
            name: "MEMORY  ·  " + D.mem.total
            Column {
                spacing: 9
                Repeater {
                    model: [["used", D.mem.used, D.mem.usedS], ["cached", D.mem.cached, D.mem.cachedS], ["swap", D.mem.swap, D.mem.swapS]]
                    delegate: Item {
                        id: tube
                        required property var modelData
                        width: 180
                        height: 26
                        Engraved {
                            text: tube.modelData[0]
                            size: 9
                            family: "Inter"
                        }
                        Text {
                            anchors.right: parent.right
                            text: tube.modelData[2]
                            font.family: "Inter"
                            font.pixelSize: 9
                            font.features: {
                                "tnum": 1
                            }
                            color: Theme.textPrimary
                        }
                        S.Meter {
                            y: 13
                            width: parent.width
                            height: 11
                            ground: Theme.panelSunk
                            value: tube.modelData[1]
                            fill: Theme.accent
                        }
                    }
                }
            }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: -4
                spacing: 6
                Repeater {
                    model: D.disks
                    delegate: Item {
                        id: disk
                        required property var modelData
                        width: 48
                        height: 76
                        CarvedRing {
                            width: 48
                            height: 48
                            radius: 18
                            lineThickness: 4
                            sizeScale: 1.2
                            surfaceColor: Theme.panelSunk
                            aStarts: [0, 0, 0, 0]
                            aEnds: [360 * disk.modelData.used, 0, 0, 0]
                            fillA: rack.grad(disk.modelData.used)
                        }
                        Text {
                            x: 0
                            width: 48
                            y: 17
                            horizontalAlignment: Text.AlignHCenter
                            text: Math.round(disk.modelData.used * 100) + "%"
                            font.family: "Audiowide"
                            font.pixelSize: 9
                            color: Theme.textPrimary
                        }
                        Engraved {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 54
                            text: disk.modelData.name
                            size: 9
                            family: "Inter"
                        }
                    }
                }
            }
        }

        Panel {
            id: sensorPanel
            x: rack.gap
            y: memPanel.y + memPanel.height + rack.gap
            width: rack.leftW
            height: 116
            name: "SENSORS"
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: -6
                spacing: 6
                Repeater {
                    model: D.sensors
                    delegate: Gauge {
                        required property var modelData
                        value: modelData.v / modelData.max
                        label: modelData.name
                        figure: modelData.v + modelData.unit
                    }
                }
            }
        }

        Panel {
            id: netPanel
            x: rack.gap
            y: sensorPanel.y + sensorPanel.height + rack.gap
            width: rack.leftW
            height: 112
            name: "NET  ·  " + D.net.iface
            Recorder {
                id: recDown
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.rightMargin: 80
                height: parent.height / 2 - 2
                values: D.net.down
            }
            Recorder {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.rightMargin: 80
                anchors.bottom: parent.bottom
                height: parent.height / 2 - 2
                values: D.net.up
                invert: true
            }
            Column {
                anchors.right: parent.right
                y: 2
                spacing: 18
                Text {
                    anchors.right: parent.right
                    text: "▼ " + D.net.downS
                    font.family: "Inter"
                    font.pixelSize: 10
                    color: Theme.textPrimary
                }
                Text {
                    anchors.right: parent.right
                    text: "▲ " + D.net.upS
                    font.family: "Inter"
                    font.pixelSize: 10
                    color: Theme.textPrimary
                }
            }
        }

        Panel {
            id: gpuPanel
            x: rack.gap
            y: netPanel.y + netPanel.height + rack.gap
            width: rack.leftW
            height: rack.height - y - rack.gap
            name: "GPU / NPU"
            Column {
                spacing: 6
                Row {
                    spacing: 8
                    Engraved {
                        width: 30
                        text: "gpu"
                        size: 9
                        family: "Inter"
                    }
                    Segments {
                        value: D.gpu.pct / 100
                    }
                    Engraved {
                        text: D.gpu.pct + "%"
                        size: 9
                        family: "Inter"
                    }
                }
                Row {
                    spacing: 8
                    Engraved {
                        width: 30
                        text: "npu"
                        size: 9
                        family: "Inter"
                    }
                    Segments {
                        value: D.npu.pct / 100
                    }
                    Engraved {
                        text: D.npu.pct + "%"
                        size: 9
                        family: "Inter"
                    }
                }
            }
        }

        // ---- the ledger --------------------------------------------------------------------------
        Panel {
            id: ledger
            x: rack.gap + rack.leftW + rack.gap
            y: rack.lowerY
            width: rack.width - x - rack.gap
            height: rack.height - y - rack.gap
            name: "PROCESSES  ·  517  ·  by cpu"

            readonly property var cols: [["", 20, 0, "icon"], ["Program", 110, 0, "prog"], ["", 56, 0, "load"], ["Cpu", 40, 1, "cpu"], ["Mem", 44, 1, "mem"], ["Gpu", 34, 1, "gpu"], ["Net ▼", 44, 1, "netd"], ["Disk", 42, 1, "wr"]]

            ShadowBox {
                id: well
                anchors.fill: parent
                baseRadius: 10
                surfaceColor: Theme.panelSunk
                backgroundColor: Theme.listBox
                shadowColor: Theme.border
                bevelColor: Theme.bevel
                bevelWidth: 1
                shadowWidth: 3

                Rectangle {
                    id: lhead
                    x: 3
                    y: 3
                    width: well.width - 6
                    height: 22
                    topLeftRadius: 8
                    topRightRadius: 8
                    color: Theme.headerBox
                    Row {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        Repeater {
                            model: ledger.cols
                            delegate: Text {
                                id: lh
                                required property var modelData
                                width: lh.modelData[1]
                                horizontalAlignment: lh.modelData[2] ? Text.AlignRight : Text.AlignLeft
                                text: lh.modelData[0]
                                font.family: "Audiowide"
                                font.pixelSize: 9
                                color: lh.modelData[3] === "cpu" ? Theme.accent : Theme.textMuted
                            }
                        }
                    }
                }
                Column {
                    x: 3
                    y: lhead.y + lhead.height + 2
                    width: well.width - 6
                    Repeater {
                        model: D.procs.length
                        delegate: Item {
                            id: lr
                            required property int index
                            readonly property var p: D.procs[lr.index]
                            readonly property bool sel: lr.index === rack.selected
                            width: parent.width
                            height: 23
                            // The selected row stands proud: a raised tab.
                            ShadowBox {
                                visible: lr.sel
                                anchors.fill: parent
                                anchors.margins: 1
                                raised: true
                                baseRadius: 7
                                surfaceColor: Theme.listBox
                                backgroundColor: Theme.surface
                                shadowColor: Theme.border
                                bevelColor: Theme.bevel
                                bevelWidth: 1.5
                                shadowWidth: 4
                            }
                            // An engraved hairline between rows.
                            Rectangle {
                                visible: !lr.sel && lr.index + 1 !== rack.selected
                                x: 8
                                width: parent.width - 16
                                y: parent.height - 1
                                height: 1
                                color: Theme.border
                            }
                            Rectangle {
                                visible: !lr.sel && lr.index + 1 !== rack.selected
                                x: 8
                                width: parent.width - 16
                                y: parent.height
                                height: 1
                                color: Theme.bevel
                            }
                            Row {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4
                                Repeater {
                                    model: ledger.cols
                                    delegate: Item {
                                        id: lc
                                        required property var modelData
                                        readonly property string f: lc.modelData[3]
                                        width: lc.modelData[1]
                                        height: 23
                                        Rectangle {
                                            visible: lc.f === "icon"
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 15
                                            height: 15
                                            radius: 4
                                            color: lr.p.app !== "" ? lr.p.hue : "transparent"
                                            border.width: lr.p.app !== "" ? 0 : 1
                                            border.color: Theme.border
                                            Text {
                                                anchors.centerIn: parent
                                                text: lr.p.app !== "" ? lr.p.app.charAt(0) : ""
                                                font.family: "Inter"
                                                font.pixelSize: 8
                                                font.bold: true
                                                color: Theme.textOnAccent
                                            }
                                        }
                                        S.Meter {
                                            visible: lc.f === "load"
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width
                                            height: 7
                                            ground: lr.sel ? Theme.surface : Theme.listBox
                                            value: Math.min(1, lr.p.cpu / 20)
                                        }
                                        Text {
                                            visible: lc.f !== "icon" && lc.f !== "load"
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            horizontalAlignment: lc.modelData[2] ? Text.AlignRight : Text.AlignLeft
                                            elide: Text.ElideRight
                                            font.family: "Inter"
                                            font.pixelSize: 11
                                            font.features: {
                                                "tnum": 1
                                            }
                                            text: {
                                                const v = lr.p[lc.f];
                                                if (lc.f === "cpu")
                                                    return v.toFixed(v < 10 ? 1 : 0) + "%";
                                                if (lc.f === "gpu")
                                                    return v === null ? "—" : v + "%";
                                                return v === "" || v === "0" ? "·" : String(v);
                                            }
                                            color: (text === "·" || text === "—") ? Theme.textFaint : lc.f === "prog" ? Theme.textPrimary : Theme.textMuted
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    pages: [
        MockupPage {
            id: runPage
            TipGroup {
                title: "State"
                blurb: "A still: fixed fake numbers, nothing moves or answers."
            }
            Label {
                Layout.fillWidth: true
                text: "size: " + rack.implicitWidth + " x " + rack.implicitHeight + " (btop's minimum here: 880 x 864)"
                color: Theme.textFaint
            }
        }
    ]

    readonly property var rackParams: [
        {
            label: "groove width",
            prop: "grooveWidth",
            group: "Core bank",
            blurb: "The carved grooves, one per core.",
            tip: "Width of one core's groove, px. 14 is GrooveSlider's ball size, so a core's lit column reads as the same carve as the volume groove; with 16 cores it leaves about 7 px between grooves in the bank.",
            val: 14,
            from: 6,
            to: 24,
            step: 1
        }
    ]
}

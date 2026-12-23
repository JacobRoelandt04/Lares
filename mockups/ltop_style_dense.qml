pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

import "modules/common/mockup"
import "modules/common/theme"
import "ltop_style" as S
import "ltop_style/FakeData.js" as D

// =============================================================================
// mockups/ltop_style_dense.qml -- ltop, STYLE STILL 1 of 2: the dense, btop-faithful look.
// A low-effort still for choosing a direction (feedback/general.md, "Visuals"): fixed fake
// numbers, no collector, no clock, nothing clickable. btop's grid (cpu across the top, mem /
// net / gpu down the left, proc on the right), each box carved, its title notched into the
// edge with the key that toggles it; smooth graphs (cpu, gpu) beside the dot-matrix symbol
// (net) to show the `graphSymbol` setting, the cpu and gpu graphs mirrored about their middle
// line (btop's cpu_invert_lower: the user's pick, 2026-12-15); Audiowide titles and big figures, Inter with
// tabular figures in the table. 860 x 720: under btop's 880 x 864 minimum.
// The other look: mockups/ltop_style_skeuo.qml.
// =============================================================================
MockupWindow {
    id: win

    moduleId: "ltop_style_dense"
    title: "ltop style: dense"
    content: dense
    target: dense

    lists: ({
            denseParams: win.denseParams
        })
    tabDefs: [
        {
            name: "Run",
            page: runPage
        },
        {
            name: "Table",
            lists: ["denseParams"]
        }
    ]

    Item {
        id: dense

        implicitWidth: 860
        implicitHeight: 720

        property real rowH: 21
        property bool invertLower: true
        readonly property real gap: 12
        readonly property int selected: 3

        function fmtPct(v: real): string {
            return v.toFixed(v < 10 ? 1 : 0) + "%";
        }

        component Fig: Text {
            font.family: "Inter"
            font.pixelSize: 11
            font.features: {
                "tnum": 1
            }
            color: Theme.textPrimary
        }
        component Big: Text {
            font.family: "Audiowide"
            font.pixelSize: 15
            color: Theme.textPrimary
        }
        component Label2: Text {
            font.family: "Inter"
            font.pixelSize: 10
            color: Theme.textMuted
        }

        // ---------------------------------------------------------------- cpu
        S.Box {
            id: cpuBox
            x: dense.gap
            y: dense.gap
            width: dense.width - 2 * dense.gap
            height: 206
            title: "cpu"
            key: "1"
            note: D.cpuName + "  ·  " + D.cpuGhz

            Item {
                id: cpuGraphArea
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * 0.5
                S.MirrorGraph {
                    anchors.fill: parent
                    anchors.topMargin: 4
                    upper: D.cpuTotal
                    invertLower: dense.invertLower
                }
                Big {
                    x: 6
                    y: 4
                    text: D.cpuPct + "%"
                }
                Label2 {
                    x: 6
                    y: 26
                    text: "total  ·  " + D.cpuTemp + " °C  ·  load " + D.load
                }
            }

            // The cores: two columns of eight, each a name, a meter, a figure and a temperature.
            Grid {
                id: coreGrid
                anchors.left: cpuGraphArea.right
                anchors.leftMargin: 14
                anchors.right: parent.right
                anchors.top: parent.top
                columns: 2
                columnSpacing: 14
                rowSpacing: 3
                Repeater {
                    model: D.cores
                    delegate: Row {
                        id: coreRow
                        required property var modelData
                        spacing: 6
                        width: (coreGrid.width - coreGrid.columnSpacing) / 2
                        height: 15
                        Fig {
                            width: 24
                            text: "C" + coreRow.modelData.id
                            color: Theme.textMuted
                        }
                        S.Meter {
                            width: coreRow.width - 24 - 34 - 34 - 18
                            height: 8
                            anchors.verticalCenter: parent.verticalCenter
                            value: coreRow.modelData.pct / 100
                        }
                        Fig {
                            width: 34
                            horizontalAlignment: Text.AlignRight
                            text: coreRow.modelData.pct + "%"
                        }
                        Fig {
                            width: 34
                            horizontalAlignment: Text.AlignRight
                            text: coreRow.modelData.temp + "°"
                            color: Theme.textMuted
                        }
                    }
                }
            }
            Row {
                anchors.left: coreGrid.left
                anchors.bottom: parent.bottom
                spacing: 16
                Label2 {
                    text: "BAT ▼ " + D.battery.pct + "%  " + D.battery.watts + "  " + D.battery.eta
                }
                Label2 {
                    text: D.uptime
                }
            }
        }

        // ------------------------------------------------------------ left column
        readonly property real leftW: 300
        readonly property real lowerY: cpuBox.y + cpuBox.height + dense.gap

        S.Box {
            id: memBox
            x: dense.gap
            y: dense.lowerY
            width: dense.leftW
            height: 206
            title: "mem"
            key: "2"
            note: D.mem.total

            Column {
                anchors.fill: parent
                spacing: 4
                Repeater {
                    model: [["Used", D.mem.used, D.mem.usedS], ["Available", D.mem.available, D.mem.availableS], ["Cached", D.mem.cached, D.mem.cachedS], ["Free", D.mem.free, D.mem.freeS]]
                    delegate: Row {
                        id: mr
                        required property var modelData
                        spacing: 6
                        Label2 {
                            width: 58
                            text: mr.modelData[0]
                        }
                        S.Meter {
                            width: 130
                            height: 8
                            anchors.verticalCenter: parent.verticalCenter
                            value: mr.modelData[1]
                        }
                        Fig {
                            width: 74
                            horizontalAlignment: Text.AlignRight
                            text: mr.modelData[2]
                        }
                    }
                }
                Item {
                    width: 1
                    height: 6
                }
                Label2 {
                    text: "disks"
                    color: Theme.textFaint
                }
                Repeater {
                    model: D.disks
                    delegate: Row {
                        id: dr
                        required property var modelData
                        spacing: 6
                        Label2 {
                            width: 58
                            text: dr.modelData.name
                        }
                        S.Meter {
                            width: 130
                            height: 8
                            anchors.verticalCenter: parent.verticalCenter
                            value: dr.modelData.used
                        }
                        Fig {
                            width: 74
                            horizontalAlignment: Text.AlignRight
                            text: Math.round(dr.modelData.used * 100) + "%  " + dr.modelData.totalS
                        }
                    }
                }
            }
        }

        S.Box {
            id: netBox
            x: dense.gap
            y: memBox.y + memBox.height + dense.gap
            width: dense.leftW
            height: 150
            title: "net"
            key: "3"
            note: D.net.iface

            S.Graph {
                id: dn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: parent.height / 2
                values: D.net.down
                symbol: "dots"
                low: Theme.catMultilib
                mid: Theme.accent
                high: Theme.catAur
            }
            S.Graph {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: dn.bottom
                anchors.bottom: parent.bottom
                values: D.net.up
                symbol: "dots"
                invert: true
                low: Theme.catFlatpak
                mid: Theme.catFlatpak
                high: Theme.catCore
            }
            Column {
                anchors.right: parent.right
                anchors.top: parent.top
                Fig {
                    anchors.right: parent.right
                    text: "▼ " + D.net.downS
                }
                Label2 {
                    anchors.right: parent.right
                    text: "total " + D.net.downTotal
                }
            }
            Column {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                Label2 {
                    anchors.right: parent.right
                    text: "total " + D.net.upTotal
                }
                Fig {
                    anchors.right: parent.right
                    text: "▲ " + D.net.upS
                }
            }
        }

        S.Box {
            id: gpuBox
            x: dense.gap
            y: netBox.y + netBox.height + dense.gap
            width: dense.leftW
            height: dense.height - y - dense.gap
            title: "gpu"
            key: "5"
            note: D.gpu.name

            S.MirrorGraph {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: parent.height - 30
                upper: D.gpu.hist
                invertLower: dense.invertLower
            }
            Big {
                x: 4
                y: 0
                text: D.gpu.pct + "%"
            }
            Row {
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 14
                spacing: 6
                Label2 {
                    width: 40
                    text: "vram"
                }
                S.Meter {
                    width: 150
                    height: 8
                    anchors.verticalCenter: parent.verticalCenter
                    value: D.gpu.memUsed
                }
                Fig {
                    text: D.gpu.memS
                }
            }
            Label2 {
                anchors.bottom: parent.bottom
                text: D.gpu.dgpu
                color: Theme.textFaint
            }
        }

        // ------------------------------------------------------------------ proc
        S.Box {
            id: procBox
            x: dense.gap + dense.leftW + dense.gap
            y: dense.lowerY
            width: dense.width - x - dense.gap
            height: dense.height - y - dense.gap
            title: "proc"
            key: "4"
            note: "cpu ▾  ·  flat  ·  f filter"
            pad: 6

            // name, width, alignment (1 right), the field
            readonly property var cols: [["", 18, 0, "icon"], ["Pid", 42, 1, "pid"], ["Program", 92, 0, "prog"], ["", 34, 0, "graph"], ["Cpu%", 40, 1, "cpu"], ["Mem", 42, 1, "mem"], ["Gpu%", 34, 1, "gpu"], ["Vram", 40, 1, "vram"], ["Net ▼", 42, 1, "netd"], ["Net ▲", 38, 1, "netu"], ["Disk W", 42, 1, "wr"]]

            // The header in the header box fill, a shade darker than the list.
            Rectangle {
                id: head
                width: parent.width
                height: 20
                radius: 6
                color: Theme.headerBox
                Row {
                    x: 6
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Repeater {
                        model: procBox.cols
                        delegate: Label2 {
                            id: hc
                            required property var modelData
                            width: hc.modelData[1]
                            horizontalAlignment: hc.modelData[2] ? Text.AlignRight : Text.AlignLeft
                            text: hc.modelData[0]
                            color: hc.modelData[3] === "cpu" ? Theme.accent : Theme.textMuted
                            font.bold: hc.modelData[3] === "cpu"
                        }
                    }
                }
            }
            Column {
                anchors.top: head.bottom
                anchors.topMargin: 3
                width: parent.width
                Repeater {
                    model: D.procs.length
                    delegate: Rectangle {
                        id: pr
                        required property int index
                        readonly property var p: D.procs[pr.index]
                        readonly property bool sel: pr.index === dense.selected
                        width: parent.width
                        height: dense.rowH
                        radius: 6
                        color: pr.sel ? Theme.accent : "transparent"
                        Row {
                            x: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Repeater {
                                model: procBox.cols
                                delegate: Item {
                                    id: cell
                                    required property var modelData
                                    width: cell.modelData[1]
                                    height: dense.rowH
                                    readonly property string f: cell.modelData[3]
                                    Rectangle {
                                        visible: cell.f === "icon"
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 14
                                        height: 14
                                        radius: 4
                                        color: pr.p.app !== "" ? pr.p.hue : "transparent"
                                        border.width: pr.p.app !== "" ? 0 : 1
                                        border.color: Theme.border
                                        Text {
                                            anchors.centerIn: parent
                                            text: pr.p.app !== "" ? pr.p.app.charAt(0) : ""
                                            font.family: "Inter"
                                            font.pixelSize: 8
                                            font.bold: true
                                            color: Theme.textOnAccent
                                        }
                                    }
                                    S.Graph {
                                        visible: cell.f === "graph"
                                        anchors.fill: parent
                                        anchors.topMargin: 5
                                        anchors.bottomMargin: 5
                                        values: D.procHist(pr.index)
                                        fillAlpha: 0.4
                                        low: pr.sel ? Theme.textOnAccent : Theme.ok
                                    }
                                    Fig {
                                        visible: cell.f !== "icon" && cell.f !== "graph"
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: cell.modelData[2] ? Text.AlignRight : Text.AlignLeft
                                        elide: Text.ElideRight
                                        text: {
                                            const v = pr.p[cell.f];
                                            if (cell.f === "cpu")
                                                return dense.fmtPct(v);
                                            if (cell.f === "gpu")
                                                return v === null ? "—" : v + "%";
                                            return v === "" || v === "0" ? "·" : String(v);
                                        }
                                        color: pr.sel ? Theme.textOnAccent : (text === "·" || text === "—") ? Theme.textFaint : cell.f === "prog" ? Theme.textPrimary : Theme.textMuted
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Label2 {
                anchors.bottom: parent.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                text: "4 / 517  ·  ↑↓ select  ·  ⏎ detail  ·  t k i s signal  ·  e tree  ·  r reverse  ·  ◀ ▶ sort"
                color: Theme.textFaint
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
                text: "size: " + dense.implicitWidth + " x " + dense.implicitHeight + " (btop's minimum here: 880 x 864)"
                color: Theme.textFaint
            }
        }
    ]

    readonly property var denseParams: [
        {
            label: "row height",
            prop: "rowH",
            group: "Table",
            blurb: "The process table's rows.",
            tip: "Height of a process row, px. 21 fits Inter 11 with its tabular figures and a 14 px icon with room above and below; btop's rows are one terminal line (about 17 px at your font).",
            val: 21,
            from: 16,
            to: 30,
            step: 1
        },
        {
            label: "invert lower graph",
            prop: "invertLower",
            group: "Graphs",
            blurb: "btop's split cpu / gpu graph.",
            tip: "The cpu and gpu boxes draw an upper and a lower graph; on, the lower one hangs upside down from the middle line so the two mirror each other about it (btop's cpu_invert_lower, the user's choice). Off, both stand on their own foot. The planned ltop.jsonc key: invertLower, per box.",
            val: true
        }
    ]
}

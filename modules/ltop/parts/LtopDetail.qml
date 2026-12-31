pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopDetail.qml -- btop's detailed view of one process, as ltop's secondary popup (Enter, or a double click on a row):
// its cpu (from the list's own ring, so it has a past the moment it opens) and memory, what /proc says of it (asked
// again every two seconds while open: ltopd's `detail`; on a tick, never a clock of its own), and Terminate /
// Kill as raised buttons (they go through the popup's confirm). The graph holds no text (btop's): the figures are under it.
// =============================================================================
Item {
    id: d

    property var service: null
    property int pid: 0
    property var info: null
    property real pad: 12
    property real detailWidth: 380
    signal signalAsked(int pid, int sig)

    readonly property var row: d.service ? d.service.procList.find(x => x.pid === d.pid) || null : null
    implicitWidth: d.detailWidth
    implicitHeight: Math.ceil(col.implicitHeight) + 2 * d.pad

    property real _askedAt: 0
    function _ask() {
        d._askedAt = d.service && d.service.tick ? d.service.tick.wall : 0;
        if (d.service && d.pid > 0)
            d.service.detail(d.pid, a => {
                if (a.pid === d.pid)
                    d.info = a;
            });
    }
    onPidChanged: {
        d.info = null;
        d._ask();
    }
    Component.onCompleted: d._ask()
    Connections {
        target: d.service
        function onTickChanged() {
            const tk = d.service.tick;
            if (d.pid > 0 && tk && tk.wall - d._askedAt >= 1900)
                d._ask();
        }
    }

    component Pair: Item {
        id: pair
        property string k: ""
        property string v: ""
        width: col.width
        height: Math.max(kt.implicitHeight, vt.implicitHeight)
        visible: pair.v !== ""
        LtopFig {
            id: kt
            width: 110
            muted: true
            text: pair.k
        }
        LtopFig {
            id: vt
            x: 110
            width: pair.width - 110
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 3
            text: pair.v
        }
    }

    Column {
        id: col
        x: d.pad
        y: d.pad
        width: d.width - 2 * d.pad
        spacing: 4

        Row {
            spacing: 8
            LtopFig {
                big: true
                text: d.row ? d.row.comm : d.info ? d.info.comm || "" : ""
                width: Math.min(implicitWidth, col.width - 100)
            }
            LtopFig {
                anchors.baseline: parent.children[0].baseline
                muted: true
                text: String(d.pid)
            }
        }
        LtopFig {
            width: col.width
            visible: !!(d.info && d.info.gone)
            color: Theme.warn
            text: "the process has ended"
        }
        Item {
            width: col.width
            height: 64
            LtopMirror {
                anchors.fill: parent
                upper: d.service ? d.service.pidSeries.cpu : []
                lower: d.service ? d.service.pidSeries.mem : []
                max: 100
                lowerMax: 0
                span: 120
                low: Theme.ok
                mid: Theme.warn
                high: Theme.error
                lowerLow: Theme.catMultilib
                lowerMid: Theme.accent
                lowerHigh: Theme.catFlatpak
            }
        }
        Pair {
            k: "Cpu  /  Memory"
            v: d.row ? M.cpuFig(d.row.cpu) + " %   /   " + M.bytes(d.row.mem) : ""
        }
        Pair {
            k: "Command"
            v: d.row ? d.row.cmd : ""
        }
        Pair {
            k: "User"
            v: d.row ? d.row.user : ""
        }
        Pair {
            k: "State"
            v: d.info && d.info.status ? d.info.status : ""
        }
        Pair {
            k: "Running for"
            v: d.info && d.info.elapsed !== undefined ? M.duration(d.info.elapsed) : ""
        }
        Pair {
            k: "Memory"
            v: d.info && d.info.rss !== undefined ? "RSS " + M.bytes(d.info.rss) + (d.info.pss ? "   PSS " + M.bytes(d.info.pss) : "") + (d.info.swap ? "   swap " + M.bytes(d.info.swap) : "") : ""
        }
        Pair {
            k: "Threads"
            v: d.row ? String(d.row.threads) + "   nice " + d.row.nice : ""
        }
        Pair {
            k: "GPU"
            v: d.row && (d.row.gpu !== null || d.row.gmem !== null) ? (d.row.gpu !== null ? M.pct(d.row.gpu) : "—") + "   " + (d.row.gmem !== null ? M.bytes(d.row.gmem) : "") : ""
        }
        Pair {
            k: "Network"
            v: d.row && d.row.down !== null ? "▼ " + M.rate(d.row.down) + "   ▲ " + M.rate(d.row.up) : ""
        }
        Pair {
            k: "Disk"
            v: d.info && d.info.readTotal !== undefined ? "read " + M.bytes(d.info.readTotal) + "   written " + M.bytes(d.info.writeTotal) : ""
        }
        Pair {
            k: "Switches"
            v: d.info && d.info.ctxVoluntary !== undefined ? d.info.ctxVoluntary + " voluntary, " + d.info.ctxInvoluntary + " forced" : ""
        }
        Pair {
            k: "OOM score"
            v: d.info && d.info.oomScore !== undefined ? String(d.info.oomScore) : ""
        }
        Pair {
            k: "Program"
            v: d.info && d.info.exe ? d.info.exe : ""
        }
        Pair {
            k: "Folder"
            v: d.info && d.info.cwd ? d.info.cwd : ""
        }
        Pair {
            k: "Group"
            v: d.info && d.info.cgroup ? d.info.cgroup : ""
        }
        Item {
            width: 1
            height: 4
        }
        Row {
            spacing: 8
            RaisedButton {
                text: "Terminate"
                enabled: !!d.row
                onClicked: d.signalAsked(d.pid, 15)
            }
            RaisedButton {
                text: "Kill"
                enabled: !!d.row
                onClicked: d.signalAsked(d.pid, 9)
            }
        }
    }
}

pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopDisksBox.qml -- btop's disks (Mem::draw's disk panel) as a box of its own (key 7, the user's call, 2026-12-17),
// drawn where LtopLayout's disksPlan puts it. Per mount: its name with its size (and its I/O centred while there is
// room), then "Used:" percent, meter, bytes and "Free:" the same (Free only while every mount keeps it); room past three
// lines each becomes each mount's I/O graph (read over write). `i` (io mode) shows each physical disk instead: its name
// and model, its busy share, and its read over its write mirrored, the two rates beside the graph.
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.disks || null
    readonly property var disks: box.ltop.diskList
    readonly property var devices: box.ltop.t ? box.ltop.t.mem.devices : []
    readonly property real lh: box.ltop.metrics.lh

    labels: box.ltop.labelsOf("disks")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("disks")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }
    component Row: Item {
        id: row
        property var r: null
        property string label: ""
        property real pct: 0
        property real bytes: 0
        property color fill: Theme.accent
        visible: !!row.r
        y: row.r ? row.r.y : 0
        width: box.contentWidth
        height: box.lh
        Fig {
            x: row.r ? row.r.label.x : 0
            muted: true
            text: row.label
        }
        Fig {
            x: row.r ? row.r.pct.x : 0
            width: row.r ? row.r.pct.w : 0
            horizontalAlignment: Text.AlignRight
            text: Math.round(row.pct) + "%"
        }
        LtopMeter {
            x: row.r ? row.r.meter.x : 0
            y: 4
            width: row.r ? row.r.meter.w : 0
            height: box.lh - 8
            value: row.pct / 100
            fill: row.fill
        }
        Fig {
            x: row.r ? row.r.val.x : 0
            width: row.r ? row.r.val.w : 0
            horizontalAlignment: Text.AlignRight
            text: M.bytes(row.bytes)
        }
    }

    // ---- per mount ----------------------------------------------------------------------------------------------------
    Repeater {
        model: box.plan && !box.plan.io ? box.plan.disks.length : 0
        delegate: Item {
            id: dk
            required property int index
            // a turn after the plan changed under it (io mode), the delegate still stands: a blank, never a TypeError
            readonly property var p: box.plan && box.plan.disks && box.plan.disks[dk.index] || ({ y: 0, name: { w: 0 }, total: { x: 0, w: 0 }, io: null, ioGraph: null, used: null, free: null })
            readonly property var d: box.disks[dk.index] || null
            // a bool, not the plan's object: a drag hands a new plan every step, and a series asked again every step was
            // the drag's biggest cost (round 2's profile)
            readonly property bool hasIo: !!dk.p.ioGraph
            readonly property real usedPct: dk.d && dk.d.total > 0 ? dk.d.used * 100 / dk.d.total : 0
            width: box.contentWidth
            Fig {
                y: dk.p.y
                width: dk.p.name.w
                font.bold: true
                elide: Text.ElideRight
                text: dk.d ? (dk.d.mount === "/" ? "root" : dk.d.mount.split("/").pop() || dk.d.mount) : ""
            }
            Fig {
                visible: !!dk.p.io
                x: dk.p.io ? dk.p.io.x : 0
                y: dk.p.y
                width: dk.p.io ? dk.p.io.w : 0
                horizontalAlignment: Text.AlignHCenter
                muted: true
                text: dk.d && dk.d.read !== null && dk.d.read !== undefined ? "▲" + M.short(dk.d.write) + " ▼" + M.short(dk.d.read) : ""
            }
            Fig {
                x: dk.p.total.x
                y: dk.p.y
                width: dk.p.total.w
                horizontalAlignment: Text.AlignRight
                text: dk.d ? M.bytes(dk.d.total) : ""
            }
            LtopMirror {
                visible: !!dk.p.ioGraph
                x: dk.p.ioGraph ? dk.p.ioGraph.x : 0
                y: dk.p.ioGraph ? dk.p.ioGraph.y : 0
                width: dk.p.ioGraph ? dk.p.ioGraph.w : 0
                height: dk.p.ioGraph ? dk.p.ioGraph.h : 0
                upper: dk.hasIo && dk.d ? box.ltop.series("disk." + dk.d.mount + ".read") : []
                lower: dk.hasIo && dk.d ? box.ltop.series("disk." + dk.d.mount + ".write") : []
                max: 0
                lowerMax: 0
                span: box.ltop.span
                seq: box.ltop.seq
                symbol: box.ltop.graphSymbol
                low: Theme.catAur
                mid: Theme.catAur
                high: Theme.catAur
                lowerLow: Theme.catCore
                lowerMid: Theme.catCore
                lowerHigh: Theme.catCore
            }
            Row {
                r: dk.p.used
                label: "Used:"
                pct: dk.usedPct
                bytes: dk.d ? dk.d.used : 0
                fill: Theme.error
            }
            Row {
                r: dk.p.free || null
                label: "Free:"
                pct: 100 - dk.usedPct
                bytes: dk.d ? dk.d.free : 0
                fill: Theme.ok
            }
        }
    }

    // ---- io mode: per physical disk ----------------------------------------------------------------------------------------
    Repeater {
        model: box.plan && box.plan.io ? box.plan.devs.length : 0
        delegate: Item {
            id: dv
            required property int index
            readonly property var p: box.plan && box.plan.devs && box.plan.devs[dv.index] || ({ y: 0, name: { w: 0 }, busy: { x: 0, w: 0 }, graph: { x: 0, y: 0, w: 0, h: 0 }, rate: { x: 0, w: 0, h: 0 } })
            readonly property var d: box.devices[dv.index] || null
            width: box.contentWidth
            Fig {
                y: dv.p.y
                width: dv.p.name.w
                elide: Text.ElideRight
                text: dv.d ? dv.d.dev + (dv.d.model ? "   " + dv.d.model : "") : ""
                font.bold: true
            }
            Fig {
                x: dv.p.busy.x
                y: dv.p.y
                width: dv.p.busy.w
                horizontalAlignment: Text.AlignRight
                text: dv.d && dv.d.busy !== null && dv.d.busy !== undefined ? Math.round(dv.d.busy) + "%" : ""
            }
            LtopMirror {
                x: dv.p.graph.x
                y: dv.p.graph.y
                width: dv.p.graph.w
                height: dv.p.graph.h
                upper: dv.d ? box.ltop.series("dev." + dv.d.dev + ".read") : []
                lower: dv.d ? box.ltop.series("dev." + dv.d.dev + ".write") : []
                max: 0
                lowerMax: 0
                span: box.ltop.span
                seq: box.ltop.seq
                symbol: box.ltop.graphSymbol
                low: Theme.catAur
                mid: Theme.catAur
                high: Theme.catAur
                lowerLow: Theme.catCore
                lowerMid: Theme.catCore
                lowerHigh: Theme.catCore
            }
            Fig {
                x: dv.p.rate.x
                y: dv.p.graph.y + Math.round(dv.p.graph.h / 4 - box.lh / 2)
                width: dv.p.rate.w
                horizontalAlignment: Text.AlignRight
                text: dv.d ? "▼ " + M.rate(dv.d.read) : ""
            }
            Fig {
                x: dv.p.rate.x
                y: dv.p.graph.y + Math.round(3 * dv.p.graph.h / 4 - box.lh / 2)
                width: dv.p.rate.w
                horizontalAlignment: Text.AlignRight
                text: dv.d ? "▲ " + M.rate(dv.d.write) : ""
            }
        }
    }
}

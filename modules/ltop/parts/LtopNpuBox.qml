pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopNpuBox.qml -- ltop's NPU box (key 8: btop has none), drawn where LtopLayout's npuPlan puts it: per NPU its name,
// driver and clock with its busy share on the right, and its busy graph under them (the room the box has).
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.npu || null
    readonly property var npus: box.ltop.t ? box.ltop.t.npus : []
    readonly property real lh: box.ltop.metrics.lh

    labels: box.ltop.labelsOf("npu")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("npu")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }

    Fig {
        visible: !!box.plan && !!box.plan.empty
        width: box.contentWidth
        muted: true
        text: "no NPU found"
    }
    Repeater {
        model: box.plan && !box.plan.empty ? box.plan.list.length : 0
        delegate: Item {
            id: np
            required property int index
            readonly property var p: box.plan && box.plan.list && box.plan.list[np.index] || ({ y: 0, name: { w: 0 }, pct: { x: 0, w: 0 }, graph: { x: 0, y: 0, w: 0, h: 0 } })
            readonly property var n: box.npus[np.index] || null
            width: box.contentWidth
            Fig {
                y: np.p.y
                width: np.p.name.w
                elide: Text.ElideRight
                text: np.n ? np.n.id + "   " + np.n.driver + (np.n.freqMHz ? "   " + M.mhz(np.n.freqMHz) : "") : ""
            }
            Fig {
                x: np.p.pct.x
                y: np.p.y
                width: np.p.pct.w
                horizontalAlignment: Text.AlignRight
                muted: !np.n || np.n.state === "asleep"
                text: !np.n ? "" : np.n.state === "asleep" ? "zz" : Math.round(np.n.util || 0) + "%"
            }
            LtopGraph {
                x: np.p.graph.x
                y: np.p.graph.y
                width: np.p.graph.w
                height: np.p.graph.h
                values: np.n ? box.ltop.series("npu." + np.n.id + ".util") : []
                max: 100
                span: box.ltop.span
                seq: box.ltop.seq
                symbol: box.ltop.graphSymbol
                low: Theme.ok
                mid: Theme.warn
                high: Theme.error
            }
        }
    }
}

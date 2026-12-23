pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopMemBox.qml -- btop's mem box (Mem::draw), memory only (the disks are their own box: key 7), drawn where
// LtopLayout's memPlan puts it: Total first; then each of Used, Available, Cached, Free (and Swap when there is one) as
// btop draws it -- the name with its size right-aligned, and under it the item's graph ending in its percentage at the
// graph's right end (the user's example of btop's per-line design). Short of room an item is one line (name, meter,
// size, percent); more room makes the graphs taller, never a gap.
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.mem || null
    readonly property var mem: box.ltop.t ? box.ltop.t.mem : null
    readonly property real lh: box.ltop.metrics.lh
    readonly property var items: {
        const m = box.mem;
        const l = [{ k: "used", label: "Used:", hue: Theme.error }, { k: "available", label: "Available:", hue: Theme.ok },
                   { k: "cached", label: "Cached:", hue: Theme.catMultilib }, { k: "free", label: "Free:", hue: Theme.catFlatpak }];
        if (m && m.swapTotal > 0)
            l.push({ k: "swap", label: "Swap:", hue: Theme.warn });
        return l;
    }

    labels: box.ltop.labelsOf("mem")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("mem")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }
    function bytesOf(k: string): real {
        const m = box.mem;
        return !m ? 0 : k === "swap" ? m.swapUsed : m[k];
    }
    function pctOf(k: string): real {
        const m = box.mem;
        if (!m)
            return 0;
        return k === "swap" ? (m.swapTotal > 0 ? m.swapUsed * 100 / m.swapTotal : 0) : m[k] * 100 / Math.max(1, m.total);
    }

    Fig {
        visible: !!box.plan
        width: box.contentWidth
        font.bold: true
        text: "Total:"
        Fig {
            anchors.right: parent.right
            font.bold: true
            text: box.mem ? M.bytes(box.mem.total) : ""
        }
    }
    Repeater {
        model: box.plan ? box.plan.items.length : 0
        delegate: Item {
            id: it
            required property int index
            // a turn after the plan changed under it, the delegate still stands: a blank, never a TypeError
            readonly property var p: box.plan && box.plan.items[it.index] || ({ tall: false, y: 0, label: { x: 0, w: 0 }, val: { x: 0, w: 0 }, graph: { x: 0, y: 0, w: 0, h: 0 }, pct: { x: 0, y: 0, w: 0 } })
            readonly property var d: box.items[it.index] || ({ k: "", label: "", hue: Theme.accent })
            // a bool, not the plan's object: a drag hands a new plan every step, and a series asked again every step was
            // the drag's biggest cost (round 2's profile)
            readonly property bool tall: it.p.tall
            width: box.contentWidth
            Fig {
                x: it.p.label.x
                y: it.p.y
                width: it.p.label.w
                text: it.d.label
            }
            Fig {
                x: it.p.val.x
                y: it.p.y
                width: it.p.val.w
                horizontalAlignment: Text.AlignRight
                text: M.bytes(box.bytesOf(it.d.k))
            }
            // tall: a graph under the line; compact: a meter in it
            LtopGraph {
                visible: it.p.tall
                x: it.p.graph.x
                y: it.p.graph.y
                width: it.p.graph.w
                height: it.p.graph.h
                values: it.tall ? box.ltop.series("mem." + it.d.k) : []
                span: box.ltop.span
                seq: box.ltop.seq
                max: 100
                symbol: box.ltop.graphSymbol
                low: it.d.hue
                mid: it.d.hue
                high: it.d.hue
            }
            LtopMeter {
                visible: !it.p.tall
                x: it.p.graph.x
                y: it.p.graph.y
                width: it.p.graph.w
                height: it.p.graph.h
                value: box.pctOf(it.d.k) / 100
                fill: it.d.hue
            }
            Fig {
                x: it.p.pct.x
                y: it.p.pct.y
                width: it.p.pct.w
                horizontalAlignment: Text.AlignRight
                text: Math.round(box.pctOf(it.d.k)) + "%"
            }
        }
    }
}

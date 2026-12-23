pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopNetBox.qml -- btop's net box (Net::draw), drawn where LtopLayout's netPlan puts it: the chosen interface's
// download over its upload (mirrored, both auto-scaled; `y` syncs the two scales, btop's net_sync), its scale faint in
// the graph's corners; the sub-box titled download / upload with btop's lines -- the rate (in bits too when wide), Top:,
// Total: (Top goes first when short, then Total). The border holds btop's labels: the address, sync, auto, zero and
// ‹b interface n› (the interface's name links to aerial's popup).
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.net || null
    readonly property var i: box.ltop._iface()
    readonly property string name: box.i ? box.i.name : ""
    readonly property real lh: box.ltop.metrics.lh
    readonly property real downBase: box.i ? box.ltop.netZero[box.name + ".down"] || 0 : 0
    readonly property real upBase: box.i ? box.ltop.netZero[box.name + ".up"] || 0 : 0

    labels: box.ltop.labelsOf("net")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("net")
    hueShare: box.ltop.boxHueShare

    readonly property var down: box.name !== "" ? box.ltop.series("net." + box.name + ".down") : []
    readonly property var up: box.name !== "" ? box.ltop.series("net." + box.name + ".up") : []
    function _peak(a: var): real {
        let m = 1;
        // the scale is the peak the graph SHOWS (dots at a wide width show more than the span)
        const from = Math.max(0, a.length - graph.shown);
        for (let k = from; k < a.length; k++)
            if (a[k] > m)
                m = a[k];
        return m;
    }
    readonly property real downMax: box.ltop.netSync ? Math.max(box._peak(box.down), box._peak(box.up)) : box._peak(box.down)
    readonly property real upMax: box.ltop.netSync ? box.downMax : box._peak(box.up)

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }
    function lineText(d: int, kind: string): string {
        const i = box.i;
        if (!i)
            return "";
        const arrow = d === 0 ? "▼ " : "▲ ";
        const v = d === 0 ? i.down : i.up;
        switch (kind) {
        case "rate":
            return arrow + M.rate(v) + (box.plan.wide ? "  (" + M.bits(v) + ")" : "");
        case "top":
            return arrow + "Top: " + M.rate(d === 0 ? i.downTop : i.upTop);
        case "total":
            return arrow + "Total: " + M.bytes((d === 0 ? i.downTotal - box.downBase : i.upTotal - box.upBase));
        }
        return "";
    }

    Item {
        visible: !!box.plan
        anchors.fill: parent

        LtopMirror {
            id: graph
            x: box.plan ? box.plan.graph.x : 0
            width: box.plan ? box.plan.graph.w : 0
            height: box.plan ? box.plan.graph.h : 0
            upper: box.down
            lower: box.up
            max: box.downMax
            lowerMax: box.upMax
            span: box.ltop.span
            seq: box.ltop.seq
            symbol: box.ltop.graphSymbol
            // dots / blocks: one colour a direction (the user's: two gradients read as noise)
            flat: true
            low: Theme.accent
            mid: Theme.catFlatpak
            high: Theme.catFlatpak
            lowerLow: Theme.catFlatpak
            lowerMid: Theme.accent
            lowerHigh: Theme.accent
        }
        // btop: the graphs' scale, faint, in the corners, over the graph's cells
        LtopGraphTag {
            x: graph.x
            y: graph.y
            lh: box.lh
            pixelSize: 10
            text: M.rate(box.downMax)
        }
        LtopGraphTag {
            x: graph.x
            y: graph.y + graph.height - box.lh
            lh: box.lh
            pixelSize: 10
            text: M.rate(box.upMax)
        }

        LtopSubBox {
            x: box.plan ? box.plan.sub.x : 0
            y: box.plan ? box.plan.sub.y : 0
            width: box.plan ? box.plan.sub.w : 0
            height: box.plan ? box.plan.sub.h : 0
            hue: box.hue
            metrics: box.metrics
            host: box.host
            topLabels: [{ id: "down", side: "l", prio: 50, parts: [{ t: "download" }] }]
            footLabels: [{ id: "up", side: "l", prio: 50, parts: [{ t: "upload" }] }]
        }
        Repeater {
            model: box.plan ? 2 : 0
            delegate: Repeater {
                id: dir
                required property int index
                model: box.plan && box.plan.dirs[dir.index] ? box.plan.dirs[dir.index].lines.length : 0
                delegate: Fig {
                    id: ln
                    required property int index
                    // a turn after the plan's line count fell, the delegate still stands: read nothing
                    readonly property var l: box.plan && box.plan.dirs[dir.index] && box.plan.dirs[dir.index].lines[ln.index] || ({ kind: "", x: 0, y: 0, w: 0 })
                    x: ln.l.x
                    y: ln.l.y
                    width: ln.l.w
                    font.bold: ln.l.kind === "rate"
                    muted: ln.l.kind !== "rate"
                    elide: Text.ElideRight
                    text: box.lineText(dir.index, ln.l.kind)
                }
            }
        }
    }
}

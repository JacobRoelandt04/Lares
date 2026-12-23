pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopCpuBox.qml -- btop's cpu box (Cpu::draw), drawn where LtopLayout's cpuPlan puts it. The header (the box's top
// border) is btop's main header: the title, the preset, the clock, the battery (BAT▲ 85% ■■■■ 3:40 12.4W) and the
// interval (- 1000ms +). The graph holds nothing but its own lines and the uptime, faint, in its lower-left corner. The
// sub-box (the cpu's name and frequency in its border) holds the CPU line (CPU [meter] 12% [temp graph] 45°C 19.5W),
// every core as btop draws it (C0 [its own small graph] 12%, whole percents, no temperature), the GPUs' brief lines when
// the gpu box is hidden, and the load at its foot. The name links to silicon's popup (the CPU profile lives there).
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.cpu || null
    readonly property var t: box.ltop.t
    readonly property var cpu: box.t ? box.t.cpu : null
    readonly property var sens: box.t ? box.t.sensors : null
    readonly property real lh: box.ltop.metrics.lh

    labels: box.ltop.labelsOf("cpu")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("cpu")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }

    Item {
        visible: !!box.plan
        anchors.fill: parent

        LtopMirror {
            x: box.plan ? box.plan.graph.x : 0
            y: box.plan ? box.plan.graph.y : 0
            width: box.plan ? box.plan.graph.w : 0
            height: box.plan ? box.plan.graph.h : 0
            upper: box.ltop.series("cpu." + box.ltop.cfg.cpu.graphUpper)
            lower: box.ltop.series("cpu." + box.ltop.cfg.cpu.graphLower)
            span: box.ltop.span
            seq: box.ltop.seq
            invertLower: box.ltop.cfg.cpu.invertLower
            single: box.ltop.cfg.cpu.singleGraph
            symbol: box.ltop.graphSymbol
            low: Theme.ok
            mid: Theme.warn
            high: Theme.error
        }
        // btop: the uptime, faint, in the graph's lower-left corner (the one text a graph holds), over the graph's cells
        LtopGraphTag {
            x: box.plan ? box.plan.uptime.x - 3 : 0
            y: box.plan ? box.plan.uptime.y : 0
            lh: box.lh
            text: box.cpu ? "up " + M.uptime(box.cpu.uptime) : ""
        }

        LtopSubBox {
            x: box.plan ? box.plan.sub.x : 0
            y: box.plan ? box.plan.sub.y : 0
            width: box.plan ? box.plan.sub.w : 0
            height: box.plan ? box.plan.sub.h : 0
            hue: box.hue
            metrics: box.metrics
            host: box.host
            topLabels: [{ id: "name", side: "l", prio: 50, parts: [{ t: box.ltop.service && box.ltop.service.hello ? box.ltop.service.hello.cpuName : "", elide: 40, act: box.ltop.canOpenSilicon ? "open-silicon" : undefined }] },
                  // the core graphs on / off (round 3): bold while on; on at a narrow width the popup widens for them
                  { id: "graphs", side: "r", prio: 60, on: box.ltop.coreGraphs, parts: [{ t: "graphs", act: "core-graphs" }] },
                  { id: "freq", side: "r", prio: 80, parts: [{ id: "cpufreq", t: "", tpl: box.ltop.shapeOf("cpufreq", "9.99 GHz"), align: "r" }] }]
        }

        // the CPU line
        Fig {
            x: box.plan ? box.plan.line.label.x : 0
            y: box.plan ? box.plan.line.y : 0
            width: box.plan ? box.plan.line.label.w : 0
            font.bold: true
            text: "CPU"
        }
        LtopMeter {
            x: box.plan ? box.plan.line.meter.x : 0
            y: box.plan ? box.plan.line.y + 4 : 0
            width: box.plan ? box.plan.line.meter.w : 0
            height: box.lh - 8
            value: box.cpu ? box.cpu.total / 100 : 0
        }
        Fig {
            x: box.plan ? box.plan.line.pct.x : 0
            y: box.plan ? box.plan.line.y : 0
            width: box.plan ? box.plan.line.pct.w : 0
            horizontalAlignment: Text.AlignRight
            text: box.cpu ? Math.round(box.cpu.total) + "%" : ""
        }
        LtopGraph {
            visible: !!(box.plan && box.plan.line.tempGraph)
            x: visible ? box.plan.line.tempGraph.x : 0
            y: visible ? box.plan.line.y + 2 : 0
            width: visible ? box.plan.line.tempGraph.w : 0
            height: box.lh - 4
            values: visible ? box.ltop.series("cpu.temp") : []
            span: 30
            max: 100
            lineWidth: 1
            low: Theme.ok
            mid: Theme.warn
            high: Theme.error
        }
        Fig {
            visible: !!(box.plan && box.plan.line.temp)
            x: visible ? box.plan.line.temp.x : 0
            y: box.plan ? box.plan.line.y : 0
            width: visible ? box.plan.line.temp.w : 0
            horizontalAlignment: Text.AlignRight
            text: box.sens && box.sens.cpu && box.sens.cpu.c !== null ? Math.round(box.sens.cpu.c) + "°C" : ""
        }
        Fig {
            visible: !!(box.plan && box.plan.line.watts)
            x: visible ? box.plan.line.watts.x : 0
            y: box.plan ? box.plan.line.y : 0
            width: visible ? box.plan.line.watts.w : 0
            horizontalAlignment: Text.AlignRight
            muted: true
            text: box.cpu && box.cpu.watts !== null && box.cpu.watts !== undefined ? box.cpu.watts.toFixed(1) + "W" : ""
        }

        // the cores (btop: each its own small graph, whole percents)
        Repeater {
            model: box.plan ? box.ltop.cores : 0
            delegate: Item {
                id: core
                required property int index
                readonly property var c: box.plan ? box.plan.core : null
                readonly property real v: box.cpu ? box.cpu.cores[core.index] || 0 : 0
                x: core.c ? core.c.x0 + Math.floor(core.index / box.plan.rows) * (core.c.w + core.c.gap) : 0
                y: core.c ? core.c.y0 + (core.index % box.plan.rows) * box.lh : 0
                width: core.c ? core.c.w : 0
                height: box.lh
                Fig {
                    width: core.c ? core.c.nameW : 0
                    muted: true
                    text: "C" + core.index
                }
                LtopGraph {
                    visible: !!core.c && core.c.gw > 0
                    x: core.c ? core.c.nameW + 4 : 0
                    y: 2
                    width: core.c ? core.c.gw : 0
                    height: box.lh - 4
                    values: visible ? box.ltop.series("cpu.core." + core.index) : []
                    span: 40
                    max: 100
                    lineWidth: 1
                    fillAlpha: 0.7
                    low: Theme.ok
                    mid: Theme.warn
                    high: Theme.error
                }
                Fig {
                    x: core.width - width
                    width: core.c ? core.c.pctW : 0
                    horizontalAlignment: Text.AlignRight
                    text: Math.round(core.v) + "%"
                }
            }
        }

        // the GPUs' brief lines (btop's show_gpu_info: only while the gpu box is hidden)
        Repeater {
            model: box.plan && box.ltop.facts ? box.ltop.facts.gpuBrief : 0
            delegate: Item {
                id: gb
                required property int index
                readonly property var g: box.t && box.t.gpus[gb.index] ? box.t.gpus[gb.index] : null
                x: box.plan ? box.plan.load.x : 0
                y: box.plan ? box.plan.gpuY + gb.index * box.lh : 0
                width: box.plan ? box.plan.inner : 0
                height: box.lh
                Fig {
                    id: gname
                    width: 32
                    font.bold: true
                    text: "GPU" + (box.ltop.facts.gpuBrief > 1 ? gb.index : "")
                }
                LtopMeter {
                    visible: !!gb.g && gb.g.state === "read"
                    x: 36
                    y: 4
                    width: Math.max(10, gb.width - 36 - 4 - 36)
                    height: box.lh - 8
                    value: gb.g && gb.g.util !== undefined ? gb.g.util / 100 : 0
                }
                Fig {
                    x: gb.width - width
                    width: gb.g && gb.g.state === "read" ? 36 : gb.width - 36
                    horizontalAlignment: Text.AlignRight
                    muted: !gb.g || gb.g.state !== "read"
                    text: !gb.g ? "" : gb.g.state === "read" ? Math.round(gb.g.util || 0) + "%" : gb.g.state
                }
            }
        }

        Fig {
            x: box.plan ? box.plan.load.x : 0
            y: box.plan ? box.plan.load.y : 0
            width: box.plan ? box.plan.load.w : 0
            muted: true
            text: box.cpu ? "Load avg: " + box.cpu.load.map(x => x.toFixed(2)).join(" ") : ""
        }
    }
}

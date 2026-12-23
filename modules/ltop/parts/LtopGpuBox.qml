pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopGpuBox.qml -- btop's GPU boxes (Gpu::draw), one band per card in ltop's one box, drawn where LtopLayout's
// gpuPlan puts them (the user's screenshots of btop, 2026-12-17, are the reference). A card that is read: its busy graph
// mirrored about its middle on the left, nothing written in it; the sub-box (the card's name, its clock on the right)
// with btop's lines, each only when the card gives the field:
//   GPU [meter] 0% [temp graph] 55°C
//   PWR [meter] 1.72W P-state: P8
//   ENC [meter] 0% │ DEC [meter] 0%
//   vram (its memory clock): Total: / Utilization: and its graph on the left, Used: 341 MiB 4% and its graph on the right
// An iGPU has only the first two (no blank memory line). A card that is not read is one line in the guard's words.
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.gpu || null
    readonly property var gpus: box.ltop.t ? box.ltop.t.gpus : []
    readonly property real lh: box.ltop.metrics.lh

    labels: box.ltop.labelsOf("gpu")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("gpu")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }

    Repeater {
        model: box.plan ? box.plan.bands.length : 0
        delegate: Item {
            id: band
            required property int index
            readonly property var b: box.plan && box.plan.bands[band.index] || ({ read: false, h: 0, rects: [] })
            // a bool, not the plan's object: a drag hands a new plan every step, and a series asked again every step was
            // the drag's biggest cost (round 2's profile)
            readonly property bool read: band.b.read
            readonly property var g: box.gpus[band.index] || null
            readonly property string sid: band.g ? "gpu." + band.g.id + "." : ""
            readonly property real vramPct: band.g && band.g.vramTotal > 0 ? band.g.vramUsed * 100 / band.g.vramTotal : 0
            y: band.b.y || 0
            width: box.contentWidth
            height: band.b.h

            // ---- a card that is not read: one line ----------------------------------------------------------------
            Fig {
                visible: !band.b.read
                width: band.width
                text: !band.g ? "" : band.g.name + "   " + (band.g.state === "asleep" ? "asleep: not read, so it stays asleep" : "awake, left alone: reading it would keep it awake")
                      + (band.g.users && band.g.users.length > 0 ? "   ·   used by " + band.g.users.join(", ") : "")
                color: Theme.textMuted
                elide: Text.ElideRight
            }

            // ---- a card that is read ------------------------------------------------------------------------------
            Item {
                visible: band.b.read
                anchors.fill: parent

                LtopMirror {
                    x: band.b.graph ? band.b.graph.x : 0
                    width: band.b.graph ? band.b.graph.w : 0
                    height: band.b.graph ? band.b.graph.h : 0
                    upper: band.read ? box.ltop.series(band.sid + box.ltop.cfg.gpu.graphUpper) : []
                    lower: band.read ? box.ltop.series(band.sid + box.ltop.cfg.gpu.graphLower) : []
                    span: box.ltop.span
                    seq: box.ltop.seq
                    invertLower: box.ltop.cfg.gpu.invertLower
                    single: box.ltop.cfg.gpu.singleGraph
                    symbol: box.ltop.graphSymbol
                    low: Theme.ok
                    mid: Theme.warn
                    high: Theme.error
                }
                LtopSubBox {
                    x: band.b.sub ? band.b.sub.x : 0
                    // the plan's (LIFT under the band's top): round 2 drew it at 0, 8 px over its lines' foot pad
                    y: band.b.sub ? band.b.sub.y : 0
                    width: band.b.sub ? band.b.sub.w : 0
                    height: band.b.sub ? band.b.sub.h : 0
                    hue: box.hue
                    metrics: box.metrics
                    host: box.host
                    topLabels: [{ id: "name", side: "l", prio: 50, parts: [{ t: band.g ? band.g.name : "", elide: 40 }] },
                          { id: "clock", side: "r", prio: 80, parts: [{ id: "gclock:" + band.index, t: "", tpl: box.ltop.shapeOf("gclock:" + band.index, "9999 MHz"), align: "r" }] }]
                }

                // GPU [meter] 0% [temp graph] 55°C
                Fig {
                    x: band.b.gpu ? band.b.gpu.label.x : 0
                    y: band.b.gpu ? band.b.gpu.y : 0
                    font.bold: true
                    text: "GPU"
                }
                LtopMeter {
                    x: band.b.gpu ? band.b.gpu.meter.x : 0
                    y: band.b.gpu ? band.b.gpu.y + 4 : 0
                    width: band.b.gpu ? band.b.gpu.meter.w : 0
                    height: box.lh - 8
                    value: band.g && band.g.util !== undefined ? band.g.util / 100 : 0
                }
                Fig {
                    x: band.b.gpu ? band.b.gpu.pct.x : 0
                    y: band.b.gpu ? band.b.gpu.y : 0
                    width: band.b.gpu ? band.b.gpu.pct.w : 0
                    horizontalAlignment: Text.AlignRight
                    text: band.g && band.g.util !== undefined ? Math.round(band.g.util) + "%" : ""
                }
                LtopGraph {
                    visible: !!(band.b.gpu && band.b.gpu.tempGraph)
                    x: visible ? band.b.gpu.tempGraph.x : 0
                    y: visible ? band.b.gpu.y + 2 : 0
                    width: visible ? band.b.gpu.tempGraph.w : 0
                    height: box.lh - 4
                    values: visible ? box.ltop.series(band.sid + "temp") : []
                    span: 30
                    max: 100
                    lineWidth: 1
                    low: Theme.ok
                    mid: Theme.warn
                    high: Theme.error
                }
                Fig {
                    visible: !!(band.b.gpu && band.b.gpu.temp)
                    x: visible ? band.b.gpu.temp.x : 0
                    y: band.b.gpu ? band.b.gpu.y : 0
                    width: visible ? band.b.gpu.temp.w : 0
                    horizontalAlignment: Text.AlignRight
                    text: band.g && band.g.tempC !== undefined && band.g.tempC !== null ? Math.round(band.g.tempC) + "°C" : ""
                }

                // PWR [meter] 1.72W P-state: P8
                Item {
                    visible: !!band.b.pwr
                    y: band.b.pwr ? band.b.pwr.y : 0
                    width: band.width
                    height: box.lh
                    Fig {
                        x: band.b.pwr ? band.b.pwr.label.x : 0
                        font.bold: true
                        text: "PWR"
                    }
                    LtopMeter {
                        x: band.b.pwr ? band.b.pwr.meter.x : 0
                        y: 4
                        width: band.b.pwr ? band.b.pwr.meter.w : 0
                        height: box.lh - 8
                        value: band.g && band.g.wattsMax > 0 ? band.g.watts / band.g.wattsMax : 0
                    }
                    Fig {
                        x: band.b.pwr ? band.b.pwr.watts.x : 0
                        width: band.b.pwr ? band.b.pwr.watts.w : 0
                        horizontalAlignment: Text.AlignRight
                        text: band.g && band.g.watts !== undefined && band.g.watts !== null ? (band.g.watts < 10 ? band.g.watts.toFixed(2) : band.g.watts.toFixed(1)) + "W" : ""
                    }
                    Fig {
                        visible: !!(band.b.pwr && band.b.pwr.pstate)
                        x: visible ? band.b.pwr.pstate.x : 0
                        width: visible ? band.b.pwr.pstate.w : 0
                        horizontalAlignment: Text.AlignRight
                        muted: true
                        text: band.g && band.g.pstate ? "P-state: " + band.g.pstate : ""
                    }
                }

                // ENC [meter] 0% │ DEC [meter] 0%
                Item {
                    visible: !!band.b.enc
                    y: band.b.enc ? band.b.enc.y : 0
                    width: band.width
                    height: box.lh
                    Repeater {
                        model: band.b.enc ? 2 : 0
                        delegate: Item {
                            id: ed
                            required property int index
                            readonly property var e: ed.index === 0 ? band.b.enc.enc : band.b.enc.dec
                            readonly property var v: band.g ? (ed.index === 0 ? band.g.enc : band.g.dec) : null
                            width: band.width
                            height: box.lh
                            Fig {
                                x: ed.e.label.x
                                font.bold: true
                                text: ed.index === 0 ? "ENC" : "DEC"
                            }
                            LtopMeter {
                                x: ed.e.meter.x
                                y: 4
                                width: ed.e.meter.w
                                height: box.lh - 8
                                value: ed.v !== null && ed.v !== undefined ? ed.v / 100 : 0
                            }
                            Fig {
                                x: ed.e.pct.x
                                width: ed.e.pct.w
                                horizontalAlignment: Text.AlignRight
                                text: ed.v !== null && ed.v !== undefined ? Math.round(ed.v) + "%" : "—"
                            }
                        }
                    }
                    Fig {
                        x: band.b.enc ? band.b.enc.bar.x : 0
                        color: Theme.textFaint
                        text: "│"
                    }
                }

                // vram: a sub-box of its own (btop's), its memory clock in its border
                Item {
                    visible: !!band.b.vram
                    anchors.fill: parent
                    readonly property var v: band.b.vram || ({ x: 0, y: 0, w: 0 })
                    LtopSubBox {
                        x: parent.v.box ? parent.v.box.x : 0
                        y: parent.v.box ? parent.v.box.y : 0
                        width: parent.v.box ? parent.v.box.w : 0
                        height: parent.v.box ? parent.v.box.h : 0
                        hue: box.hue
                        hueShare: 0.2
                        metrics: box.metrics
                        host: box.host
                        topLabels: [{ id: "title", side: "l", prio: 90, parts: [{ t: "vram" }] },
                              { id: "clock", side: "r", prio: 80, parts: [{ id: "vclock:" + band.index, t: "", tpl: box.ltop.shapeOf("vclock:" + band.index, "99999 MHz"), align: "r" }] }]
                    }
                    // both figures: Total / Utilization (left), Used (right)
                    Item {
                        visible: !!(band.b.vram && band.b.vram.l)
                        anchors.fill: parent
                        Fig {
                            x: band.b.vram && band.b.vram.l ? band.b.vram.l.x : 0
                            y: band.b.vram && band.b.vram.lines ? band.b.vram.lines[0] : 0
                            width: band.b.vram && band.b.vram.l ? band.b.vram.l.w : 0
                            text: band.g ? "Total:" : ""
                            Fig {
                                anchors.right: parent.right
                                text: band.g && band.g.vramTotal ? M.bytes(band.g.vramTotal) : ""
                            }
                        }
                        Fig {
                            visible: !!(band.b.vram && band.b.vram.util)
                            x: visible ? band.b.vram.util.x : 0
                            y: visible ? band.b.vram.util.y : 0
                            width: visible ? band.b.vram.util.w : 0
                            text: "Utilization:"
                            Fig {
                                anchors.right: parent.right
                                text: band.g && band.g.memUtil !== undefined && band.g.memUtil !== null ? Math.round(band.g.memUtil) + "%" : ""
                            }
                        }
                        LtopGraph {
                            visible: !!(band.b.vram && band.b.vram.utilGraph)
                            x: visible ? band.b.vram.utilGraph.x : 0
                            y: visible ? band.b.vram.utilGraph.y + 1 : 0
                            width: visible ? band.b.vram.utilGraph.w : 0
                            height: visible ? band.b.vram.utilGraph.h : 0
                            values: visible ? box.ltop.series(band.sid + "memutil") : []
                            span: box.ltop.span
                            seq: box.ltop.seq
                            symbol: box.ltop.graphSymbol
                            flat: true
                            hideFlat: true
                            max: 100
                            low: Theme.catMultilib
                            mid: Theme.catMultilib
                            high: Theme.catMultilib
                        }
                        Fig {
                            x: band.b.vram && band.b.vram.r ? band.b.vram.r.x : 0
                            y: band.b.vram && band.b.vram.lines ? band.b.vram.lines[0] : 0
                            width: band.b.vram && band.b.vram.r ? band.b.vram.r.w : 0
                            text: "Used:"
                            Fig {
                                anchors.right: parent.right
                                text: band.g && band.g.vramUsed !== undefined ? M.bytes(band.g.vramUsed) + "  " + Math.round(band.vramPct) + "%" : ""
                            }
                        }
                        LtopGraph {
                            visible: !!(band.b.vram && band.b.vram.usedGraph)
                            x: visible ? band.b.vram.usedGraph.x : 0
                            y: visible ? band.b.vram.usedGraph.y + 1 : 0
                            width: visible ? band.b.vram.usedGraph.w : 0
                            height: visible ? band.b.vram.usedGraph.h : 0
                            values: visible ? box.ltop.series(band.sid + "vram") : []
                            span: box.ltop.span
                            seq: box.ltop.seq
                            symbol: box.ltop.graphSymbol
                            flat: true
                            hideFlat: true
                            max: 100
                            low: Theme.catAur
                            mid: Theme.catAur
                            high: Theme.catAur
                        }
                    }
                    // only one of the two (a card that gives its total or its use): one line
                    Fig {
                        visible: !!(band.b.vram && band.b.vram.single)
                        x: visible ? band.b.vram.single.x : 0
                        y: visible ? band.b.vram.single.y : 0
                        width: visible ? band.b.vram.single.w : 0
                        text: !band.g ? "" : band.g.vramTotal ? "VRAM total: " + M.bytes(band.g.vramTotal) : band.g.vramUsed !== undefined ? "VRAM used: " + M.bytes(band.g.vramUsed) : ""
                    }
                }
            }
        }
    }
}

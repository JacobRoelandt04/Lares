pragma ComponentBehavior: Bound

import QtQuick

// =============================================================================
// SilkPrint.qml -- the board's silkscreen with THIS machine's names on it: the baked mask (assets/<geo.MASK>.png, everything that is the same
// on every machine) and, in SceneGeometry.PRINTS' places, the processor's, the graphics card's and the mainboard's own names. `silk` is
// the texture the board shader samples; a name that is not known leaves its place bare.
//
// The mask is a signed distance, so the lettering is drawn large (HI times the mask's texels), its distance taken by two small passes
// (silk_run.frag, silk_print.frag) and printed into the mask exactly as make_silkscreen.py does it. All of it is still: it is drawn once, and
// again when a name changes. A name wider than its place is set smaller, 1 mm short of it at each end (at its full width the CPU's touches the
// connector); a zero is the letter O on the eight's step (the face's own is slashed and reads as another digit at this size).
// =============================================================================
Item {
    id: root

    required property var geo                              // SceneGeometry
    property var names: ({ cpu: "", gpu: "", board: "" })
    readonly property var silk: printed

    visible: false

    readonly property int texelsPerMm: 8
    readonly property int hi: 3
    readonly property int maskW: Math.round((root.geo.BOARD.x1 - root.geo.BOARD.x0) * root.texelsPerMm)
    readonly property int maskH: Math.round((root.geo.BOARD.z1 - root.geo.BOARD.z0) * root.texelsPerMm)

    // each place in the mask (texels, with room for the distance's reach), and where its two pictures stand in the sheet
    readonly property var _slots: {
        let row = 0;
        return root.geo.PRINTS.map(p => {
            const reach = 1.25, x0 = Math.floor((p.x - p.w / 2 - reach - root.geo.BOARD.x0) * root.texelsPerMm), y0 = Math.floor((p.z - p.h / 2 - reach - root.geo.BOARD.z0) * root.texelsPerMm);
            const s = { p: p, x: x0, y: y0, w: Math.ceil((p.w + 2 * reach) * root.texelsPerMm) + 1, h: Math.ceil((p.h + 2 * reach) * root.texelsPerMm) + 1, row: row };
            row += 2 * s.h * root.hi;
            return s;
        });
    }
    readonly property int _sheetW: Math.max(...root._slots.map(s => s.w)) * root.hi
    readonly property int _sheetH: root._slots.reduce((h, s) => h + 2 * s.h * root.hi, 0)
    function _rect(i: int): vector4d {
        const s = root._slots[i];
        return Qt.vector4d(s.x, s.y, s.w, s.h);
    }

    // (a call on a FontMetrics is no dependency on its font: the font is handed in beside it, and a change of it asks again)
    function _box(m: FontMetrics, f: font, t: string): rect { return m.tightBoundingRect(t); }
    function _advance(m: FontMetrics, f: font, t: string): real { return m.advanceWidth(t); }

    component Glyphs: Text {
        color: "white"
        renderType: Text.CurveRendering
        y: -baselineOffset
    }
    component Name: Item {
        id: name
        property string text: ""
        property bool plainZero: false
        property alias font: metrics.font
        property real limit: 0                             // px the ink may be wide
        property int wanted: 10                            // px of the face's size
        property real cx: 0                                // the ink's middle, px of the sheet
        property real cy: 0
        readonly property rect _wide: root._box(probe, probe.font, name.plainZero ? name.text.replace(/0$/, "8") : name.text)
        readonly property rect _ink: root._box(metrics, metrics.font, name.text)
        readonly property int _w: Math.ceil(root._advance(metrics, metrics.font, name.text))
        readonly property int _h: Math.ceil(name._ink.y + name._ink.height) - Math.floor(name._ink.y)
        FontMetrics {
            id: probe
            font.family: name.font.family
            font.variableAxes: name.font.variableAxes
            font.pixelSize: name.wanted
        }
        FontMetrics {
            id: metrics
            font.pixelSize: name._wide.width > name.limit ? Math.max(1, Math.floor(name.wanted * (name.limit - 2 * root.texelsPerMm * root.hi) / name._wide.width)) : name.wanted
        }
        x: Math.round(name.cx - name._w / 2)
        y: Math.round(name.cy - name._h / 2) - Math.floor(name._ink.y)                  // the baseline
        // the runs between the zeros, each where it stands in the whole text
        Repeater {
            model: name.text === "" ? [] : name.plainZero ? name.text.split("0") : [name.text]
            Glyphs {
                required property string modelData
                required property int index
                x: index === 0 ? 0 : root._advance(metrics, metrics.font, name.text.split("0").slice(0, index).join("0") + "0")
                font: metrics.font
                text: modelData
            }
        }
        Repeater {
            model: name.plainZero ? name.text.split("0").length - 1 : 0
            Glyphs {
                id: zero
                required property int index
                readonly property rect o: root._box(metrics, metrics.font, "O")
                readonly property rect eight: root._box(metrics, metrics.font, "8")
                readonly property real fitW: Math.ceil(root._advance(metrics, metrics.font, "8")) / zero.o.width
                readonly property real fitH: zero.eight.height / zero.o.height
                font: metrics.font
                text: "O"
                x: root._advance(metrics, metrics.font, name.text.split("0").slice(0, index + 1).join("0")) - zero.o.x * zero.fitW
                y: zero.eight.y + zero.eight.height - (zero.baselineOffset + zero.o.y + zero.o.height)
                transform: Scale {
                    origin.y: zero.baselineOffset + zero.o.y + zero.o.height
                    xScale: zero.fitW
                    yScale: zero.fitH
                }
            }
        }
    }

    Item {
        id: sheet
        width: root._sheetW
        height: root._sheetH
        visible: false
        Repeater {
            model: root._slots
            Item {
                id: slot
                required property var modelData
                readonly property var p: slot.modelData.p
                readonly property string text: String(root.names[slot.p.key] || "").toUpperCase()
                readonly property real cx: ((slot.p.x - root.geo.BOARD.x0) * root.texelsPerMm - slot.modelData.x) * root.hi
                readonly property real cy: ((slot.p.z - root.geo.BOARD.z0) * root.texelsPerMm - slot.modelData.y) * root.hi
                y: slot.modelData.row
                Name {
                    text: slot.p.sheetOnly ? "" : slot.text
                    plainZero: true
                    font.family: "Audiowide"
                    wanted: Math.round(slot.p.size * 1.30 * root.texelsPerMm * root.hi)
                    limit: (slot.p.w + 0.1) * root.texelsPerMm * root.hi
                    cx: slot.cx
                    cy: slot.cy
                }
                Name {
                    text: slot.text
                    font.family: "Bahnschrift"
                    font.variableAxes: ({ wght: 420, wdth: 100 })
                    wanted: Math.round(slot.p.size * 1.34 * root.texelsPerMm * root.hi)
                    limit: (slot.p.w + 0.1) * root.texelsPerMm * root.hi
                    cx: slot.cx
                    cy: slot.cy + slot.modelData.h * root.hi
                }
            }
        }
    }
    ShaderEffectSource {
        id: ink
        sourceItem: sheet
        textureSize: Qt.size(root._sheetW, root._sheetH)
        smooth: false
        visible: false
    }
    ShaderEffect {
        id: run
        width: root._sheetW
        height: root._sheetH
        visible: false
        blending: false
        vertexShader: "../shaders/silk_run.vert.qsb"
        fragmentShader: "../shaders/silk_run.frag.qsb"
        property var ink: ink
        property size size: Qt.size(root._sheetW, root._sheetH)
    }
    ShaderEffectSource {
        id: runs
        sourceItem: run
        textureSize: Qt.size(root._sheetW, root._sheetH)
        smooth: false
        visible: false
    }
    // this board's mask (tools/silicon/make_silkscreen.py)
    Image {
        id: baked
        source: "../assets/" + root.geo.MASK + ".png"
        smooth: false
        visible: false
    }
    ShaderEffect {
        id: stamp
        width: root.maskW
        height: root.maskH
        visible: false
        blending: false
        vertexShader: "../shaders/silk_print.vert.qsb"
        fragmentShader: "../shaders/silk_print.frag.qsb"
        property var silk: baked
        property var runs: runs
        property size size: Qt.size(root.maskW, root.maskH)
        property size sheet: Qt.size(root._sheetW, root._sheetH)
        property vector4d slot0: root._rect(0)
        property vector4d slot1: root._rect(1)
        property vector4d slot2: root._rect(2)
        property vector4d rows: Qt.vector4d(root._slots[0].row, root._slots[1].row, root._slots[2].row, 0)
    }
    ShaderEffectSource {
        id: printed
        sourceItem: stamp
        textureSize: Qt.size(root.maskW, root.maskH)
        mipmap: true
        smooth: true
        visible: false
    }
}

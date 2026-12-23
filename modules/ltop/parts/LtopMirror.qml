pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

import "../../common/theme"

// =============================================================================
// LtopMirror.qml -- btop's split graph (the cpu and gpu boxes; net's download over upload): an upper graph and a lower
// one, each half the height. With `invertLower` (btop's cpu_invert_lower; ltop.jsonc, default true: the user's look) the
// lower hangs from the middle line, so the two grow outward from it; `single` (btop's cpu_single_graph) is one graph
// over the whole height. Colours: the upper's gradient, the lower's own (`lowerLow` ... default the same). The middle
// line is btop's: dotted, faint, under both halves.
// =============================================================================
Item {
    id: mg

    property var upper: []
    property var lower: mg.upper
    property real max: 100
    property real lowerMax: mg.max
    property int span: 120
    property bool invertLower: true
    property bool single: false
    property string symbol: "smooth"
    property color low: "green"
    property color mid: "yellow"
    property color high: "red"
    property color lowerLow: mg.low
    property color lowerMid: mg.mid
    property color lowerHigh: mg.high
    property real lineWidth: 1.5
    // the samples' absolute count (LtopGraph: the dot grid's groups), and one colour a half in dots / blocks (net)
    property int seq: 0
    property bool flat: false
    // how many of the newest samples the halves draw (LtopGraph.shown: the span, or more for dots at a wide width)
    readonly property int shown: upperGraph.shown

    // One dashed path, not a Repeater of dots: a resize changes its length, never its delegates.
    Shape {
        visible: !mg.single
        y: Math.round(mg.height / 2) - 1
        width: mg.width
        height: 2
        preferredRendererType: Shape.GeometryRenderer
        ShapePath {
            strokeWidth: 1
            strokeColor: Theme.border
            strokeStyle: ShapePath.DashLine
            dashPattern: [2, 3]
            fillColor: "transparent"
            startX: 0
            startY: 1.5
            PathLine {
                x: mg.width
                y: 1.5
            }
        }
    }

    LtopGraph {
        id: upperGraph
        x: 0
        y: 0
        width: mg.width
        height: mg.single ? mg.height : Math.round(mg.height / 2)
        values: mg.upper
        max: mg.max
        span: mg.span
        seq: mg.seq
        flat: mg.flat
        symbol: mg.symbol
        lineWidth: mg.lineWidth
        low: mg.low
        mid: mg.mid
        high: mg.high
    }
    LtopGraph {
        visible: !mg.single
        x: 0
        y: Math.round(mg.height / 2)
        width: mg.width
        height: mg.height - Math.round(mg.height / 2)
        values: mg.lower
        max: mg.lowerMax
        span: mg.span
        seq: mg.seq
        flat: mg.flat
        invert: mg.invertLower
        symbol: mg.symbol
        lineWidth: mg.lineWidth
        low: mg.lowerLow
        mid: mg.lowerMid
        high: mg.lowerHigh
    }
}

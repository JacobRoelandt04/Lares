pragma ComponentBehavior: Bound

import QtQuick

// =============================================================================
// MirrorGraph.qml -- btop's split cpu / gpu graph in the STYLE stills: an upper graph and a
// lower one, each half the height. With `invertLower` (btop's cpu_invert_lower, the user's
// choice) the lower one hangs upside down from the middle line, so the two grow outward from it:
// a mirror about the x axis. `single` is btop's cpu_single_graph: one graph over the whole height.
// The planned ltop.jsonc keys: graphUpper, graphLower, invertLower, singleGraph (per box).
// =============================================================================
Item {
    id: mg

    property var upper: []
    property var lower: mg.upper
    property bool invertLower: true
    property bool single: false
    property string symbol: "smooth"
    property real fillAlpha: 0.55

    Graph {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: mg.single ? parent.height : Math.round(parent.height / 2)
        values: mg.upper
        symbol: mg.symbol
        fillAlpha: mg.fillAlpha
    }
    Graph {
        visible: !mg.single
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: parent.height - Math.round(parent.height / 2)
        values: mg.lower
        invert: mg.invertLower
        symbol: mg.symbol
        fillAlpha: mg.fillAlpha
    }
}

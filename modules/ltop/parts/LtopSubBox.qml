pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"
import "../../common/components/Mix.js" as Mix
import "../data/LtopLayout.js" as L

// =============================================================================
// LtopSubBox.qml -- btop's inner boxes (the cpu's core list, a GPU's figures, its vram, net's download / upload): a
// shallow carve on the card, its title (and a figure: the clock, the frequency) notched into its top border, an optional
// label on its foot. Placed by its box's plan; draws nothing inside (the box draws the lines on top). A carved item's
// surfaceColor is its ground: the card's fill.
// =============================================================================
Item {
    id: sb

    property var topLabels: []
    property var footLabels: []
    property var host: null
    property var metrics: null
    property color hue: Theme.accent
    property real hueShare: 0.3
    property color ground: Theme.listBox

    ShadowBox {
        anchors.fill: parent
        baseRadius: 7
        surfaceColor: sb.ground
        backgroundColor: sb.ground
        shadowColor: Mix.c(Theme.border, sb.hue, sb.hueShare)
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 2
    }
    LtopLabels {
        visible: sb.topLabels.length > 0
        x: 8
        y: -Math.round(L.NOTCH.h / 2)
        width: sb.width - 16
        specs: sb.topLabels
        metrics: sb.metrics
        host: sb.host
        ground: sb.ground
    }
    LtopLabels {
        visible: sb.footLabels.length > 0
        x: 8
        y: sb.height - Math.round(L.NOTCH.h / 2)
        width: sb.width - 16
        specs: sb.footLabels
        metrics: sb.metrics
        host: sb.host
        ground: sb.ground
    }
}

pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"

// =============================================================================
// LtopMeter.qml -- a carved slot with a fill: btop's meters. `value` 0..1; the fill takes the low -> high colour at its
// value (btop's gradient meters), or `fill` when set. `ground` is the colour the slot sits on (a carved item's
// surfaceColor is its ground). No Behavior: a meter moves once a beat, with its figure.
// =============================================================================
Item {
    id: m

    property real value: 0
    property color ground: Theme.listBox
    property color low: Theme.ok
    property color mid: Theme.warn
    property color high: Theme.error
    property color fill: m._grad(m.value)
    property bool fixedFill: false

    function _mix(a: color, b: color, f: real): color {
        return Qt.rgba(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, 1);
    }
    function _grad(v: real): color {
        return v < 0.5 ? m._mix(m.low, m.mid, v * 2) : m._mix(m.mid, m.high, (v - 0.5) * 2);
    }

    ShadowBox {
        anchors.fill: parent
        baseRadius: Math.min(m.width, m.height) / 2
        surfaceColor: m.ground
        backgroundColor: Theme.panelSunk
        shadowColor: Theme.border
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 2

        Rectangle {
            readonly property real inset: 2
            readonly property real v: Math.max(0, Math.min(1, isNaN(m.value) ? 0 : m.value))
            visible: v > 0
            x: inset
            y: inset
            width: Math.max(height, (parent.width - 2 * inset) * v)
            height: parent.height - 2 * inset
            radius: height / 2
            color: m.fill
        }
    }
}

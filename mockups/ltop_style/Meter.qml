pragma ComponentBehavior: Bound

import QtQuick

import "../modules/common/components"
import "../modules/common/theme"

// =============================================================================
// Meter.qml -- a carved slot with a fill (the STYLE mockups' bar meter). `value` 0..1; the fill
// takes the low -> high colour at its value (btop's gradient meters), or `color` when set.
// `vertical` fills from the foot (the skeuomorphic core bank). `ground` is the colour the slot
// sits on (a carved item's surfaceColor is the ground it sits on).
// =============================================================================
Item {
    id: m

    property real value: 0.5
    property bool vertical: false
    property color ground: Theme.listBox
    property color fill: m._grad(m.value)
    property real radius: Math.min(width, height) / 2

    function _mix(a: color, b: color, f: real): color {
        return Qt.rgba(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, 1);
    }
    function _grad(v: real): color {
        return v < 0.5 ? m._mix(Theme.ok, Theme.warn, v * 2) : m._mix(Theme.warn, Theme.error, (v - 0.5) * 2);
    }

    ShadowBox {
        anchors.fill: parent
        baseRadius: m.radius
        surfaceColor: m.ground
        backgroundColor: Theme.panelSunk
        shadowColor: Theme.border
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 2

        Rectangle {
            readonly property real inset: 2
            x: inset
            y: m.vertical ? parent.height - inset - height : inset
            width: m.vertical ? parent.width - 2 * inset : Math.max(height, (parent.width - 2 * inset) * m.value)
            height: m.vertical ? Math.max(width, (parent.height - 2 * inset) * m.value) : parent.height - 2 * inset
            radius: Math.min(width, height) / 2
            color: m.fill
        }
    }
}

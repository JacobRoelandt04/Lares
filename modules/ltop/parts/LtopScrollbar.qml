pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"

// =============================================================================
// LtopScrollbar.qml -- btop's thin scrollbar beside the process list: a carved groove with a thumb that shows where the
// view stands (`position` 0..1 of the content's top, `extent` the share in view) and can be dragged (`dragged(f)`: the
// content's top as a share). Clicking the groove pages toward the click. The thumb follows the list; it has no clock.
// =============================================================================
Item {
    id: sb

    property real position: 0
    property real extent: 1
    signal dragged(real f)

    readonly property real thumbH: Math.max(12, Math.min(sb.height, sb.height * sb.extent))
    readonly property real thumbY: Math.round(Math.max(0, Math.min(1, sb.position / Math.max(0.0001, 1 - sb.extent))) * (sb.height - sb.thumbH))

    ShadowBox {
        anchors.fill: parent
        baseRadius: sb.width / 2
        surfaceColor: Theme.listBox
        backgroundColor: Theme.panelSunk
        shadowColor: Theme.border
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 2
    }
    Rectangle {
        x: 1
        y: sb.thumbY + 1
        width: sb.width - 2
        height: sb.thumbH - 2
        radius: width / 2
        color: Theme.textFaint
    }
    MouseArea {
        anchors.fill: parent
        property real grab: -1
        onPressed: ev => {
            if (ev.y >= sb.thumbY && ev.y <= sb.thumbY + sb.thumbH)
                grab = ev.y - sb.thumbY;
            else {
                grab = sb.thumbH / 2;
                sb._to(ev.y - grab);
            }
        }
        onPositionChanged: ev => {
            if (grab >= 0)
                sb._to(ev.y - grab);
        }
        onReleased: grab = -1
    }
    function _to(top: real): void {
        const room = Math.max(1, sb.height - sb.thumbH);
        sb.dragged(Math.max(0, Math.min(1, top / room)) * (1 - sb.extent));
    }
}

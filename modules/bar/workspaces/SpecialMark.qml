pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects

import "../../common/components"

// =============================================================================
// SpecialMark.qml -- the mark of a special workspace (a scratchpad): a small carved diamond past the last dot of the groove, off the rail,
// because a special workspace is a layer over the numbered ones and no place among them.
//
// Carved like a dot and lit like one: empty while the workspace is out of sight, the ball's colour and glow in it while this screen shows it.
// There is ONE, however many special workspaces there are (the host says which: FocusedScreen.specials, the last shown first), and none
// while there is none (workspaces.jsonc `special`).
//
// It stands against the groove's end, at the host's `x: groove.width`, and reads every size and colour from it, so the two are one drawing.
// The host gives it its room (`implicitWidth`, the end of the mark as far from the edge as the last dot is) and `reveal`, the share of that
// room it has now: the island's own clock, on which the mark fades in and out.
// =============================================================================
Item {
    id: root

    // The Workspaces it belongs to, and the special workspace a click shows or hides ("" none).
    required property Workspaces groove
    property string name: ""
    // This screen shows it.
    property bool lit: false
    property real reveal: 1

    // ---- the drawing, px before the groove's `sizeScale` ----------------------
    property real markSize: 9                    // the diamond from side to side
    property real fillSize: 10.5                 // the lit one, a little over its slot as the ball is over a dot
    property real cornerRadius: 1.6
    property real gap: 7                         // between the last dot's edge and the diamond's tip
    property int litMs: 200

    readonly property real _k: root.groove.sizeScale
    // from its middle to a tip: half a rounded square's diagonal
    readonly property real _tip: ((root.markSize / 2 - root.cornerRadius) * Math.SQRT2 + root.cornerRadius) * root._k
    // from the last dot's middle to its own, whole px as the dots stand on
    readonly property int _step: Math.round(root.groove.scDot / 2 + root.gap * root._k + root._tip)
    readonly property real _middle: root._step - root.groove.scPad

    // Where its middle is in `item`, [x, y]: what a probe clicks.
    function middleIn(item: Item): var {
        const p = root.mapToItem(item, root._middle, root.groove.lineCenter);
        return [p.x, p.y];
    }

    implicitWidth: Math.round(root._step + root._tip - root.groove.scDot / 2)
    width: root.implicitWidth
    height: root.groove.height
    opacity: root.reveal
    visible: root.reveal > 0

    property real _litF: root.lit ? 1 : 0
    Behavior on _litF {
        NumberAnimation {
            duration: root.litMs
            easing.type: Easing.OutCubic
        }
    }

    Item {
        x: root._middle
        y: root.groove.lineCenter
        rotation: 45

        ShadowBox {
            anchors.centerIn: parent
            baseWidth: root.markSize * root._k
            baseHeight: baseWidth
            baseRadius: root.cornerRadius * root._k
            backgroundColor: root.groove.grooveColor
            bevelColor: root.groove.grooveBevelColor
            shadowColor: root.groove.grooveShadowColor
            bevelWidth: root.groove.grooveBevelWidth * root._k
            shadowWidth: root.groove.grooveShadowWidth * root._k
            bevelEasing: root.groove.grooveBevelEasing
            shadowEasing: root.groove.grooveGradientEasing
        }
        Item {
            anchors.centerIn: parent
            width: root.fillSize * root._k
            height: width
            scale: 0.5 + 0.5 * root._litF
            opacity: root._litF
            visible: root._litF > 0
            RectangularShadow {
                anchors.fill: parent
                radius: root.cornerRadius * root._k
                blur: root.groove.ballShadowBlur * 30
                color: Qt.alpha(root.groove.ballShadowColor, root.groove.ballShadowOpacity)
            }
            Rectangle {
                anchors.fill: parent
                radius: root.cornerRadius * root._k
                color: root.groove.ballColor
                antialiasing: true
            }
        }
    }

    MouseArea {
        x: root._middle - width / 2
        y: root.groove.lineCenter - height / 2
        width: 2 * root._tip + 8
        height: width
        enabled: root.name !== ""
        cursorShape: Qt.PointingHandCursor
        onClicked: root.groove.toggleSpecial(root.name)
    }
}

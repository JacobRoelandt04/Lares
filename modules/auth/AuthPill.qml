pragma ComponentBehavior: Bound

import QtQuick

import "../common/components"

// =============================================================================
// AuthPill.qml -- the auth card on a plate of its own (ShellPlate): what AuthPillWindow puts
// on the Overlay layer over a fullscreen window, and what a mockup stands in
// for that window with. The box is the card plus a padding on every side; its
// size is its own (width/height), its ring and shadow lie outside it.
//
// It eases in (presence only) when it appears. Whatever the pointer must be
// over to arm the card is this whole box (`armTarget`), not just the card.
// =============================================================================
Item {
    id: pill

    property var broker: null
    property string requestId: ""
    property PasswordBuffer buffer: null
    property var privacy: null
    property var look: null
    property real boxWidth: 380
    property real padding: 12
    // the pill's px per frame px (its scale ratio): the plate's ring and shadow stay a popup's
    property real ratio: 1
    property string fontFamily: "Inter"
    readonly property alias card: authCard

    width: pill.boxWidth
    height: Math.ceil(card.implicitHeight + 2 * pill.padding)

    property real _in: 0
    Behavior on _in {
        NumberAnimation {
            duration: 160
            easing.type: Easing.OutCubic
        }
    }
    Component.onCompleted: pill._in = 1
    opacity: pill._in

    ShellPlate {
        anchors.fill: parent
        ratio: pill.ratio
    }

    AuthCard {
        id: authCard
        x: pill.padding
        y: pill.padding
        width: pill.width - 2 * pill.padding
        broker: pill.broker
        requestId: pill.requestId
        buffer: pill.buffer
        privacy: pill.privacy
        look: pill.look
        showHeader: true
        armTarget: pill
        fontFamily: pill.fontFamily
        fieldHeight: pill.look ? pill.look.pillFieldHeight : 44
        fieldRadius: pill.look ? pill.look.pillFieldRadius : 22
        dotSize: pill.look ? pill.look.pillDotSize : 9
        glyphSize: pill.look ? pill.look.pillGlyphSize : 28
    }
}

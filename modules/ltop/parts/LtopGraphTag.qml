import QtQuick

import "../../common/theme"

// LtopGraphTag.qml -- a faint figure printed OVER a graph (the cpu's uptime, net's scales). btop's text replaces the cells
// it is printed on, so no line ever runs through it; here a patch of the box's own fill stands under the text for the
// same effect (round 2: a net peak crossed the scale's first digit). The patch is the text's own size plus 3 px a side.
Item {
    id: tag
    property alias text: t.text
    property real lh: 16
    property real pixelSize: 11
    implicitWidth: t.text === "" ? 0 : Math.ceil(t.implicitWidth) + 6
    implicitHeight: tag.lh
    width: tag.implicitWidth
    height: tag.implicitHeight

    Rectangle {
        anchors.fill: parent
        visible: t.text !== ""
        radius: 3
        color: Theme.listBox
    }
    LtopFig {
        id: t
        x: 3
        height: tag.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
        font.pixelSize: tag.pixelSize
        color: Theme.textFaint
    }
}

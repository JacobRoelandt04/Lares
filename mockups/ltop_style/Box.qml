pragma ComponentBehavior: Bound

import QtQuick

import "../modules/common/components"
import "../modules/common/theme"

// =============================================================================
// Box.qml -- the dense style's box: a carved ShadowBox with btop's title notched into its top
// edge ("¹cpu": the key that toggles it, then its name) and an optional right-hand note.
// Children go in `body` (inset by the card padding, below the notch).
// =============================================================================
Item {
    id: b

    property string title: ""
    property string key: ""
    property string note: ""
    property real pad: 10
    default property alias body: inner.data

    ShadowBox {
        id: box
        anchors.fill: parent
        anchors.topMargin: 7
        baseRadius: 10
        surfaceColor: Theme.surface
        backgroundColor: Theme.listBox
        shadowColor: Theme.border
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 3

        Item {
            id: inner
            anchors.fill: parent
            anchors.margins: b.pad
            anchors.topMargin: b.pad + 2
        }
    }

    component Notch: Rectangle {
        id: notch
        property alias label: t.text
        property alias sup: s.text
        height: 15
        width: row.implicitWidth + 12
        radius: 7
        color: Theme.surface
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 1
            Text {
                id: s
                visible: s.text !== ""
                font.family: "Audiowide"
                font.pixelSize: 8
                color: Theme.accent
            }
            Text {
                id: t
                font.family: "Audiowide"
                font.pixelSize: 11
                color: Theme.textPrimary
            }
        }
    }

    Notch {
        x: 14
        y: 0
        label: b.title
        sup: b.key
    }
    Notch {
        visible: b.note !== ""
        x: b.width - width - 14
        y: 0
        label: b.note
        sup: ""
    }
}

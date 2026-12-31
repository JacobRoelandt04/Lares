import QtQuick

import "../../../common/theme"
import "../../../common/components"
import "../../../common/components/Mix.js" as Mix

// =============================================================================
// PlayerNameChip.qml -- whose music this is ("SPOTIFY"), on the figures line beside the fidelity chip and in its type.
//
// With one player it is a label, carved like that chip. With more than one it stands proud and points down: a button (`clicked`), and the
// popup opens the list of them under it. No name: no chip, no room.
// =============================================================================
Item {
    id: chip

    property string name: ""
    property bool choosable: false
    property real listScale: 1.0
    property string fontFamily: "Inter"
    // The widest it may be; a longer name is cut at its end.
    property real maxWidth: 220

    signal clicked()

    property color surfaceColor: Theme.surface
    property color chipColor: Theme.headerBox
    property color bevelColor: Theme.bevel
    property color shadowColor: Theme.border
    property color mutedColor: Theme.textMuted
    property color accentColor: Theme.accent

    // PlayerFidelityChip's own measures: the two stand side by side.
    property real chipRadius: 6
    property real padH: 8
    property real padV: 4
    property real fontPixelSize: 10
    property real letterSpacing: 0.8
    property real chevronSize: 10
    property real chevronGap: 5

    readonly property real _s: Math.max(0.2, chip.listScale)
    readonly property real _chevronRoom: chip.choosable ? (chip.chevronSize + chip.chevronGap) * chip._s : 0
    visible: chip.name !== ""
    // Measured beside the label, not by it: a Text that is cut to the chip's width would say its own size back.
    TextMetrics {
        id: whole
        font: label.font
        text: label.text
    }
    implicitWidth: chip.name !== "" ? Math.min(chip.maxWidth, Math.ceil(whole.advanceWidth - chip.letterSpacing * chip._s) + chip.padH * 2 * chip._s + chip._chevronRoom) : 0
    implicitHeight: chip.name !== "" ? Math.ceil(label.implicitHeight) + chip.padV * 2 * chip._s : 0

    ShadowBox {
        anchors.fill: parent
        visible: !chip.choosable
        baseRadius: chip.chipRadius * chip._s
        backgroundColor: chip.chipColor
        bevelColor: chip.bevelColor
        shadowColor: chip.shadowColor
        bevelWidth: 1
        shadowWidth: 3
    }
    RaisedButton {
        id: plate
        anchors.fill: parent
        visible: chip.choosable
        minWidth: 0
        radius: chip.chipRadius * chip._s
        shadowWidth: 3
        bevelWidth: 1
        onClicked: chip.clicked()
    }
    Text {
        id: label
        x: chip.padH * chip._s
        y: Math.round((chip.height - label.height) / 2) + (chip.choosable ? plate._press : 0)
        width: chip.width - chip.padH * 2 * chip._s - chip._chevronRoom + chip.letterSpacing * chip._s
        text: chip.name.toUpperCase()
        color: Mix.c(chip.mutedColor, chip.accentColor, chip.choosable ? plate._hoverF : 0)
        elide: Text.ElideRight
        font.family: chip.fontFamily
        font.pixelSize: chip.fontPixelSize * chip._s
        font.bold: true
        font.letterSpacing: chip.letterSpacing * chip._s
    }
    Chevron {
        visible: chip.choosable
        size: chip.chevronSize * chip._s
        thickness: 1.5
        color: label.color
        x: chip.width - chip.padH * chip._s - width
        y: Math.round((chip.height - height) / 2) + plate._press
    }
}

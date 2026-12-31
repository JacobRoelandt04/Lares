pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../../common/components"
import "../../common/components/Mix.js" as Mix
import ".."

// The receiver's name opens its settings. The cast icon always starts it in one click.
Item {
    id: chip
    objectName: "castChip"

    property alias clock: card.clock
    property alias order: card.order
    property alias seed: card.seed
    property var service: null
    property PanoramaStyle style: PanoramaStyle {}
    property string fontFamily: "Inter"
    property string deviceId: ""
    property string deviceName: ""
    property bool selected: false
    property rect slot: Qt.rect(0, 0, 0, 0)
    signal configure()

    readonly property string status: chip.service ? chip.service.castStatusText(chip.deviceId) : ""
    readonly property string notice: chip.service ? chip.service.castNoticeFor(chip.deviceId) : ""
    readonly property bool busy: chip.status !== ""
    readonly property bool moonlight: chip.deviceId === "moonlight"
    readonly property var prefs: chip.service && chip.deviceId ? chip.service.castKeeper.preferences(chip.deviceId) : null
    readonly property string summary: {
        if (chip.notice || chip.status)
            return chip.notice || chip.status;
        if (!chip.prefs)
            return "";
        const q = chip.prefs.quality;
        return (chip.moonlight ? (chip.prefs.mirror ? "Mirror" : "Extend") : "Miracast") + " · " + q.res.split("x")[1] + "p" + q.fps;
    }

    x: chip.slot.x
    y: chip.slot.y
    width: chip.slot.width
    height: chip.slot.height

    TileFace {
        id: card
        objectName: "receiverFace"
        metrics: chip.style
        ShadowBox {
            anchors.fill: parent
            baseRadius: chip.style.tileRadius
            bevelWidth: chip.style.tileBevel
            shadowWidth: chip.style.tileShadow
            backgroundColor: chip.selected ? Mix.c(Theme.panelSunk, Theme.accent, 0.13) : Theme.panelSunk
            bevelColor: Theme.bevel
            shadowColor: Theme.border
        }
        Column {
            x: chip.style.castChipPad
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, castButton.x - x - 5)
            spacing: 1
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: chip.deviceName
                color: Theme.textPrimary
                font.family: chip.fontFamily
                font.pixelSize: chip.style.tileLabelSize
                font.bold: true
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: chip.summary
                color: chip.notice ? Theme.error : Theme.textMuted
                font.family: chip.fontFamily
                font.pixelSize: chip.style.figureSize
            }
        }
        MouseArea {
            objectName: "castSettings"
            height: parent.height
            width: castButton.x
            enabled: !!chip.service && !chip.service.castActive
            Accessible.name: chip.deviceName + " settings"
            Accessible.role: Accessible.Button
            onClicked: {
                if (chip.notice)
                    chip.service.castDismissNotice();
                chip.configure();
            }
        }
        PanoButton {
            id: castButton
            objectName: "castButton"
            width: 32
            height: chip.style.buttonHeight
            x: chip.width - width - 7
            anchors.verticalCenter: parent.verticalCenter
            enabled: !!chip.service && (!chip.service.castActive || chip.busy)
            opacity: enabled ? 1 : 0.45
            text: String.fromCodePoint(chip.busy ? 0xF04DB : 0xF0118)
            Accessible.name: (chip.busy ? "Stop " : "Cast to ") + chip.deviceName
            fontFamily: "Symbols Nerd Font"
            fontPixelSize: chip.style.castMarkSize
            bold: false
            horizontalPadding: 0
            minWidth: 0
            accent: chip.moonlight && !chip.busy
            onClicked: {
                if (chip.busy)
                    chip.service.castStop();
                else
                    chip.service.castStart(chip.deviceId);
            }
        }
    }
}

pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"
import "../data/LtopModel.js" as M

// =============================================================================
// LtopSignalDialog.qml -- btop's two dialogs as one raised card: the confirm ("Send SIGTERM to firefox (1400)?", No and
// Yes, Yes the default: Enter / y; Escape / n cancel) and the signal list (s: up / down or a click picks, Enter sends).
// Another user's process then asks for the password in the shell's auth toast (LtopService, PasswordAsk).
// =============================================================================
Item {
    id: dlg

    property var dialog: null
    signal accepted
    signal cancelled
    signal picked(int index)

    readonly property bool list: !!dlg.dialog && dlg.dialog.kind === "signals"
    implicitWidth: 340
    implicitHeight: Math.ceil(col.implicitHeight) + 28
    width: dlg.implicitWidth
    height: dlg.implicitHeight

    // Clicks on the card stay on it; the area also keeps clicks off the rows under it.
    MouseArea {
        anchors.fill: parent
        cursorShape: undefined
    }
    ShadowBox {
        anchors.fill: parent
        raised: true
        baseRadius: 14
        surfaceColor: Theme.listBox
        backgroundColor: Theme.surface
        shadowColor: Theme.shadowDeep
        bevelColor: Theme.bevel
        shadowWidth: 5
        bevelWidth: 1.5
    }
    Column {
        id: col
        x: 14
        y: 14
        width: dlg.width - 28
        spacing: 10
        LtopFig {
            width: col.width
            wrapMode: Text.Wrap
            font.pixelSize: 13
            text: !dlg.dialog ? "" : dlg.list ? "Send a signal to " + dlg.dialog.name + " (" + dlg.dialog.pid + ")"
                  : "Send " + M.signalName(dlg.dialog.sig) + " to " + dlg.dialog.name + " (" + dlg.dialog.pid + ")?"
        }
        Column {
            visible: dlg.list
            width: col.width
            Repeater {
                model: M.SIGNALS.length
                delegate: Rectangle {
                    id: sr
                    required property int index
                    readonly property bool on: !!dlg.dialog && dlg.dialog.idx === sr.index
                    width: col.width
                    height: 20
                    radius: 5
                    color: sr.on ? Theme.accent : "transparent"
                    LtopFig {
                        x: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: sr.on ? Theme.textOnAccent : Theme.textPrimary
                        text: M.SIGNALS[sr.index][0] + "   " + M.SIGNALS[sr.index][1]
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: dlg.picked(sr.index)
                        onDoubleClicked: {
                            dlg.picked(sr.index);
                            dlg.accepted();
                        }
                    }
                }
            }
        }
        Row {
            anchors.right: parent.right
            spacing: 8
            RaisedButton {
                text: dlg.list ? "Cancel" : "No"
                surfaceColor: Theme.listBox
                onClicked: dlg.cancelled()
            }
            RaisedButton {
                text: dlg.list ? "Send" : "Yes"
                accent: true
                surfaceColor: Theme.listBox
                onClicked: dlg.accepted()
            }
        }
    }
}

import QtQuick

import "../../common/components"
import "../../common/theme"

// =============================================================================
// CopyButton.qml -- a panel button that copies a password. It goes to the clipboard marked as a secret (TextCopier), so the clipboard
// history keeps no copy. The label answers for a moment: "Copied", or "Not copied" in the warning ink. The widest word's room is
// reserved, so the answer never shifts the row.
// =============================================================================
PanelButton {
    id: btn

    property string secret: ""
    property alias command: copier.command
    // "", "ok" or "failed": the answer on show
    property string answer: ""

    readonly property string _label: "Copy password"

    visible: btn.secret !== ""
    text: btn.answer === "ok" ? "Copied" : btn.answer === "failed" ? "Not copied" : btn._label
    textColor: btn.answer === "failed" ? Theme.warn : Theme.textPrimary
    minWidth: Math.ceil(reserve.advanceWidth) + 2 * btn.horizontalPadding + 2
    onClicked: copier.copy(btn.secret, true, ok => {
        btn.answer = ok ? "ok" : "failed";
        answerTimer.restart();
    })
    onSecretChanged: btn.answer = ""

    TextMetrics {
        id: reserve
        font.family: btn.fontFamily
        font.pixelSize: btn.fontPixelSize
        font.bold: true
        text: btn._label
    }
    TextCopier { id: copier }
    Timer {
        id: answerTimer
        interval: 1600
        onTriggered: btn.answer = ""
    }
}

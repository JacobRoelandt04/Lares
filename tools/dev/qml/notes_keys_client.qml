import QtQuick
import Quickshell

// =============================================================================
// notes_keys_client -- the app beside the notes popup, for tools/dev/notes_keys_env_probe.sh: an ordinary toplevel that
// says every click, wheel and key it gets ("NKC click x y", "NKC wheel dy", "NKC key <text>"), and "NKC ready" once it
// is mapped. Its title is NKC_TITLE (default `lares-nkc`): the runner finds it by title. A bare run (no NKC_RUN) quits.
// =============================================================================
Scope {
    id: root
    readonly property bool run: Quickshell.env("NKC_RUN") === "1"

    FloatingWindow {
        id: win
        visible: root.run
        title: Quickshell.env("NKC_TITLE") || "lares-nkc"
        implicitWidth: 800
        implicitHeight: 600
        color: "#203040"

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onPressed: mouse => console.log("NKC click " + Math.round(mouse.x) + " " + Math.round(mouse.y))
            onWheel: wheel => console.log("NKC wheel " + wheel.angleDelta.y + " " + wheel.pixelDelta.y)
        }
        Item {
            id: keys
            anchors.fill: parent
            focus: true
            Keys.onPressed: ev => console.log("NKC key " + JSON.stringify(ev.text) + " " + ev.key)
        }
        Timer {
            interval: 300
            running: root.run
            onTriggered: console.log("NKC ready")
        }
    }
    Timer {
        interval: 0
        running: !root.run
        onTriggered: Qt.quit()
    }
}

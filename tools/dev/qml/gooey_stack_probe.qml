pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/theme"
import "modules/bar/gooey"

// tools/dev/qml/gooey_stack_probe.qml -- THE POPUP STACK (GooeyEngine): the real engine on one top bar, plain contents, three
// joiners (j1 j2 j3: the clipboard, the launcher, ltop) and ordinary popups (a b). Each scenario opens in turn and then closes
// once per step, and after every close the owner on show must be the one the stack gives back. Prints `STACK ok|FAIL <scenario>
// <what>` per check and `GOOEY_STACK RESULT PASS|FAIL`; run by tools/dev/gooey_stack_probe.sh. Smoked bare (no RUN) it quits.
Window {
    id: w
    width: 1400
    height: 640
    visible: true
    color: "#E4E7EE"

    GooeyEngine {
        id: eng
        anchors.fill: parent
        surfaceColor: Theme.surface
        barsList: [topBar]
        stackJoiners: ["j1", "j2", "j3", "j4", "j5", "j6"]
        GooeyBar {
            id: topBar
            engine: eng
            barId: "top"
            edge: "top"
            rawPos: 0
            rawLen: eng.w
        }
    }
    Component {
        id: comp
        Item {
            implicitWidth: 300
            implicitHeight: 200
        }
    }
    // [name, steps]: "o <id>" opens, "c" closes, "C" closes for good (noStack), "= <id>" checks the owner on show ("-" none), "d" drops the stack
    readonly property var scenarios: [
        ["each close goes back one step", ["o a", "o j1", "o j2", "o j3", "= j3", "c", "= j2", "c", "= j1", "c", "= a", "c", "= -"]],
        ["a joiner over nothing closes for good", ["o j1", "o j2", "c", "= j1", "c", "= -"]],
        ["an ordinary popup forgets the stack", ["o a", "o j1", "o b", "= b", "c", "= -"]],
        ["a joiner in the stack is taken out as it opens", ["o a", "o j1", "o j2", "o j1", "c", "= j2", "c", "= a", "c", "= -"]],
        ["the stack keeps the newest four", ["o a", "o j1", "o j2", "o j3", "o j4", "o j5", "c", "= j4", "c", "= j3", "c", "= j2", "c", "= j1", "c", "= -"]],
        ["dropStack forgets", ["o a", "o j1", "o j2", "d", "c", "= -"]],
        ["a close for good forgets", ["o a", "o j1", "C", "= -", "o j2", "c", "= -"]],
        ["the owner on show is not remembered under itself", ["o a", "o j1", "o j1", "c", "= a", "c", "= -"]]
    ]
    property int sc: 0
    property int st: 0
    property int fails: 0
    property int checks: 0
    Timer {
        interval: 0
        running: !Quickshell.env("RUN")
        onTriggered: Qt.quit()
    }
    Timer {
        interval: 250
        repeat: true
        running: !!Quickshell.env("RUN")
        onTriggered: {
            if (w.sc >= w.scenarios.length) {
                stop();
                console.log("GOOEY_STACK RESULT " + (w.fails === 0 && w.checks > 0 ? "PASS" : "FAIL") + " (" + w.checks + " checks)");
                Qt.quit();
                return;
            }
            const s = w.scenarios[w.sc];
            if (w.st === 0 && eng.popupOpen) {   // a clean start: nothing open, nothing remembered
                eng.dropStack();
                eng.close();
                return;
            }
            if (w.st >= s[1].length) {
                w.sc++;
                w.st = 0;
                eng.dropStack();
                eng.close();
                return;
            }
            const op = s[1][w.st].split(" ");
            w.st++;
            if (op[0] === "o") {
                eng.open(op[1], "top", 200 + 100 * w.st, 300, 200, false, comp);
            } else if (op[0] === "c") {
                eng.close();
            } else if (op[0] === "C") {
                eng.close({ noStack: true });
            } else if (op[0] === "d") {
                eng.dropStack();
            } else if (op[0] === "=") {
                const on = eng.popupOpen ? eng.popupOwnerId : "-";
                const ok = on === op[1];
                w.checks++;
                if (!ok)
                    w.fails++;
                console.log("STACK " + (ok ? "ok  " : "FAIL") + " " + s[0] + ": step " + w.st + " shows " + on + " (want " + op[1] + ")");
            }
        }
    }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/components"
import "modules/shell"

// =============================================================================
// machine_lacks_probe.qml -- what a machine cannot do stays out of sight: the REAL ShellFrame over mock services that play the machine of LARES_MACHINE_FILE
// (tools/dev/machine_lacks_probe.sh has the real doctor write it on a made-up machine, and says in MLP_WANT what is right there). Prints `MLP ok|FAIL
// <check>` and `MLP RESULT PASS|FAIL`.
// =============================================================================
ShellRoot {
    id: root

    readonly property var want: JSON.parse(Quickshell.env("MLP_WANT") || "null")
    property int fails: 0
    function same(name: string, got: var, want: var): void {
        const ok = JSON.stringify(got) === JSON.stringify(want);
        if (!ok)
            root.fails++;
        console.log("MLP " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + JSON.stringify(got) + " want " + JSON.stringify(want) + "]"));
    }

    FloatingWindow {
        implicitWidth: 2880
        implicitHeight: 1000
        visible: true
        color: "#808080"
        ShellServices {
            id: s
            mode: "mock"
            windowless: true
        }
        ScaleRoot {
            factor: 1
            hostWidth: 2880
            hostHeight: 1000
            Loader {
                id: frameLoader
                anchors.fill: parent
                active: s.ready
                sourceComponent: Component {
                    ShellFrame {
                        services: s
                        screenName: "eDP-1"
                        renderScale: 1
                        frameScale: 1
                    }
                }
            }
        }
    }
    readonly property var frame: frameLoader.item

    // the first item under `it` that has the member `name`
    function find(it: var, name: string): var {
        if (!it)
            return null;
        if (it[name] !== undefined)
            return it;
        for (const c of it.children || []) {
            const f = root.find(c, name);
            if (f)
                return f;
        }
        return null;
    }
    // which of `intents` a click on the board's own part gives (null: the board is not there); `member` is the popup's own word for it
    function answered(member: string, intents: var): var {
        const at = root.find(root.frame.engine.thePopup.contentItem, member);
        return at ? intents.filter(i => at[member](i) === true || at[member](i) === i) : null;
    }

    property int step: 0
    Timer {
        interval: 200
        repeat: true
        running: s.settled && root.frame !== null && root.want !== null
        onTriggered: {
            const f = root.frame, w = root.want, e = f.engine;
            if (root.step === 0) {
                root.same("the power button's items", f.owners.power.items.map(i => i.id), w.power);
                root.same("the power button rests on the lock", f.owners.power.reel.selectedItem.id, "lock");
                root.same("the updates' icon", f.slotShown("update"), w.update);
                root.same("casting", s.cast !== null, w.cast);
                const face = f.owners.silicon.button.face;
                root.same("silicon's pill: the charge, the GPU, a profile", [face.figured, face.gpuGlyphed, !face.glyphItem.chip], w.pill);
                f.owners.silicon.open();
            } else if (root.step === 1) {
                if (e.thePopup.phase !== "open")
                    return;
                root.same("silicon says nothing of what is not there", [s.silicon.caption.cpu !== "", s.silicon.caption.gpu !== ""], [w.pill[2], w.pill[1]]);
                root.same("silicon's board: what a click works on", root.answered("offers", ["tuning", "gpu", "limit"]), w.silicon);
                const scene = root.find(e.thePopup.contentItem, "solo");
                root.same("silicon's board: the small one, a card that is lit", scene ? [scene.solo, scene.gpuPower > 0] : null, w.board);
                f.owners.silicon.close();
            } else if (root.step === 2) {
                if (e.popupOpen || e.thePopup.phase !== "closed")
                    return;
                f.owners.aerial.open();
            } else if (root.step === 3) {
                if (e.thePopup.phase !== "open")
                    return;
                root.same("aerial's board: what a click works on", root.answered("_offered", ["dip.wifi", "dip.bt", "bt.scan", "beacon", "mem", "screw", "jack", "globe"]), w.aerial);
                console.log("MLP RESULT " + (root.fails ? "FAIL" : "PASS"));
                Qt.quit();
            }
            root.step++;
        }
    }
    Timer {
        interval: 20000
        running: true
        onTriggered: {
            console.log("MLP FAIL step " + root.step + " never came");
            console.log("MLP RESULT FAIL");
            Qt.quit();
        }
    }
}

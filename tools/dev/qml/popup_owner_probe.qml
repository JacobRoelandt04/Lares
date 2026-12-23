pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/popup"
import "modules/common/theme"
import "modules/bar/gooey"

// tools/dev/qml/popup_owner_probe.qml -- PopupOwner and EscapeLayers alone (docs/contracts/popup_owner.md) on the real engine: a stand-in
// frame with two bars, four owners. Prints `PO ok|FAIL <name>  <what>` per check and `POPUP_OWNER RESULT PASS|FAIL`; run by
// tools/dev/popup_owner_probe.sh. Smoked bare (no RUN) it quits.
Window {
    id: w
    width: 1400
    height: 700
    visible: true
    color: "#E4E7EE"

    GooeyEngine {
        id: eng
        anchors.fill: parent
        surfaceColor: Theme.surface
        barsList: [topBar, bottomBar]
        stackJoiners: ["key"]
        GooeyBar {
            id: topBar
            engine: eng
            barId: "top"
            edge: "top"
            rawPos: 0
            rawLen: eng.w
            Item {
                id: button
                x: 300
                y: 4
                width: 81   // its middle is between two pixels
                height: 24
            }
        }
        GooeyBar {
            id: bottomBar
            engine: eng
            barId: "bottom"
            edge: "bottom"
            rawPos: 0
            rawLen: eng.w
            Item {
                id: far
                readonly property var bar: w.outside ? bottomBar : null
                x: 900
                y: 4
                width: 40
                height: 24
            }
        }
    }
    property bool outside: false
    // what an owner reads of a ShellFrame
    QtObject {
        id: frame
        readonly property var engine: eng
        readonly property var keyGrabWindows: [w]
        function barOf(zone: string): var {
            return zone === "key" ? bottomBar : topBar;
        }
    }
    QtObject {
        id: facts
    }
    property var log: []
    function note(s: string): void {
        w.log = w.log.concat([s]);
    }
    property bool a: false
    property bool b: false
    property bool side: false

    component Content: Item {
        id: content
        property PopupOwner owner: null
        property bool parked: false
        property bool bornByKey: false
        readonly property string keyboardFocusRequest: content.owner.keys ? content.owner.keys.request : "onDemand"
        implicitWidth: 300
        implicitHeight: 200
        function freshen(): void {
            w.note("freshen");
        }
        EscapeLayers {
            id: escapes
            EscapeLayer { active: w.a; onBack: w.a = false }
            EscapeLayer { tries: () => { w.note("tries"); return false; } }
            EscapeLayer { active: w.b; onBack: w.b = false }
            EscapeLayer { detail: true; active: w.side; onBack: w.side = false }
        }
        function handleEscape(): bool {
            return escapes.handleEscape();
        }
        function stepBack(): bool {
            return escapes.stepBack();
        }
        Component.onCompleted: {
            content.bornByKey = content.owner.keyOpened;
            content.owner.adopt(content);
        }
    }

    // a button's popup, built ahead
    PopupOwner {
        id: plain
        ownerId: "plain"
        host: frame
        anchorItem: button
        outlet: far
        service: w.absent ? null : facts
        popup {
            keys: "hover"
            keyMode: "keyHeld"
            prebuild: true
        }
        popupComponent: Component { Content { owner: plain } }
        onAsked: byKey => w.note("asked:" + byKey)
        onOpening: w.note("opening")
        onPrebuilding: w.note("prebuilding")
    }
    property bool absent: false
    // a key's popup with no button, over another one
    PopupOwner {
        id: keyed
        ownerId: "key"
        host: frame
        service: facts
        anchorAlong: -1
        popup.stack: true
        popupComponent: Component { Content { owner: keyed } }
    }
    // one that asks first
    PopupOwner {
        id: asker
        ownerId: "asker"
        host: frame
        service: facts
        anchorAlong: 200
        popup.asksFirst: true
        popupComponent: Component { Content { owner: asker } }
        onAsked: byKey => w.note("asked:" + byKey)
    }

    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, what: string): void {
        w.checks++;
        if (!ok)
            w.fails++;
        console.log("PO " + (ok ? "ok  " : "FAIL") + " " + name + "  " + what);
    }
    function near(x: real, want: real): bool {
        return Math.abs(x - want) < 1;
    }
    readonly property string logged: w.log.join(" ")
    property Item first: null

    // one step per tick: what is done, then (a tick later) what must be true of it
    readonly property var steps: [
        () => { w.absent = true; plain.toggle(); },
        () => { w.check("absent.opens-nothing", !plain.popupMine && !plain.popupPresent, "popupMine " + plain.popupMine);
                w.absent = false; w.log = []; plain.toggle(); },
        () => { w.check("button.opens", plain.popupMine && plain.popupPresent && plain.sharedFlags.popupOpen, "popupMine " + plain.popupMine);
                w.check("button.is-not-its-key", !plain.keyOpened && plain.keys.request === "onDemand", "keyOpened " + plain.keyOpened + " request " + plain.keys.request);
                w.check("button.says-asked-then-opening", w.logged === "asked:false opening", w.logged);
                w.check("button.hangs-from-its-middle", eng.thePopup.localCenter === 341, "along " + eng.thePopup.localCenter);
                plain.toggle(); },
        () => { w.check("button.closes", !plain.popupMine, "popupMine " + plain.popupMine);
                plain.toggle(); },
        () => { w.first = plain.content; w.log = []; plain.toggle(); plain.toggle(); },   // opened again while it closes
        () => { w.check("reopened.starts-afresh", plain.popupMine && plain.content === w.first && w.logged === "asked:false opening freshen", w.logged);
                plain.close(); w.log = []; },
        () => { plain.toggleByKey(); },
        () => { w.check("key.opens", plain.popupMine && plain.keyOpened, "keyOpened " + plain.keyOpened);
                w.check("key.is-known-as-it-is-built", !!plain.content && (plain.content as Content).bornByKey, "bornByKey " + (plain.content as Content).bornByKey);
                w.check("key.holds-the-keyboard", plain.keys.request === "exclusive", "request " + plain.keys.request);
                keyed.toggleByKey(); },
        () => { w.check("stack.goes-over", keyed.popupMine && keyed.keyOpened && !plain.popupMine && !plain.keyOpened, "on " + eng.popupOwnerId);
                w.check("along.the-middle-of-its-bar", w.near(eng.thePopup.localCenter, bottomBar.width / 2), "along " + eng.thePopup.localCenter + " of " + bottomBar.width);
                keyed.toggle(); },
        () => { w.check("stack.gives-back", plain.popupMine && !keyed.popupMine, "on " + eng.popupOwnerId);
                w.check("given-back.has-the-pointers-rules", !plain.keyOpened, "keyOpened " + plain.keyOpened);
                eng.escapeDetailFirst = false; w.a = true; w.b = true; w.side = true; w.log = [];
                eng.pressEscape(); },
        () => { w.check("escape.first-layer", plain.popupMine && !w.a && w.b && w.side && w.logged === "", w.a + " " + w.b + " " + w.logged);
                eng.pressEscape(); },
        () => { w.check("escape.a-false-try-goes-on", plain.popupMine && !w.b && w.side && w.logged === "tries", w.b + " " + w.logged);
                eng.pressEscape(); },
        () => { w.check("escape.closes-with-the-detail", !plain.popupMine && w.side, "popupMine " + plain.popupMine + " side " + w.side);
                eng.escapeDetailFirst = true; plain.toggle(); },
        () => { eng.pressEscape(); },
        () => { w.check("escape.detail-first", plain.popupMine && !w.side, "popupMine " + plain.popupMine + " side " + w.side);
                eng.pressEscape(); },
        () => { w.check("escape.then-closes", !plain.popupMine, "popupMine " + plain.popupMine);
                w.outside = true; plain.open(); },
        () => { w.check("outlet.hangs-there", plain.popupMine && w.near(eng.thePopup.localCenter, 920) && plain.barId === "bottom", "along " + eng.thePopup.localCenter + " on " + plain.barId);
                w.outside = false; plain.close(); w.log = []; asker.toggleByKey(); },
        () => { w.check("asks-first.only-asks", !asker.popupMine && w.logged === "asked:true", w.logged);
                asker.openByKey(); },
        () => { w.check("asks-first.opens-when-told", asker.popupMine && asker.keyOpened && w.near(eng.thePopup.localCenter, 200), "along " + eng.thePopup.localCenter);
                asker.close(); }
    ]
    property int at: 0
    Timer {
        interval: 0
        running: !Quickshell.env("RUN")
        onTriggered: Qt.quit()
    }
    Timer {
        interval: 450
        repeat: true
        running: !!Quickshell.env("RUN")
        onTriggered: {
            if (w.at < w.steps.length) {
                w.steps[w.at++]();
                return;
            }
            stop();
            console.log("POPUP_OWNER RESULT " + (w.fails === 0 && w.checks === 22 ? "PASS" : "FAIL") + " (" + w.checks + " checks)");
            Qt.quit();
        }
    }
}

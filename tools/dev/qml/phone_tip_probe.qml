pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "modules/bridge/data"

// tools/dev/qml/phone_tip_probe.qml -- PhoneTip: a plain phone in Bridge's popup is told once a day that it can be drawn, until a button is clicked. A stub
// service and notifier, the state file in PTP_DIR (tools/dev/phone_tip_probe.sh runs this; bare it quits). Prints PTP lines and "PTP RESULT PASS|FAIL".
Scope {
    id: root
    readonly property string dir: Quickshell.env("PTP_DIR") || ""
    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        root.fails += ok ? 0 : 1;
        console.log("PTP " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }

    property var told: []
    QtObject {
        id: teller
        signal action(string key, string id)
        function notify(key: string, spec: var): void { root.told = root.told.concat([{ key: key, body: spec.body, actions: spec.actions.map(a => a.id).join(" ") }]); }
    }
    readonly property var plain: ({ key: "k1", name: "Pixel 9", type: "phone", skin: "generic" })
    QtObject {
        id: svc
        property bool popupOpen: false
        property var current: root.plain
        property var settings: ({ devices: {} })
        property var designs: QtObject {
            property var drawn: []
            function keyFor(dev: var, devices: var): string { return drawn.indexOf(dev.name) >= 0 ? dev.name : ""; }
        }
    }
    FileView { id: kept; path: root.dir + "/state/lares/bridge/phone-tip.json"; blockLoading: true; printErrors: false }
    function state(): var {
        kept.reload();
        kept.waitForJob();
        return kept.text() === "" ? {} : JSON.parse(kept.text());
    }

    Component { id: tipKind; PhoneTip { live: true; service: svc; notifier: teller; settleMs: 60; command: ["sh", "-c", 'printf %s "$1" > "$0"', root.dir + "/opened"] } }
    property var tip: null
    // one opening of the popup, and what was told in it
    function open(then: var): void {
        root.told = [];
        svc.popupOpen = true;
        after.then = () => { svc.popupOpen = false; then(root.told); };
        after.restart();
    }
    Timer { id: after; property var then: null; interval: 400; onTriggered: after.then() }
    function restart(): void {
        if (root.tip)
            root.tip.destroy();
        root.tip = tipKind.createObject(null);
    }

    readonly property var steps: [
        next => { root.restart(); root.open(t => {
            root.check("a plain phone is told it can be drawn", t.length === 1 && t[0].body.indexOf("Pixel 9") >= 0 && t[0].body.indexOf("lares phone") >= 0 && t[0].actions === "draw never", JSON.stringify(t));
            next(); }); },
        next => root.open(t => { root.check("once a day", t.length === 0, JSON.stringify(t)); next(); }),
        next => { root.restart(); root.open(t => { root.check("once a day, a restart later too", t.length === 0, JSON.stringify(t)); next(); }); },
        next => { yesterday.running = true; settle.then = () => { root.restart(); root.open(t => { root.check("the next day again", t.length === 1, JSON.stringify(t)); next(); }); }; settle.restart(); },
        next => { yesterday.running = true; settle.then = () => { root.restart(); svc.designs.drawn = ["Pixel 9"]; root.open(t => {
            root.check("a phone somebody drew is not plain", t.length === 0, JSON.stringify(t)); svc.designs.drawn = []; next(); }); }; settle.restart(); },
        next => { svc.settings = { devices: { "Pixel 9": { skin: "generic" } } }; root.open(t => {
            root.check("nor one whose skin is written in bridge.jsonc", t.length === 0, JSON.stringify(t)); svc.settings = { devices: {} }; next(); }); },
        next => { svc.current = Object.assign({}, root.plain, { skin: "redmagic-10s-pro-moonlight" }); root.open(t => {
            root.check("nor one Lares has a drawing of", t.length === 0, JSON.stringify(t)); svc.current = Object.assign({}, root.plain, { type: "tablet" }); next(); }); },
        next => root.open(t => { root.check("a tablet is no phone", t.length === 0, JSON.stringify(t)); svc.current = root.plain; next(); }),
        next => root.open(t => { teller.action("draw", "draw"); settle.then = () => {
            opened.reload();
            opened.waitForJob();
            root.check("'Draw it' opens the editor on this phone", opened.text() === "Pixel 9", opened.text());
            root.check("and it is never told again", root.state().done === true, JSON.stringify(root.state())); next(); }; settle.restart(); }),
        next => { yesterday.running = true; settle.then = () => { root.restart(); root.open(t => { root.check("not the next day either", t.length === 0, JSON.stringify(t)); next(); }); }; settle.restart(); }
    ]
    FileView { id: opened; path: root.dir + "/opened"; blockLoading: true; printErrors: false }
    // the file says it was told yesterday
    Process { id: yesterday; command: ["sed", "-i", 's/"day": *"[^"]*"/"day":"2020-01-01"/', root.dir + "/state/lares/bridge/phone-tip.json"] }
    Timer { id: settle; property var then: null; interval: 700; onTriggered: settle.then() }

    property int step: -1
    function next(): void {
        root.step++;
        if (root.step < root.steps.length)
            return root.steps[root.step](root.next);
        console.log("PTP RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
        Qt.quit();
    }
    Component.onCompleted: Qt.callLater(root.dir === "" ? () => Qt.quit() : root.next)
}

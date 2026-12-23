pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell

// Quickshell registers the types reachable from the ROOT file's imports.
// qmllint disable unused-imports
import "modules/common/theme"
import "modules/common/system"
import "modules/common/components"
import "modules/notifications/data"
import "modules/notifications/parts"
import "modules/notifications/toast"
import "modules/notifications/manager"
// qmllint enable unused-imports

// =============================================================================
// notif_links_probe.qml -- the links of a notification body, on the real parts: the REAL NotificationService, the real ToastEntry (a toast's
// card) and the real NotificationRow (the manager's), a body with a bare address in it, and REAL synthetic clicks on the WINDOW (QtTest:
// the thief, if any, is in the chain). The service's opener is a stub (`linkOpener`): no URL is ever opened. Run by
// tools/dev/notif_links_probe.sh. One line per check: `NOTIF_LINKS PASS|FAIL <name>`, then `NOTIF_LINKS RESULT PASS|FAIL`.
//
//   K1 the stored body links the bare address (and still holds the words)
//   K2 a click on the link in a TOAST opens it and does nothing else: the default action is not run, the record stays, the manager is not closed
//   K3 a press on the link that turns into a drag opens nothing (a swipe is not a click)
//   K4 a click on the link in the MANAGER's row opens it AND closes the manager (and runs no default action)
//   K5 a click on the plain words of either card is the body click as ever: the default action runs once
// =============================================================================
Window {
    id: win
    width: 900
    height: 520
    visible: true
    color: Theme.surface

    readonly property string url: "https://example.org/a/b?c=1"
    property var opened: []
    property int closes: 0
    property var defaults: ({ toast: 0, mgr: 0 })
    property int fails: 0
    property int checks: 0
    property bool _done: false
    function check(name, ok, detail) {
        win.checks++;
        if (!ok)
            win.fails++;
        console.log("NOTIF_LINKS " + (ok ? "PASS " : "FAIL ") + name + (ok ? "" : "  -- " + detail));
    }

    FocusedScreen {
        id: focusSrc
        live: false
    }
    NotificationService {
        id: svc
        serverEnabled: false
        registerOnBus: false
        persist: false
        liveSignals: false
        ipcEnabled: false
        configPath: ""
        focusSource: focusSrc
        linkOpener: u => win.opened = win.opened.concat([u])
        onCloseManagerRequested: win.closes++
    }
    NotificationStyle {
        id: style
    }
    GroupPalette {
        id: groups
    }
    BoundaryClock {
        id: clock
    }
    Item {
        id: stage
        anchors.fill: parent
    }
    function postOne(key) {
        return svc.post({ source: "probe", key: key, title: "Phone: " + key, body: win.sheet !== "" ? "Look at https://example.org/a/b?c=1 (the photos) and www.example.com/a-very-long-address-that-has-to-wrap-inside-the-card/index.html, thanks" : "See " + win.url + " for the photos, thanks",
                          urgency: "low", timeoutMs: -1, actions: [{ id: "default", label: "Open" }],
                          onDefault: () => { const d = win.defaults; d[key] = d[key] + 1; win.defaults = d; } });
    }
    property string uidT: ""
    property string uidM: ""
    property Item toast: null
    property Item row: null
    Component {
        id: toastComp
        ToastEntry {
            x: 20
            y: 20
            width: 396
            service: svc
            clock: clock
            overlayItem: stage
            groups: groups
            style: style
            cardWidth: 396
        }
    }
    Component {
        id: rowComp
        NotificationRow {
            x: 450
            y: 20
            width: 396
            service: svc
            clock: clock
            overlayItem: stage
            groups: groups
            style: style
            cardWidth: 396
        }
    }

    function findBody(item) {
        if (item.objectName === "cardBody")
            return item;
        for (let i = 0; i < item.children.length; i++) {
            const r = win.findBody(item.children[i]);
            if (r)
                return r;
        }
        return null;
    }
    // the window's coordinates of a point on the body's link, and of one on its plain words
    function linkPoint(body) {
        for (let y = 2; y < body.height; y += 3)
            for (let x = 2; x < body.width; x += 3)
                if (body.linkAt(x, y) !== "") {
                    const p = body.mapToItem(null, x, y);
                    return { x: Math.round(p.x), y: Math.round(p.y) };
                }
        return null;
    }
    function wordPoint(body) {
        const p = body.mapToItem(null, 3, 4);        // "See ": the first letters
        return body.linkAt(3, 4) === "" ? { x: Math.round(p.x), y: Math.round(p.y) } : null;
    }

    TestCase {
        id: tc
        name: "links"
        when: false
        function run() {
            const rt = svc.store.get(win.uidT);
            win.check("K1 the stored body links the bare address and keeps the words",
                      !!rt && rt.body.indexOf('<a href="' + win.url + '">') >= 0 && rt.bodyText.indexOf("See " + win.url + " for the photos") === 0,
                      rt ? rt.body : "no record");
            const bodyT = win.findBody(win.toast), bodyM = win.findBody(win.row);
            win.check("K0 both cards drew a body", !!bodyT && !!bodyM, "toast " + bodyT + " row " + bodyM);
            if (!bodyT || !bodyM)
                return;
            const lt = win.linkPoint(bodyT), lm = win.linkPoint(bodyM);
            win.check("K0 a link is found in each body", !!lt && !!lm, JSON.stringify([lt, lm]));
            if (!lt || !lm)
                return;

            tc.mouseClick(win.contentItem, lt.x, lt.y);
            tc.wait(150);
            win.check("K2 toast: the link opens the address", win.opened.length === 1 && win.opened[0] === win.url, JSON.stringify(win.opened));
            win.check("K2 toast: no default action, the record stays, the manager stays", win.defaults.toast === 0
                      && !!svc.store.get(win.uidT) && win.closes === 0, "defaults " + JSON.stringify(win.defaults) + " closes " + win.closes);

            // a press on the link that is dragged away is a swipe, not a click
            tc.mousePress(win.contentItem, lt.x, lt.y);
            // slow and short: it must scrub and spring back, not fling the toast away (the K5 click needs it)
            for (let i = 1; i <= 6; i++) {
                tc.mouseMove(win.contentItem, lt.x + i * 8, lt.y);
                tc.wait(60);
            }
            tc.mouseRelease(win.contentItem, lt.x + 48, lt.y);
            tc.wait(1200);
            win.check("K3 a drag that starts on the link opens nothing", win.opened.length === 1, JSON.stringify(win.opened));

            tc.mouseClick(win.contentItem, lm.x, lm.y);
            tc.wait(150);
            win.check("K4 manager: the link opens the address and closes the manager", win.opened.length === 2 && win.opened[1] === win.url
                      && win.closes === 1, JSON.stringify(win.opened) + " closes " + win.closes);
            win.check("K4 manager: no default action", win.defaults.mgr === 0, JSON.stringify(win.defaults));

            const wt = win.wordPoint(bodyT), wm = win.wordPoint(bodyM);
            win.check("K0 plain-word points found", !!wt && !!wm, JSON.stringify([wt, wm]));
            if (!wt || !wm)
                return;
            tc.mouseClick(win.contentItem, wt.x, wt.y);
            tc.wait(150);
            tc.mouseClick(win.contentItem, wm.x, wm.y);
            tc.wait(150);
            win.check("K5 the plain words are the body click: the default action ran once on each", win.defaults.toast === 1 && win.defaults.mgr === 1
                      && win.opened.length === 2, JSON.stringify(win.defaults) + " opened " + win.opened.length);
        }
    }

    Timer {
        id: go
        interval: 600
        onTriggered: {
            win.uidT = win.postOne("toast");
            win.uidM = win.postOne("mgr");
            win.toast = toastComp.createObject(stage, { uid: win.uidT });
            win.row = rowComp.createObject(stage, { uid: win.uidM });
            later.start();
        }
    }
    Timer {
        id: later
        interval: 500
        onTriggered: {
            if (win.sheet !== "") {
                win.shoot("light");
                return;
            }
            tc.run();
            win.finish();
        }
    }
    // SHEET=<prefix>: no checks; the two cards, light then dark, to <prefix>_light.png / _dark.png (tools/dev/notif_links_probe.sh SHEET=...)
    readonly property string sheet: Quickshell.env("LINKS_SHEET") || ""
    function shoot(mode) {
        win.contentItem.grabToImage(r => {
            r.saveToFile(win.sheet + "_" + mode + ".png");
            if (mode === "light") {
                Theme.setMode("dark");
                darkTimer.start();
            } else {
                quitTimer.start();
            }
        });
    }
    Timer {
        id: darkTimer
        interval: 900
        onTriggered: win.shoot("dark")
    }
    function finish() {
        if (win._done)
            return;
        win._done = true;
        console.log("NOTIF_LINKS RESULT " + (win.fails === 0 ? "PASS" : "FAIL") + " (" + (win.checks - win.fails) + "/" + win.checks + " checks)");
        quitTimer.start();
    }
    Timer {
        id: quitTimer
        interval: 0
        onTriggered: Qt.quit()
    }
    Timer {
        interval: 60000
        running: true
        onTriggered: {
            win.fails++;
            console.log("NOTIF_LINKS FAIL deadline  -- the probe did not finish");
            win.finish();
        }
    }
    Component.onCompleted: go.start()
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/ltop/data"
import "modules/shell"
import "modules/common/components"
import "modules/common/theme"

// =============================================================================
// ltop_shell_probe.qml -- ltop in the MOCK shell (one ShellServices, one ShellFrame, the real engine and ShortcutRouter, offscreen),
// driven through the shell's own paths: the key (router.press("ltop")) and the Escape the shell's bind sends (router.press("escape")).
// Prints `LTOPS <check> ok|FAIL <detail>` per check and one `LTOP_SHELL RESULT PASS|FAIL` line; LTOP_SHOT=<png> also saves the
// window once ltop stands (the look in the engine: the bottom-left corner, joined to the bottom and left bars).
//
//   key       the key opens ltop out of the bottom bar's start, on the left; the key again closes it
//   letters   no letter closes it (each of a-z A-Z through the content's own key handler, its state reset between)
//   escape    Escape leaves the filter first (ltop stays), then closes
//   keys      a popup with no focus grab asks for the keyboard "onDemand" (the pointer's motion gives it)
//   rows      the mock's processes are listed, and sorted by cpu
//   signal    t on one's own process, Yes: the mock says it was sent, the notice says so, the row goes
//   first     an ltopd of the first protocol (the shell was deployed before the daemon was installed again): the same figures
//   closed    ltopd is asked for a tick in five minutes, and one comes with every row since
//   open      one tick comes for it, whatever the popup asks on its way; a list shows its shares within the open
//   size      a committed resize is kept by the service and is the next open's size
//   theme     a beat that lands under the theme crossfade waits: nothing ltop draws changes until the fade has ended, then it lands
// =============================================================================
ShellRoot {
    id: root

    FloatingWindow {
        id: win
        implicitWidth: 1920
        implicitHeight: 1080
        visible: true
        color: "#808080"

        ShellServices {
            id: mockServices
            mode: "mock"
            windowless: true
        }
        Loader {
            id: frameLoader
            anchors.fill: parent
            active: mockServices.ready
            sourceComponent: Component {
                ShellFrame {
                    services: mockServices
                    screenName: "DP-1"
                }
            }
        }
        // the window's crossfade host, as ShellScreen has one: Theme fades only with a host
        ThemeCrossfade {
            target: frameLoader
            anchors.fill: frameLoader
        }
        ShortcutRouter {
            id: router
            services: mockServices
            enabled: false
        }
    }

    LtopService {
        id: older
    }

    readonly property var frame: frameLoader.item
    readonly property var owner: root.frame ? root.frame.owners.ltop : null
    readonly property var content: root.owner && root.owner.popupMine && root.frame.engine.thePopup ? root.frame.engine.thePopup.contentItem : null
    function isLtop(c) {
        return !!c && c.lay !== undefined && typeof c.act === "function";
    }

    property int fails: 0
    function check(name, ok, detail) {
        console.log("LTOPS " + name + (ok ? " ok" : " FAIL") + (detail !== undefined ? " " + detail : ""));
        if (!ok)
            root.fails++;
    }
    // A wait that ran out: the check fails, and the step is done.
    function missed(name, ok, detail) {
        root.check(name, ok, detail);
        return true;
    }
    function ev(key, text) {
        return { key: key, text: text, modifiers: Qt.NoModifier, accepted: false };
    }

    // A sequence of steps, each a function returning true (done), false (failed: a check said so) or "wait".
    property var steps: [
        function () { return root.frame && root.frame.ready && root.frame.lengths.left > 0 && root.age() > 900 ? true : "wait"; },
        function () {
            older.mockFirst = true;
            older.mock = true;
            older.show(root, { procs: true, cols: [], sensors: false });
            return true;
        },
        function () { return older.rev > 3 ? true : root.age() > 8000 ? root.missed("first: its ticks come", false, older.rev) : "wait"; },
        function () {
            const s = older.series("cpu.total", 610);
            root.check("first: the past and each second's row", older.histLen === older.histSeq && older.histLen >= 602 && s.length === older.histLen && s.every(v => v > 0), older.histLen);
            root.check("first: the processes", older.procList.length > 20 && older.procList.some(p => p.cpu > 0) && older.procList.every(p => p.comm !== ""), older.procList.length);
            older.show(root, null);
            older.mock = false;
            return true;
        },
        function () {
            const svc = mockServices.ltop;
            root.check("closed: a tick in five minutes", svc.askedRate === 300000 && svc.mockRate === 300000, svc.askedRate + " / " + svc.mockRate);
            root.check("closed: the history came with the first", svc.histLen === 600 && svc.series("cpu.total", 600).every(v => v > 0) && svc.series("mem.swap", 600).every(v => v === 5), svc.histLen);
            root.check("closed: no process is asked for", svc.procList.length === 0 && !svc.procsShown);
            root._ticks = [];
            router.press("ltop");
            root.check("key: the key opens it", root.owner.popupMine === true);
            root.check("open: from the corner on both axes", root.frame.engine.thePopup.corner2D === true);
            root._grow = [];
            return true;
        },
        // the open grows out of the corner: some frame of it is narrow AND short at once
        function () {
            const b = root.frame.engine.thePopup;
            root._grow.push([b.width, b.height]);
            if (root._shares < 0 && root.isLtop(root.content) && root.content.rows.length > 0)
                root._shares = root.content.rows.filter(p => p.cpu > 0).length;
            return root.age() > 900 ? true : "wait";
        },
        function () {
            const b = root.frame.engine.thePopup;
            const both = root._grow.some(g => g[0] > 1 && g[1] > 1 && g[0] < 0.7 * b.width && g[1] < 0.7 * b.height);
            root.check("open: grows on both axes", both, JSON.stringify(root._grow.slice(0, 6)) + " -> " + Math.round(b.width) + "x" + Math.round(b.height));
            root.check("interval: held while open", mockServices.ltop.rateHolds === 1, mockServices.ltop.rateHolds);
            // (the second look is asked for 300 ms after the first list; offscreen a Timer runs with the frames, faster than the clock)
            const first = root._ticks.filter(t => t - root._ticks[0] < 80);
            root.check("open: one tick for it", first.length === 1 && root._ticks.length > 1, root._ticks.map(t => t - root._ticks[0]).join(" "));
            root.check("open: the first list has its shares", root._shares > 5, root._shares);
            // the rings are the daemon's size, not its history's length (round 3: a young daemon's 600 beats sized the rings
            // under the 120-beat... and every longer window, and the graphs were cut halfway)
            root.check("rings: the daemon's size", mockServices.ltop.historyCap === 1800, mockServices.ltop.historyCap);
            return true;
        },
        function () { return root.isLtop(root.content) && root.content.rows.length > 5 ? true : root.age() > 15000 ? root.missed("rows: listed", false, "none after 15 s") : "wait"; },
        function () {
            root._still = mockServices.ltop.procList.find(p => p.comm === "kthreadd") ?? null;
            root._rev0 = mockServices.ltop.rev;
            return true;
        },
        function () { return mockServices.ltop.rev > root._rev0 + 1 || root.age() > 8000 ? true : "wait"; },
        function () {
            const c = root.content;
            root.check("rows: listed", c.rows.length > 5, c.rows.length);
            let sorted = true;
            for (let i = 1; i < c.rows.length; i++)
                if (c.rows[i].cpu > c.rows[i - 1].cpu + 1e-9)
                    sorted = false;
            root.check("rows: sorted by cpu", sorted);
            // the mock's kthreadd never runs: its row came once, with the first list
            const still = mockServices.ltop.procList.find(p => p.comm === "kthreadd");
            root.check("rows: one that stood still stays", !!still && still === root._still && mockServices.ltop.procSeries(2, 20).length > 1, String(!!still));
            // the popup built again: one goes and the next comes in the same turn
            const svc = mockServices.ltop;
            const what = svc._shown[0];
            svc.show(what.by, null);
            svc.show(what.by, what.what);
            root._rev0 = svc.rev;
            return true;
        },
        function () { return mockServices.ltop.rev > root._rev0 + 1 || root.age() > 8000 ? true : "wait"; },
        function () {
            const c = root.content;
            const again = mockServices.ltop.procList;
            root.check("rows: whole after one goes and one comes", again.length > 20 && again.some(p => p.comm === "kthreadd"), again.length);
            // opened by its key: PopupKeys keyHeld, the keys exclusive (no grab: the pointer stays the windows') until the pointer visits
            root.check("keys: held without a grab", c.keyboardFocusRequest === "exclusive" && !(root.owner.keys && root.owner.keys.grabbing), c.keyboardFocusRequest);
            // where it opened: the bottom bar's start, so the box stands at the screen's left and its bottom on the bottom bar
            const box = root.frame.engine.thePopup;
            const p = box.mapToItem(null, 0, 0);
            root.check("key: bottom-left", p.x < 40 && p.y + box.height > win.height - 40, "at " + Math.round(p.x) + "," + Math.round(p.y) + " " + Math.round(box.width) + "x" + Math.round(box.height));
            return true;
        },
        function () { return root.settledFor(1500); },
        function () {
            const shot = Quickshell.env("LTOP_SHOT") || "";
            if (shot === "")
                return true;
            root._shotDone = false;
            frameLoader.grabToImage(r => {
                r.saveToFile(shot);
                root._shotDone = true;
            });
            return true;
        },
        function () { return Quickshell.env("LTOP_SHOT") && !root._shotDone ? "wait" : true; },
        function () {
            const c = root.content;
            const letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
            let closed = "";
            for (const ch of letters) {
                c.handleKey(root.ev(ch.toUpperCase().charCodeAt(0), ch));
                if (!root.owner.popupMine)
                    closed += ch;
                // back to the plain list for the next letter
                c.dialog = null;
                c.help = false;
                c.filtering = false;
                c.filter = "";
                c.mode = "flat";
                c.paused = false;
                c.following = false;
                c.secondaryOpen = false;
                if (!root.owner.popupMine)
                    break;
            }
            root.check("letters: none closes", closed === "", closed);
            c.shown = ["cpu", "mem", "net", "proc", "gpu"];
            return true;
        },
        // + / - step the interval (btop's), and ltopd ticks at it while ltop is open
        function () {
            const svc = mockServices.ltop;
            svc.setInterval(1000);
            root.content.handleKey(root.ev(0x2d, "-"));
            root.check("interval: - steps down", svc.interval === 500, svc.interval);
            return true;
        },
        function () {
            const c = root.content;
            const svc = mockServices.ltop;
            root.check("interval: asked of the daemon", svc.askedRate === 500 && svc.mockRate === 500, svc.askedRate + " / " + svc.mockRate);
            c.handleKey(root.ev(0x2b, "+"));
            c.handleKey(root.ev(0x2b, "+"));
            root.check("interval: + steps up", svc.interval === 2000, svc.interval);
            return true;
        },
        function () {
            const svc = mockServices.ltop;
            root.check("interval: over a second the ticks are as rare", svc.mockRate === 2000, svc.askedRate + " / " + svc.mockRate);
            root._rev0 = svc.rev;
            root._seq0 = svc.histSeq;
            return true;
        },
        function () { return mockServices.ltop.rev > root._rev0 + 1 || root.age() > 8000 ? true : "wait"; },
        function () {
            const svc = mockServices.ltop;
            root.check("interval: each brings the seconds between", svc.histSeq - root._seq0 >= 3 && svc.histSeq - root._seq0 <= 4, svc.histSeq - root._seq0);
            root.content.handleKey(root.ev(0x2d, "-"));
            return true;
        },
        // the options (o): the arrows pick a column, Space switches it, Escape steps back out
        function () {
            const c = root.content;
            c.handleKey(root.ev(0x4f, "o"));
            root.check("options: o opens them", c.secondaryOpen && c.secondaryKey === "options", String(c.secondaryKey));
            const want = c.optionRows.findIndex(r => r.key === "threads");
            c.optIndex = 0;
            for (let i = 0; i < want; i++)
                c.handleKey(root.ev(0x01000015, ""));
            const before = c.procCols.indexOf("threads") >= 0;
            c.handleKey(root.ev(0x20, " "));
            root.check("options: Space switches the picked column", (c.procCols.indexOf("threads") >= 0) === !before, c.procCols.join(","));
            root._colsAfter = JSON.stringify(c.procCols);
            c.handleKey(root.ev(0x01000000, ""));
            root.check("options: Escape closes them, ltop stays", !c.secondaryOpen && root.owner.popupMine);
            return true;
        },
        function () {
            const c = root.content;
            c.act("filter", "");
            for (const ch of "rust")
                c.handleKey(root.ev(0, ch));
            root.check("escape: typed into the filter", c.filter === "rust" && c.filtering, c.filter);
            router.press("escape");
            return true;
        },
        function () {
            root.check("escape: leaves the filter, ltop stays", root.owner.popupMine && root.content && !root.content.filtering);
            router.press("escape");
            return true;
        },
        function () { return !root.owner.popupMine ? true : root.age() > 4000 ? root.missed("escape: then closes", false) : "wait"; },
        function () {
            root.check("escape: then closes", !root.owner.popupMine);
            router.press("ltop");
            return true;
        },
        function () { return root.isLtop(root.content) && root.content.rows.length > 5 ? true : "wait"; },
        function () {
            const c = root.content;
            const i = c.rows.findIndex(p => p.comm === "rustc");
            root.check("signal: the mock's rustc is listed", i >= 0);
            c.select(c.rows[i]);
            c.handleKey(root.ev(0, "t"));
            root.check("signal: t asks first", !!c.dialog && c.dialog.sig === 15 && c.dialog.kind === "confirm", JSON.stringify(c.dialog));
            c.handleKey(root.ev(0x01000004, "\r"));
            return true;
        },
        function () { return root.content.notice !== "" ? true : root.age() > 5000 ? root.missed("signal: answered", false) : "wait"; },
        function () {
            root.check("signal: answered", root.content.notice.indexOf("SIGTERM sent to rustc") === 0, root.content.notice);
            return true;
        },
        function () { return !root.content.rows.some(p => p.comm === "rustc") ? true : root.age() > 5000 ? root.missed("signal: the row goes", false) : "wait"; },
        function () {
            root.check("signal: the row goes", !root.content.rows.some(p => p.comm === "rustc"));
            root.content.sizeCommitted(1000, 900, 0);
            root.check("size: kept by the service", mockServices.ltop.savedSize && mockServices.ltop.savedSize.w === 1000, JSON.stringify(mockServices.ltop.savedSize));
            router.press("ltop");
            return true;
        },
        function () {
            root.check("key: the key again closes it", !root.owner.popupMine);
            root.check("interval: let go once closed", mockServices.ltop.rateHolds === 0, mockServices.ltop.rateHolds);
            return true;
        },
        function () { return !mockServices.ltop.procsShown || root.age() > 4000 ? true : "wait"; },
        function () {
            const svc = mockServices.ltop;
            root.check("closed: the processes are let go", !svc.procsShown && svc.procList.length === 0 && svc.mockRate === 300000, svc.procList.length + " / " + svc.mockRate);
            return true;
        },
        function () { return root.owner.popupMine || root.age() > 600 ? true : "wait"; },
        function () {
            router.press("ltop");
            return true;
        },
        function () { return root.isLtop(root.content) ? true : "wait"; },
        function () {
            root.check("size: the next open's size", root.content.implicitWidth === 1000 && root.content.implicitHeight === 900, root.content.implicitWidth + "x" + root.content.implicitHeight);
            root.check("view: the columns are kept", JSON.stringify(root.content.procCols) === root._colsAfter, JSON.stringify(root.content.procCols));
            root.check("view: kept in view.json", !!mockServices.ltop.savedView && JSON.stringify(mockServices.ltop.savedView.cols) === root._colsAfter, JSON.stringify(mockServices.ltop.savedView));
            mockServices.ltop.mockFrozen = true;   // no beat of its own clock from here: the probe beats
            Theme.toggleMode();
            return true;
        },
        function () { return Theme.crossfading ? true : root.age() > 5000 ? root.missed("theme: the crossfade ran", false) : "wait"; },
        function () {
            root._rev0 = mockServices.ltop.rev;
            root._shown0 = JSON.stringify(root.content.rows.slice(0, 5).map(p => [p.pid, p.cpu]));
            mockServices.ltop.mockBeat();
            root.check("theme: a beat under the fade waits", Theme.crossfading && mockServices.ltop.rev === root._rev0 && JSON.stringify(root.content.rows.slice(0, 5).map(p => [p.pid, p.cpu])) === root._shown0, "rev " + root._rev0 + " -> " + mockServices.ltop.rev);
            return true;
        },
        function () { return !Theme.crossfading ? true : root.age() > 8000 ? root.missed("theme: the fade ends", false) : "wait"; },
        function () {
            root.check("theme: it lands once the fade ends", mockServices.ltop.rev === root._rev0 + 1, "rev " + root._rev0 + " -> " + mockServices.ltop.rev);
            return true;
        }
    ]
    property var _grow: []
    property string _colsAfter: ""
    property int _rev0: 0
    property int _seq0: 0
    // when each tick came
    property var _ticks: []
    Connections {
        target: mockServices.ltop
        function onRevChanged() {
            root._ticks.push(Date.now());
        }
    }
    property int _shares: -1
    property var _still: null
    property string _shown0: ""
    property bool _shotDone: false
    property int step: 0
    property double t0: Date.now()
    property double _quietFrom: 0
    function age() {
        return Date.now() - root.t0;
    }
    function settledFor(ms) {
        if (root._quietFrom === 0)
            root._quietFrom = Date.now();
        if (Date.now() - root._quietFrom < ms)
            return "wait";
        root._quietFrom = 0;
        return true;
    }
    Timer {
        id: driver
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            if (root.step >= root.steps.length) {
                driver.running = false;
                console.log("LTOP_SHELL RESULT " + (root.fails === 0 ? "PASS" : "FAIL (" + root.fails + " checks)"));
                Qt.callLater(Qt.quit);
                return;
            }
            // a QtTest-free sequencer: stop the driver around a step (a step may run the event loop)
            driver.running = false;
            let r;
            try {
                r = root.steps[root.step]();
            } catch (e) {
                root.check("step " + root.step + " threw", false, String(e));
                r = true;
            }
            if (r !== "wait") {
                root.step++;
                root.t0 = Date.now();
            } else if (root.age() > 30000) {
                root.check("step " + root.step + " never ended", false);
                root.step++;
                root.t0 = Date.now();
            }
            driver.running = true;
        }
    }
}

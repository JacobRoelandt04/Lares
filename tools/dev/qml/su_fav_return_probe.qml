pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import "modules/bar/system_update/components"

// =============================================================================
// su_fav_return_probe -- after a starred row has landed, the list glides back to where it stood (RowFlight's way back,
// SystemUpdatePopup.flightReturn; feedback/system_update.md "Favoriting tweak", solution 1). Runner:
// tools/dev/su_fav_return_probe.sh. Prints FR lines and "FR RESULT PASS|FAIL (<n>/<m> checks)".
//
// The real popup on the service's mock set (extra: 180 packages, a private favourites file). The extra category is opened,
// the list is scrolled so a row ~1500 px down stands mid-viewport, and that row is starred through the popup's own path
// (`_beginFavoriteFlight`, what a right click runs). Sampled every frame until the flight and its way back are over:
//   trip      the camera carried the list up to the row's new place (at least 600 px)
//   starred   the package is a favourite
//   back      the list stands where it stood before the click, within a px
//   locked    the scroll was locked all through the way back
//   blur      the list was blurred on the way back (the trip's blur)
// Then the same row is UNSTARRED from the top of the list (scrolled to 0): the camera follows it down and the way back
// brings the list to 0 again (`unstar back`). A bare smoke (no FR_RUN) quits at once.
// =============================================================================
Window {
    id: win
    width: 900
    height: 760
    visible: true
    color: "#EAEDF5"

    readonly property bool run: Quickshell.env("FR_RUN") === "1"
    readonly property string stateDir: Quickshell.env("XDG_STATE_HOME") || "/tmp"

    AvailableUpdatesService {
        id: svc
        favoritesPath: win.stateDir + "/fr-favorites.json"
        favoritesLegacyPath: win.stateDir + "/fr-none.json"
        mockMode: win.run
        pollIntervalMs: 0
    }
    Loader {
        id: host
        anchors.fill: parent
        active: win.run
        sourceComponent: SystemUpdatePopup {
            availableUpdates: svc
            groupMin: 0         // the mock's names come in families: one row per package, as a list without families
        }
    }
    readonly property var popup: host.item

    // ---- finding things -------------------------------------------------------------------------------------------
    function walk(it, fn) {
        if (!it)
            return;
        fn(it);
        const kids = it.children || [];
        for (let i = 0; i < kids.length; i++)
            win.walk(kids[i], fn);
    }
    function flights() {
        const out = [];
        win.walk(win.popup, it => {
            if (it.returnAfterLanding !== undefined && it.cloneComponent !== undefined)
                out.push(it);
        });
        return out;
    }
    function rows() {
        const out = [];
        win.walk(win.popup, it => {
            if (it.objectName === "updatePackageRow" && it.entry && it.visible)
                out.push(it);
        });
        return out;
    }

    // ---- checks -------------------------------------------------------------------------------------------------
    property int passed: 0
    property int total: 0
    function check(name: string, ok: bool, detail: string): void {
        win.total++;
        if (ok)
            win.passed++;
        console.log("FR " + (ok ? "ok  " : "FAIL") + " " + name + (detail ? "  (" + detail + ")" : ""));
    }
    function finish(): void {
        console.log("FR RESULT " + (win.passed === win.total && win.total > 0 ? "PASS" : "FAIL") + " (" + win.passed + "/" + win.total + " checks)");
        quit.start();
    }
    Timer {
        id: quit
        interval: 0
        onTriggered: Qt.quit()
    }
    Timer {
        interval: 0
        running: !win.run
        onTriggered: {
            console.log("FR bare run (no FR_RUN): nothing driven");
            Qt.quit();
        }
    }

    // ---- the sequence -------------------------------------------------------------------------------------------
    property string stage: "load"
    property var flick: null
    property var flight: null
    property string pkg: ""
    property real home: 0
    property real minY: 0
    property real maxY: 0
    property bool sawReturn: false
    property bool lockHeld: true
    property real blurPeak: 0
    property int waited: 0
    property bool sawActive: false

    function startFlight(starring: bool): void {
        const row = win.popup._findPackageRow(win.pkg);
        win.home = win.flick.contentY;
        win.minY = win.home;
        win.maxY = win.home;
        win.sawReturn = false;
        win.lockHeld = true;
        win.blurPeak = 0;
        win.sawActive = false;
        win.waited = 0;
        win.popup._beginFavoriteFlight(win.pkg, row);
        // the flight that took it: the RowFlight now airborne
        win.flight = null;
        for (const f of win.flights())
            if (f.active)
                win.flight = f;
        win.stage = starring ? "star" : "unstar";
    }

    FrameAnimation {
        running: win.run && win.stage !== "done"
        onTriggered: win.tick()
    }
    Timer {
        // the deadline (offscreen clocks run fast; this is only the failsafe)
        interval: 60000
        running: win.run
        onTriggered: {
            if (win.stage !== "done") {
                win.check("the sequence ended in time", false, "stuck at " + win.stage);
                win.stage = "done";
                win.finish();
            }
        }
    }

    function tick(): void {
        win.waited++;
        if (win.stage === "load") {
            if (!win.popup || svc.totalCount < 100)
                return;
            win.popup._forEachSection(sec => {
                if (sec.categoryKey === "extra" && !sec.expanded)
                    sec.toggleRequested();      // the header's own click
            });
            win.stage = "open";
            win.waited = 0;
            return;
        }
        if (win.stage === "open") {
            if (win.waited < 120)
                return;
            const rs = win.rows();
            if (win.waited % 400 === 0) {
                let n = 0, secs = [];
                let w = 0, names = {};
                win.walk(win.popup, it => {
                    if (it.objectName === "updatePackageRow") n++;
                    if (it.rowState !== undefined && it.staggerIdx !== undefined) w++;
                    if (it.objectName) names[it.objectName] = (names[it.objectName] || 0) + 1;
                });
                console.log("FR wait wrappers " + w + " names " + JSON.stringify(names));
                win.popup._forEachSection(sec => secs.push(sec.categoryKey + ":" + sec.expanded));
                console.log("FR wait rows " + rs.length + " of " + n + ", sections " + secs.join(" ") + ", total " + svc.totalCount);
            }
            if (!rs.length)
                return;
            const fl = win.flights();
            win.flick = fl.length ? fl[0]._flickableFor(rs[0]) : null;
            if (!win.flick) {
                win.check("the list's Flickable is found", false, "");
                win.stage = "done";
                return win.finish();
            }
            // the row nearest 1500 px down the list's content, not a favourite yet
            let best = null, bestD = 1e9;
            for (const r of rs) {
                const y = r.mapToItem(win.flick.contentItem, 0, 0).y;
                if (r.entry.isFavorite)
                    continue;
                const d = Math.abs(y - 1500);
                if (d < bestD) {
                    bestD = d;
                    best = r;
                }
            }
            win.pkg = best ? best.entry.name : "";
            if (!best) {
                win.check("a row 1500 px down is found", false, "");
                win.stage = "done";
                return win.finish();
            }
            const y = best.mapToItem(win.flick.contentItem, 0, 0).y;
            win.flick.contentY = Math.max(0, Math.min(win.flick.contentHeight - win.flick.height, Math.round(y - win.flick.height / 2)));
            win.stage = "aim";
            win.waited = 0;
            return;
        }
        if (win.stage === "aim") {
            if (win.waited < 20)
                return;
            win.startFlight(true);
            return;
        }
        if (win.stage === "star" || win.stage === "unstar") {
            const f = win.flight;
            if (!f) {
                win.check(win.stage + ": a flight took off", false, "no RowFlight went active");
                win.stage = "done";
                return win.finish();
            }
            const y = win.flick.contentY;
            win.minY = Math.min(win.minY, y);
            win.maxY = Math.max(win.maxY, y);
            if (f.active)
                win.sawActive = true;
            if (f.returning) {
                win.sawReturn = true;
                win.lockHeld = win.lockHeld && win.popup.scrollLocked;
                win.blurPeak = Math.max(win.blurPeak, f.blur);
            }
            const over = win.sawActive && !f.active && !f.returning && !win.popup.scrollLocked;
            if (!over)
                return;
            if (win.stage === "star") {
                win.check("trip: the camera carried the list up to the row's new place", win.home - win.minY >= 600,
                          "home " + win.home.toFixed(1) + ", highest " + win.minY.toFixed(1));
                win.check("starred: the package is a favourite", svc.favorites.indexOf(win.pkg) >= 0, win.pkg);
                win.check("back: the list stands where it stood before the click", Math.abs(win.flick.contentY - win.home) <= 1,
                          "home " + win.home.toFixed(1) + ", now " + win.flick.contentY.toFixed(1));
                win.check("locked: the scroll stayed locked on the way back", win.sawReturn && win.lockHeld,
                          "way back seen " + win.sawReturn + ", lock held " + win.lockHeld);
                win.check("blur: the way back is blurred like the trip", win.blurPeak > 0.05, "peak " + win.blurPeak.toFixed(3));
                // now from the top: unstar it; the camera follows it down and the way back brings the list to 0
                win.flick.contentY = 0;
                win.stage = "aim2";
                win.waited = 0;
                return;
            }
            win.check("unstar trip: the camera followed the row down", win.maxY - win.home >= 600,
                      "home " + win.home.toFixed(1) + ", lowest " + win.maxY.toFixed(1));
            win.check("unstar back: the list is at the top again", Math.abs(win.flick.contentY - win.home) <= 1,
                      "home " + win.home.toFixed(1) + ", now " + win.flick.contentY.toFixed(1));
            win.stage = "done";
            win.finish();
            return;
        }
        if (win.stage === "aim2") {
            if (win.waited < 20)
                return;
            win.startFlight(false);
        }
    }
}

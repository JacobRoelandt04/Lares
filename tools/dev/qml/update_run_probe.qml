pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import "modules/common/theme"
import "modules/bar/system_update"
import "modules/bar/system_update/components"
import "modules/common/notify"
import "modules/notifications/sources"
import "modules/notifications/sources/SourceSettings.js" as Settings

// update_run_probe -- one real run (helpers/update-run.sh around a stand-in yay) seen by the real service and popup, for
// tools/dev/update_run_probe.sh. UR_RUN names it; a run is a list of steps, each waited for before the next. Without its runner there is no stand-in
// for yay: it starts nothing and quits.
Window {
    id: win
    width: 1120
    height: 860
    visible: true
    color: Theme.surface

    readonly property string run: Quickshell.env("UR_RUN") || ""
    readonly property string grabDir: Quickshell.env("UR_GRAB") || ""

    readonly property bool apps: ["mixed", "portable", "appfail", "appquick"].includes(win.run)
    SystemUpdateService {
        id: svc
        live: win.run !== ""
        mockAvailable: !win.apps
        archAllowed: !win.apps || win.run === "mixed"
        autoStart: false
        refreshAfterRun: false
        // the cards are said only while the popup is shut; what is drawn below stands in for the one a card would open
        popupOpen: false
        askpassPath: ""
    }
    SystemUpdatePopup {
        id: pop
        x: 20
        y: 20
        width: implicitWidth
        height: implicitHeight
        backend: svc.backend
        parser: svc.parser
        availableUpdates: svc.avail
        askpassServer: svc.askpassServer
        verbosityMode: "quiet"
        openCategories: win.apps ? ["flatpak"] : []
        railParticles: false
    }
    // ---- the cards: the real source on a stand-in service that keeps what is on screen
    property var cards: ({})
    property string failedCard: ""
    QtObject {
        id: bus
        function post(spec): string {
            win.cards[spec.key] = spec;
            if (spec.title === "Update failed") win.failedCard = spec.body;
            return spec.key;
        }
        function withdraw(source, key) { delete win.cards[key]; }
        function attend(source, on) {}
        function update(uid, patch): bool { return true; }
    }
    QtObject {
        id: stubHost
        property bool live: true
        property string bootId: "b"
        property var exec: ({ run: (argv, then) => {} })
        property var state: ({ get: k => ({}), put: (k, v) => {} })
        property var clock: null
        function uptimeMs() { return 0; }
        function allows(id) { return true; }
        function settingsOf(id) {
            const s = Settings.defaults()[id];
            s.nudge.enabled = false;
            return s;
        }
        function register(s) {}
        function unregister(s) {}
        function canOpen(what) { return true; }
        function open(what) {}
    }
    UpdateNotifier {
        host: stubHost
        updates: svc
    }
    Component.onCompleted: NotificationBus.service = bus
    TestCase {
        id: tc
        when: false
        name: "keys"
    }

    function find(it, name) {
        if (it.objectName === name) return it;
        for (const k of it.children) {
            const r = win.find(k, name);
            if (r) return r;
        }
        return null;
    }
    function type(text) {
        for (const c of text) tc.keyClick(c);
    }
    readonly property var stopButton: win.find(pop, "stopButton")
    function pageText() {
        const m = svc.backend.screenModel, out = [];
        for (let i = 0; i < m.count; i++) out.push(m.get(i).html.replace(/<[^>]*>/g, ""));
        return out.join("\n");
    }
    function lines() {
        const m = svc.backend.linesModel, out = [];
        for (let i = 0; i < m.count; i++) out.push(m.get(i).raw);
        return out.join("\n");
    }
    function check(name, ok, saw) {
        console.log("UR " + (ok ? "PASS " : "FAIL ") + win.run + "." + name + (ok ? "" : "  (" + saw + ")"));
    }
    function grab(name) {
        if (win.grabDir !== "")
            win.contentItem.grabToImage(r => r.saveToFile(win.grabDir + "/" + win.run + "-" + name + ".png"));
    }

    // ---- the steps: [name, what is waited for (or ms to let pass), then what is done, ms allowed]
    readonly property var proceed: ["asked", () => svc.parser.currentPromptKind === "pacman_proceed", () => {
            win.check("noTerminal", pop.verbosityMode === (win.apps ? "normal" : "quiet"), pop.verbosityMode);
            pop._sendPromptReply("y");
        }]
    readonly property var stopped: ["ended", () => !svc.running && svc.parser.phase !== "INITIAL" && svc.parser.exitCode >= 0, () => {
            win.check("words", pop._idleHeadline === "Update stopped" && svc.parser.errorCount === 0, pop._idleHeadline + ", " + svc.parser.errorCount + " errors");
            win.check("icon", svc.progress.outcome === "", svc.progress.outcome);
            win.check("noStop", !win.stopButton.visible, "still there");
        }, 3000]
    readonly property var review: ["review", () => svc.parser.appStage === "flatpak" && pop._promptVisible && pop.verbosityMode === "verbose", () => {
        win.check("question", pop._promptTitle === "Proceed with these changes to the user installation?", pop._promptTitle);
        win.check("noStop", !win.stopButton.visible, "still there");
    }]
    property bool reviewed: false
    readonly property var look: ["look", 900, () => {
        if (win.grabDir === "") win.reviewed = true;
        else win.contentItem.grabToImage(r => { win.reviewed = r.saveToFile(win.grabDir + "/" + win.run + "-review.png"); });
    }]
    readonly property var approve: ["approve", () => win.reviewed, () => {
        pop._sendPromptReply("y");
    }]
    readonly property var finished: ["finished", () => !svc.running && svc.parser.phase === "COMPLETE", () => {
        const log = win.lines();
        const keys = svc.parser.appStages.join();
        win.check("complete", svc.progress.percent === 100 && svc.progress.outcome === "ok", svc.progress.percent);
        if (win.run === "appquick") {
            win.check("only", keys === "flatpak" && svc.avail.sources.join() === "flatpak", keys);
            const a = svc.avail;
            const copy = "app/org.example.Paint/x86_64/stable (system)";
            const stars = () => Array.from({length: a.updates.count}, (_, i) => a.updates.get(i)).filter(r => r.isFavorite).map(r => r.name);
            win.check("oldStar", stars().length === 3 && stars().includes(copy), stars().join());
            a.toggleFavorite(copy);
            win.check("oneCopy", stars().length === 2 && !stars().includes(copy) && !a.favorites.includes("org.example.Paint"), stars().join());
            svc.avail.refresh();
            return;
        }
        win.check("order", log.includes("Flatpak finished") && log.indexOf("Snap finished") > log.indexOf("Flatpak finished"), log);
        if (win.run === "portable")
            win.check("global", log.indexOf("npm finished") > log.indexOf("Snap finished"), log);
        else
            win.check("mixed", keys === "flatpak,snap" && svc.parser.packages.count === 2, keys);
    }]
    readonly property var steps: ({
        mixed: [win.proceed, ["install", () => svc.parser.packagesTouched, () => {}],
            ["rows", 1400, () => {
                const keys = pop._categoryKeys().join();
                win.check("rows", svc.avail.officialCount === 0 && keys === "extra,flatpak,snap", keys);
                win.grab("rows");
            }], ["system", () => pop._promptVisible && pop._promptTitle === "Proceed with these changes to the system installation?", () => {
                pop._sendPromptReply("y");
            }], win.review, win.look, win.approve, win.finished],
        portable: [win.review, ["sources", 600, () => {
            const keys = pop._phaseSteps.map(x => x.key).join();
            win.check("sources", keys === "flatpak,snap,npm" && !svc.avail.archReady && svc.avail.totalCount === 6, keys);
            win.check("identity", new Set(Array.from({length: 6}, (_, i) => svc.avail.updates.get(i).name)).size === 6, "merged refs");
        }], win.look, win.approve, win.finished],
        appquick: [win.finished, ["recheck", () => !svc.avail.refreshing, () => {
            win.check("offline", svc.avail.failedSourceList.join() === "flatpak" && svc.avail.totalCount === 4
                && svc.avail.pendingApps.length === 0 && pop._idleSubtextKind === "partial", pop._idleSubtext);
        }]],
        appfail: [["failed", () => svc.parser.phase === "FAILED", () => {
            const e = svc.parser.errors.get(0);
            win.check("failure", svc.parser.exitCode === 7 && e && e.pkg === "Flatpak" && e.reason === "error: remote failed"
                && !win.lines().includes("Snap finished") && svc.progress.percent < 100, win.lines());
        }]],
        stop: [win.proceed,
            ["download", 1500, () => {
                win.check("button", win.stopButton.visible && win.stopButton.enabled, "none");
                win.grab("download");
            }],
            ["normal", 400, () => { if (win.grabDir !== "") pop.verbosityMode = "normal"; }],
            ["look", 700, () => win.grab("normal")],
            ["quiet", 400, () => pop.verbosityMode = "quiet"],
            ["press", 400, () => tc.mouseClick(win.stopButton)],
            win.stopped,
            ["card", 700, () => {
                win.check("notice", win.failedCard === "" && !win.cards.ask, win.failedCard + " " + Object.keys(win.cards));
                win.grab("stopped");
            }]],
        install: [win.proceed,
            ["hooks", () => svc.parser.packagesTouched, () => svc.backend.stop()],
            ["gone", 600, () => win.check("noStop", !win.stopButton.visible, "still there")],
            ["finished", () => svc.parser.phase === "COMPLETE", () => {}]],
        question: [
            ["shown", () => pop.verbosityMode === "verbose" && svc.backend.waitsFor === "line", () => {
                win.check("card", pop._currentOperation === "waiting for you in the terminal", pop._currentOperation);
                win.check("icon", svc.progress.mark === "ask", svc.progress.mark);
            }],
            ["notice", () => !!win.cards.ask && win.cards.ask.title === "The update waits for you", () => {}, 1500],
            ["look", 500, () => win.grab("terminal")],
            ["typing", 400, () => { win.type("nanp"); tc.keyClick(Qt.Key_Backspace); win.type("o"); tc.keyClick(Qt.Key_Return); }],
            ["answered", () => win.lines().indexOf("got nano") >= 0, () => {}, 2000],
            ["back", () => pop.verbosityMode === "quiet" && svc.backend.waitsFor === "", () => win.check("running", svc.running, "ended"), 2500],
            ["noticeGone", () => !win.cards.ask, () => {}, 1000]],
        editor: [
            ["shown", () => pop.verbosityMode === "verbose" && svc.backend.fullScreen, () => {}],
            ["fits", () => svc.backend.screenModel.count < 50 && svc.backend.screenModel.count === svc.backend.screenFit.height
                && win.pageText().indexOf("pkgname=alpha") >= 0, () => win.type("# mine"), 3000],
            // its foot is in the last rows, and nothing it drew for another width is left
            ["whole", 700, () => win.check("foot", win.pageText().split("\n").slice(-2).join().indexOf("Exit") >= 0, win.pageText().split("\n").slice(-2).join("|"))],
            ["typed", () => win.pageText().indexOf("# minepkgname") >= 0, () => {}, 2000],
            ["look", 400, () => win.grab("page")],
            ["save", 400, () => tc.keyClick(Qt.Key_O, Qt.ControlModifier)],
            ["name", 400, () => tc.keyClick(Qt.Key_Return)],
            ["leave", 400, () => tc.keyClick(Qt.Key_X, Qt.ControlModifier)],
            ["left", () => win.lines().indexOf("after 50 200") >= 0, () => win.check("lines", win.lines().indexOf("pkgname=") < 0, "the page is in the lines"), 4000],
            ["back", () => pop.verbosityMode === "quiet" && !svc.backend.fullScreen, () => {}, 2000]],
        hangup: [
            ["shown", () => svc.backend.fullScreen && win.pageText().indexOf("pkgname=alpha") >= 0, () => {}],
            ["press", 600, () => tc.mouseClick(win.stopButton)],
            win.stopped],
        menu: [
            ["asked", () => svc.parser.currentPromptKind === "yay_edit_pkgbuild", () => {}],
            ["stands", 3500, () => {
                win.check("card", pop.verbosityMode === "quiet" && pop._promptVisible && svc.backend.waitsFor === "", pop.verbosityMode);
                pop._sendPromptReply("1");
            }],
            ["closed", () => !pop._promptVisible, () => {}, 1000],
            ["next", () => pop.verbosityMode === "verbose" && svc.backend.waitsFor === "line", () => { win.type("nano"); tc.keyClick(Qt.Key_Return); }]],
        build: [
            ["building", () => win.lines().indexOf("Compiling") >= 0, () => {}],
            ["silent", 5000, () => win.check("quiet", svc.backend.waitsFor === "" && pop.verbosityMode === "quiet", svc.backend.waitsFor + " " + pop.verbosityMode)]]
    })

    property int at: 0
    property double since: 0
    Timer {
        id: beat
        interval: 40
        repeat: true
        onTriggered: {
            const s = win.steps[win.run][win.at], waited = Date.now() - win.since;
            const timed = typeof s[1] === "number";
            const ok = timed ? waited >= s[1] : s[1]() === true;
            if (!ok && (timed || waited < (s[3] || 7000))) return;
            beat.stop();
            if (!timed) win.check(s[0], ok, "phase " + svc.parser.phase + "/" + svc.parser.subPhase + ", waits " + svc.backend.waitsFor + ", view " + pop.verbosityMode
                                  + ", page " + svc.backend.screenModel.count + " of " + svc.backend.screenFit + ", exit " + svc.parser.exitCode);
            s[2]();
            win.at++;
            win.since = Date.now();
            if (ok && win.at < win.steps[win.run].length) { beat.start(); return; }
            console.log("UR DONE " + win.run);
            if (svc.running) Quickshell.execDetached([Quickshell.env("UR_ROOT") + "/helpers/update-tty.sh", svc.backend.attachDir, "interrupt"]);
            quit.start();
        }
    }
    Timer { id: quit; interval: 500; onTriggered: Qt.quit() }
    Timer {
        interval: 600
        running: true
        onTriggered: {
            if (win.run === "") {
                Qt.quit();
                return;
            }
            win.requestActivate();
            if (win.apps) {
                pop.verbosityMode = "normal";
                svc.avail.refresh();
            }
            svc.startUpdate();
            // Snap switched off during the check and npm installed outside home.
            if (win.run === "appquick") svc.avail.snapEnabled = false;
            win.since = Date.now();
            beat.start();
        }
    }
}

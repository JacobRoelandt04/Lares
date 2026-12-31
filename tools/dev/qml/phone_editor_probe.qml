pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io

// =============================================================================
// phone_editor_probe.qml -- mockups/phone.qml itself, driven as a hand does: a value that moves while the pictures are painted, the
// drag that turns the back, the name, the file. PHONE_FILE and PHONE_KNOWN name private files. Each check prints `PE ok|FAIL <id>: <what>`;
// the last line is `PHONE_EDITOR RESULT PASS|FAIL (<n>/<n> checks)`. Runner: tools/dev/phone_design_probe.sh.
// =============================================================================
ShellRoot {
    id: probe
    settings.watchFiles: false

    property int checks: 0
    property int fails: 0
    function check(id: string, ok: bool, what: string): void {
        probe.checks++;
        if (!ok)
            probe.fails++;
        console.log("PE " + (ok ? "ok  " : "FAIL ") + id + ": " + what);
    }
    function finish(): void {
        console.log("PHONE_EDITOR RESULT " + (probe.fails === 0 ? "PASS" : "FAIL") + " (" + (probe.checks - probe.fails) + "/" + probe.checks + " checks)");
        Qt.quit();
    }
    TestCase {
        id: tc
        name: "pe"
        when: false
    }
    property var win: null
    readonly property var knobs: probe.win ? probe.win.target : null
    // (a turn after the start: a quit before the event loop runs is heard by nobody)
    Timer {
        interval: 0
        running: true
        onTriggered: probe.open()
    }
    function open(): void {
        const c = Qt.createComponent("file://" + Quickshell.env("PD_TREE") + "/mockups/phone.qml");
        if (c.status !== Component.Ready) {
            probe.check("load", false, c.errorString());
            probe.finish();
            return;
        }
        probe.win = c.createObject(null);
        ticker.start();
    }
    FileView {
        id: file
        path: Quickshell.env("PHONE_FILE")
        blockAllReads: true
        printErrors: false
    }
    function kept(name: string): var {
        file.reload();
        try {
            return JSON.parse(file.text()).phones[name] || null;
        } catch (e) {
            return null;
        }
    }
    function item(name: string): Item {
        return tc.findChild(probe.win.contentItem, name);
    }

    property int moved: 0
    property int looks: 0
    property bool torn: false
    Connections {
        target: probe.win
        function onLookChanged(): void {
            const l = probe.win.look;
            probe.looks++;
            const box = probe.item("phoneBack").body;
            // the pictures are as wide as the table's own phone, at the rough 6 texels a mm or the fine 12
            const px = box.decorAlbedo.sourceSize.width;
            if (box.sk.w !== l.sk.w || (px !== Math.round(l.sk.w * 6) && px !== Math.round(l.sk.w * 12)))
                probe.torn = true;
        }
    }
    readonly property var steps: [
        [() => probe.win.look !== null, () => {
            probe.check("A1", probe.win.phone === "Old one" && probe.win.look.sk.w === 66 && probe.knobs.layout === 3, "it opens with the phone in the file");
            probe.check("A2", probe.win.known.length === 1 && probe.win.known[0].name === "Pixel 9", "it knows the phones Bridge knows (a phone, not a computer)");
            probe.looks = 0;
            mover.start();
        }],
        [() => !mover.running && probe.moved === 30, () => {
            probe.check("B1", probe.looks >= 1 && !probe.torn, "a moving value is followed while it moves (" + probe.looks + " pictures)");
        }],
        [() => probe.win.fine, () => {
            probe.check("B2", probe.win.look.sk.w === 75 && probe.knobs.width === 75, "and ends where the hand did: " + probe.win.look.sk.w);
        }],
        [() => probe.kept("Old one") !== null && probe.kept("Old one").width === 75, () => {
            probe.check("B3", probe.kept("Old one").layout === "bar" && probe.kept("Two").width === 80, "kept in the file, the other phone as it was");
            const a = probe.item("phoneTurner"), back = probe.item("phoneBack");
            probe.turn0 = back.pinTurn;
            tc.mouseDrag(a, a.width / 2, a.height / 2, -60, 40);
            probe.check("C1", Math.abs(back.pinTurn - probe.turn0) > 0.05 && back.pinTilt !== 0 && back.pose === "", "a drag turns the back, and it stays: " + back.pinTurn.toFixed(2));
            const f = probe.item("phoneName");
            f.text = "  Pixel 9 ";
            f.accepted();
            probe.check("D1", probe.win.phone === "Pixel 9" && Math.abs(probe.knobs.height - (67.5 * 2424 / 1080 + 4)) < 0.06 && probe.knobs.layout === 0, "a phone that is new begins plain, as long as its own screen: " + probe.knobs.height);
        }],
        // (its fine pictures are painted: the moment what a hand changed is kept)
        [() => probe.win.fine && probe.win.look.sk.w === 71.5, () => {
            probe.check("D2", probe.kept("Pixel 9") === null && probe.win.designs["Pixel 9"] === undefined, "to look at a phone keeps nothing: Lares's own drawing of it stays");
            probe.knobs.width = 72;
        }],
        [() => probe.kept("Pixel 9") !== null, () => {
            probe.check("D4", probe.kept("Pixel 9").width === 72, "and what a hand changes is kept by itself");
            probe.win.choose("two");
            probe.check("D3", probe.win.phone === "Two" && probe.knobs.width === 80, "a name finds its design however it is spelled");
            probe.win.forget();
        }],
        [() => probe.kept("Two") === null, () => {
            probe.check("E1", probe.kept("Old one") !== null && probe.win.phone === "" && probe.knobs.width === 71.5, "Forget takes one phone out of the file");
            probe.knobs.width = 62;
        }],
        // (its fine pictures are painted: the moment a phone with a name is kept)
        [() => probe.win.fine && probe.win.look.sk.w === 62, () => {
            probe.check("E2", Object.keys(probe.win.designs).join() === "Old one,Pixel 9", "what has no name is not kept: " + Object.keys(probe.win.designs).join());
        }]
    ]
    // PE_POOR: a machine without the painter's Python packages. Every set fails, also the one that more than one value asked for
    readonly property var poorSteps: [
        [() => probe.win.trouble !== "", () => probe.win.show({ width: 75, layout: "circle" }, false)],
        [() => probe.kept("Old one").width === 75, () => {
            probe.check("P1", probe.kept("Old one").layout === "circle", "with no pictures to paint, two values set at once are kept all the same");
        }]
    ]
    property real turn0: 0
    Timer {
        id: mover
        interval: 40
        repeat: true
        onTriggered: {
            probe.moved++;
            probe.knobs.width = 66 + probe.moved * 0.3;
            if (probe.moved === 30)
                mover.stop();
        }
    }
    readonly property var plan: Quickshell.env("PE_POOR") ? probe.poorSteps : probe.steps
    property int at: 0
    property double since: Date.now()
    Timer {
        id: ticker
        interval: 20
        repeat: true
        onTriggered: {
            if (probe.at >= probe.plan.length)
                return;
            const s = probe.plan[probe.at];
            if (Date.now() - probe.since > 25000) {
                probe.check("step", false, "step " + (probe.at + 1) + " never came: " + s[0]);
                probe.at = probe.plan.length;
                probe.finish();
                return;
            }
            if (!s[0]())
                return;
            probe.at++;
            probe.since = Date.now();
            s[1]();
            if (probe.at === probe.plan.length)
                probe.finish();
        }
    }
}

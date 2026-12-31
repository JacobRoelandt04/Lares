pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Io

import "modules/common/theme"
import "modules/bridge"
import "modules/bridge/data"

// =============================================================================
// phone_designs_probe.qml -- a drawn phone in Bridge's popup: the REAL PhoneDesigns (live: it reads PD_FILE, has the pictures painted by
// the real tools/bridge/phone_decor.py into a private cache) handed to the REAL BridgeService (not live) under the REAL BridgePopup.
// Each check prints `PD ok|FAIL <id>: <what>`; the last line is `PHONE_DESIGNS RESULT PASS|FAIL (<n>/<n> checks)`.
// Runner: tools/dev/phone_design_probe.sh.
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
        console.log("PD " + (ok ? "ok  " : "FAIL ") + id + ": " + what);
    }
    function finish(): void {
        console.log("PHONE_DESIGNS RESULT " + (probe.fails === 0 ? "PASS" : "FAIL") + " (" + (probe.checks - probe.fails) + "/" + probe.checks + " checks)");
        Qt.quit();
    }
    function write(o: var): void {
        if (file.path !== "")               // (loaded without its runner, by the smoke: there is no file)
            file.setText(typeof o === "string" ? o : JSON.stringify(o));
    }

    FileView {
        id: file
        path: Quickshell.env("PD_FILE")
        printErrors: false
        atomicWrites: true
    }
    PhoneDesigns {
        id: drawn
        live: true
        configPath: Quickshell.env("PD_FILE")
    }
    // a machine without the Python packages
    DesignBaker {
        id: poor
        python: Quickshell.env("PD_POOR")
        onFailed: (name, id, why) => probe.poorWhy = why
    }
    property string poorWhy: ""

    Window {
        visible: true
        width: popup.implicitWidth
        height: popup.implicitHeight
        color: Theme.surface
        BridgeService {
            id: svc
            live: false
            scenario: "other"           // "Pixel 6 Pro", 1440 x 3120
            mockLineMs: 0
            designs: drawn
        }
        BridgePopup {
            id: popup
            anchors.fill: parent
            service: svc
            flipOnOpen: false
        }
    }
    readonly property var design: popup.stage.design
    readonly property real wide: popup.stage.body.sk.w
    // every pair the stage ever wore: "<width> <pictures>"
    property var worn: []
    onDesignChanged: if (probe.design) probe.worn.push(probe.design.sk.w + " " + probe.design.decor)

    property var first: null
    property int at: 0
    property double since: Date.now()
    // [what must come true, what is then checked and done]
    readonly property var steps: [
        [() => svc.ready, () => {
            probe.check("A1", probe.design === null && probe.wide === 71.5 && Object.keys(drawn.looks).length === 0, "no file: the plain phone, no design");
            probe.write({ phones: { "pixel-6 PRO": { width: 70, layout: "bar", corner: 99 } } });
        }],
        [() => drawn.phones["pixel-6 PRO"] !== undefined, () => {
            probe.check("A2", probe.design === null && probe.wide === 71.5, "until its pictures are painted the plain phone stays");
        }],
        [() => probe.design !== null, () => {
            const d = probe.design;
            probe.first = d;
            probe.check("A3", probe.wide === 70 && popup.stage.body.lay.plateau[2] > 100 && popup.implicitWidth === 60 + 70 * 3.7, "the popup wears it, in its own width");
            probe.check("A4", String(popup.stage.body.decor) === "file://" + d.decor && popup.stage.body.decorAlbedo.status === Image.Ready && popup.stage.body.frameRelief.status === Image.Ready
                && popup.stage.body.decorAlbedo.sourceSize.width === 840, "in its own pictures, the fine ones (" + popup.stage.body.decorAlbedo.sourceSize.width + ")");
            probe.check("A5", d.sk.corner === 9.6, "a value out of range is its default");
            svc.scenario = "wired";
        }],
        [() => svc.current && svc.current.skin === "redmagic-10s-pro-moonlight", () => {
            probe.check("B1", probe.design === null && probe.wide === 76.14, "another phone keeps its own body");
            svc.config.apply({ devices: { "REDMAGIC 10S Pro": { skin: "Pixel 6 Pro" } } });
        }],
        [() => probe.design !== null, () => {
            probe.check("B2", probe.design === probe.first, "bridge.jsonc names the design for another phone");
            svc.config.apply({});
            svc.scenario = "other";
            probe.write({ phones: { "pixel-6 PRO": { width: 75, layout: "bar" } } });
        }],
        [() => drawn.phones["pixel-6 PRO"].width === 75, () => {
            probe.check("C1", probe.design === probe.first && probe.wide === 70, "changed: the pair it had stays until the new pictures are there");
            probe.write("{ this is no file");
        }],
        [() => probe.wide === 75, () => {
            probe.check("C2", probe.design.decor !== probe.first.decor, "then the new table and the new pictures, in one");
            const pairs = {};
            for (const w of probe.worn)
                pairs[w] = true;
            probe.check("C3", Object.keys(pairs).length === 2, "it never wore a table with another's pictures: " + Object.keys(pairs).length + " pairs");
            probe.check("C4", drawn.phones["pixel-6 PRO"] !== undefined, "a file that does not parse changes nothing");
            probe.write({ phones: {} });
        }],
        [() => probe.design === null, () => {
            probe.check("D1", probe.wide === 71.5 && Object.keys(drawn.looks).length === 0, "taken out of the file: the plain phone again");
            poor.ask("x", probe.first.sk, true);
        }],
        [() => probe.poorWhy !== "", () => {
            probe.check("E1", poor.need.indexOf("numpy") >= 0 && !poor.busy, "without the Python packages it says which: " + probe.poorWhy);
        }]
    ]
    Timer {
        interval: 20
        repeat: true
        running: true
        onTriggered: {
            if (probe.at >= probe.steps.length)
                return;
            const s = probe.steps[probe.at];
            if (Date.now() - probe.since > 25000) {
                probe.check("step", false, "step " + (probe.at + 1) + " never came: " + s[0]);
                probe.at = probe.steps.length;
                probe.finish();
                return;
            }
            if (!s[0]())
                return;
            probe.at++;
            probe.since = Date.now();
            s[1]();
            if (probe.at === probe.steps.length)
                probe.finish();
        }
    }
}

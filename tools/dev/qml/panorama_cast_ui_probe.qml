pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell

import "modules/panorama/data"
import "modules/panorama/popup"
import "modules/panorama/secondary"
import "modules/shell/scale"

// panorama_cast_ui_probe.qml -- the cast chip, the TV's tile and its detail on the mock service, driven by REAL pointer events (QtTest):
//   off      "cast": false: no chip, no mark, no scan (a census of the popup's items), the popup's picture the same with and without a cast service
//            (the runner compares the two PNGs this writes: PCU_TMP/off_a.png, off_b.png)
//   chip     a found TV is ONE chip in the parked row; the row appears in ONE step of implicitHeight
//   scan     progress, settings and the one-click cast action stay available as discovery refreshes
//   setup    future picture and mirror settings persist without starting a stream
//   connect  the cast's words in the chip ("Preparing…", "Connecting…", "Negotiating…"), no tile yet, no keep prompt
//   tile     the TV is a tile with the cast mark and its name, the chip is gone, ONE step of implicitHeight
//   detail   the Cast block (state with the mode, Stop casting), no brightness / VRR / bit depth, Mirror stays; a quality change is a draft until
//            Apply to stream (ONE restart); Stop casting goes down and the chip comes back
//   figures  the stream's figures in the detail: eight with their texts, two columns that flow, nothing over anything whatever the font, every figure
//            of ONE beat (the frames they change on), no delegate rebuilt, a figure that comes is ONE step of the height, a lost link leaves the
//            totals, held while the detail shows them and released with it
//   failure  the reason in the chip for its time, then the chip is back
// One line per check: `PU PASS|FAIL <what>`; the end is `PU RESULT PASS|FAIL (n of m)`.
Window {
    id: win
    width: 1100
    height: 900
    visible: true
    color: "#E9ECF3"

    CastMock {
        id: cm
        stepMs: 60
        beatMs: 100
        stopMs: 60
        scanMs: 40
    }
    PanoramaMock {
        id: svc
        scenario: "laptop"
        timeScale: 20
        castConfig: false
        cast: null
    }
    PanoramaPopup {
        id: popup
        service: svc
        fontFamily: "Inter"
        width: implicitWidth
        height: implicitHeight
        headerless: true
        parked: true
    }
    Loader {
        id: sideLoader
        x: 500
        sourceComponent: popup.secondaryComponent
    }
    TestCase { id: tc; name: "panocast"; when: false; windowShown: true }

    readonly property string tv: "wfd:02:AE:00:00:0A:01"
    readonly property string tvName: "[TV] Living Room OLED 65"
    property int total: 0
    property int bad: 0
    property int scans: 0
    property int ups: 0
    function check(ok: bool, what: string): void {
        win.total++;
        if (!ok)
            win.bad++;
        console.log("PU " + (ok ? "PASS " : "FAIL ") + what);
    }
    function wait(ms: int): void {
        tc.wait(ms);
    }
    function until(fn: var, ms: int): bool {
        for (let t = 0; t < ms; t += 20) {
            if (fn())
                return true;
            tc.wait(20);
        }
        return fn();
    }
    Connections {
        target: cm
        function onScanningChanged() {
            if (cm.scanning)
                win.scans++;
        }
        function onStarted() {
            win.ups++;
        }
    }
    function find(o: var, name: string): var {
        if (o.objectName === name)
            return o;
        for (const c of o.children) {
            const r = win.find(c, name);
            if (r)
                return r;
        }
        return null;
    }
    function findShown(o: var, name: string): var {
        if (o.objectName === name && o.visible)
            return o;
        for (const c of o.children) {
            const r = win.findShown(c, name);
            if (r)
                return r;
        }
        return null;
    }
    function count(o: var, name: string): int {
        let n = o.objectName === name ? 1 : 0;
        for (const c of o.children)
            n += win.count(c, name);
        return n;
    }
    function textLike(o: var, part: string): var {
        if (typeof o.text === "string" && o.text.indexOf(part) >= 0 && o.visible)
            return o;
        for (const c of o.children) {
            const r = win.textLike(c, part);
            if (r)
                return r;
        }
        return null;
    }
    function symbols(o: var): int {          // Texts in the cast mark's font, visible
        let n = o.font && o.font.family === "Symbols Nerd Font" && o.visible ? 1 : 0;
        for (const c of o.children)
            n += win.symbols(c);
        return n;
    }
    function click(it: var): void {
        const p = it.mapToItem(null, it.width / 2, it.height / 2);
        tc.mouseMove(win.contentItem, p.x - 3, p.y - 2);
        tc.mouseMove(win.contentItem, p.x, p.y);
        tc.mouseClick(win.contentItem, p.x, p.y);
    }
    readonly property var canvas: win.find(popup, "canvas")
    function chip(): var {
        return win.find(popup, "castChip");
    }
    // implicitHeight, sampled every frame while `act` runs: the number of changes
    property var _samples: []
    FrameAnimation {
        id: sampler
        running: false
        onTriggered: {
            const sec = sideLoader.item as DisplaySettings;
            win._samples.push([popup.implicitHeight, sec ? sec.implicitHeight : 0]);
        }
    }
    function stepsOf(act: var, ms: int): var {
        win._samples = [];
        sampler.running = true;
        win.wait(60);
        act();
        win.wait(ms);
        sampler.running = false;
        let a = 0, b = 0;
        const s = win._samples;
        for (let i = 1; i < s.length; i++) {
            if (s[i][0] !== s[i - 1][0]) a++;
            if (s[i][1] !== s[i - 1][1]) b++;
        }
        return { popup: a, side: b };
    }

    function grab(name: string): void {
        let done = false;
        if (!Quickshell.env("PCU_TMP"))
            return;
        const item = name.startsWith("side") ? sideLoader.item : popup;
        item.grabToImage(r => {
            r.saveToFile(Quickshell.env("PCU_TMP") + "/" + name);
            done = true;
        });
        win.until(() => done, 3000);
    }

    // ---- the figures ----
    readonly property var keys: ["fps", "kbps", "dropped", "rttMs", "repeated", "signalDbm", "behindMs", "linkMbps"]
    readonly property var full: ({ fps: 29.96, kbps: 8312, dropped: 3, rttMs: 4.1, repeated: 41, signalDbm: -52, behindMs: 340, linkMbps: 866.7 })
    readonly property var long: ({ fps: 60, kbps: 160300, dropped: 123456, rttMs: 1240, repeated: 98765, signalDbm: -100, behindMs: 123400, linkMbps: 144.4 })
    function cell(sec: var, k: string): var {
        return win.find(sec, "castFigure-" + k);
    }
    function figure(sec: var, k: string): string {
        const c = win.cell(sec, k);
        return c && c.visible ? win.find(c, "castFigureText").text : "";
    }
    // a name that reaches its figure, or a figure outside its column
    function crowded(sec: var): string {
        for (const k of win.keys) {
            const c = win.cell(sec, k);
            if (!c.visible)
                continue;
            const f = win.find(c, "castFigureText"), label = c.children.find(x => x !== f && x.text !== undefined);
            if (label.x + label.implicitWidth > f.x - 4 || f.x < 0 || f.x + f.width > c.width + 0.01)
                return k + " " + label.implicitWidth + " + " + f.implicitWidth + " of " + c.width;
        }
        return "";
    }
    property int _frame: 0
    property var _changes: ({})
    FrameAnimation {
        running: true
        onTriggered: win._frame++
    }
    function changed(): void {
        win._changes[win._frame] = (win._changes[win._frame] || 0) + 1;
    }
    function figures(sec: var): void {
        cm.pinned = win.full;
        win.until(() => win.figure(sec, "repeated") === "41", 2000);
        const texts = win.keys.map(k => win.figure(sec, k)).join("|");
        win.check(texts === "30 fps|8.3 Mbit/s|3|4 ms|41|-52 dBm|0.3 s|867 Mbit/s", "figures: the eight with their texts: " + texts);
        win.check(cm.figures.holds === 1, "figures: the detail holds them once (" + cm.figures.holds + ")");
        const col = win.cell(sec, "fps"), at = k => win.cell(sec, k).x + "," + win.cell(sec, k).y;
        const right = col.parent.width - col.width, row = popup.style.castFigureRow;
        win.check(win.keys.map(at).join(" ") === win.keys.map((k, i) => (i % 2 ? right : 0) + "," + Math.floor(i / 2) * row).join(" "), "figures: the stream's in the left column, the link's in the right: " + win.keys.map(at).join(" "));
        let tight = "";
        for (const font of ["Audiowide", "Inter"]) {
            popup.fontFamily = font;
            for (const set of [win.long, win.full]) {
                cm.pinned = set;
                win.wait(300);
                tight = tight || (win.crowded(sec) !== "" ? font + " " + win.crowded(sec) : "");
            }
        }
        win.check(tight === "" && win.figure(sec, "dropped") === "3", "figures: the longest and the shortest keep clear of their names, in Audiowide and in Inter" + (tight === "" ? "" : ": " + tight));

        // one beat: whatever changes, changes on one frame; nothing is rebuilt
        cm.pinned = null;
        win.wait(300);
        const cells = win.keys.map(k => win.cell(sec, k));
        const recs = cells.map(c => {
            const f = win.find(c, "castFigureText");
            f.textChanged.connect(win.changed);
            return f;
        });
        win._changes = ({});
        const b0 = cm._run.beats;
        win.until(() => cm._run.beats >= b0 + 6, 4000);
        const beats = cm._run.beats - b0, on = Object.keys(win._changes).length;
        const same = win.keys.every((k, i) => win.cell(sec, k) === cells[i]);
        win.check(same, "figures: no delegate is built anew at a beat");
        if (!same)
            return;                                       // (the recorded texts are gone with their delegates)
        recs.forEach(f => f.textChanged.disconnect(win.changed));
        win.check(on >= 2 && on <= beats + 1, "figures: all of one beat change on one frame (" + on + " frames for " + beats + " beats)");

        // a figure comes: the rows flow, ONE step of the height; the cells are the same ones
        cm.pinned = { fps: 30, dropped: 0, repeated: 0, behindMs: 0, kbps: 8000 };
        win.until(() => win.figure(sec, "signalDbm") === "", 2000);
        win.check(win.figure(sec, "rttMs") === "" && win.keys.filter(k => win.cell(sec, k).visible).map(at).join(" ") === ["0,0", right + ",0", "0," + row, right + "," + row, "0," + 2 * row].join(" "),
                  "figures: one with no source is not there and leaves no hole");
        win.wait(300);
        const st = win.stepsOf(() => { cm.pinned = win.full; }, 600);
        win.check(st.side === 1 && win.figure(sec, "linkMbps") === "867 Mbit/s" && win.keys.every((k, i) => win.cell(sec, k) === cells[i]), "figures: those that come are ONE step of the height (" + st.side + ")");

        // the link is lost: the totals stand, nothing live is shown as if it were
        const h = sec.implicitHeight;
        cm._apply({ event: "lost" });
        win.wait(60);
        const t2 = win.keys.map(k => win.figure(sec, k)).join("|");
        win.check(t2 === "–|–|3|–|41|–|–|–" && sec.implicitHeight === h, "figures: a lost link leaves the totals, the height stays: " + t2);
        const line = win.findShown(sec, "castLine");
        win.check(line.text === "Reconnecting…", "figures: ... and the state line says so (" + line.text + ")");
        cm._apply({ event: "retry", n: 1 });
        for (const s of ["scanning", "connecting", "negotiating", "streaming"])
            cm._apply({ event: "state", state: s });
        win.until(() => win.figure(sec, "fps") === "30 fps", 2000);
        win.check(win.figure(sec, "fps") === "30 fps" && !!win.textLike(sec, "reconnected once"), "figures: the stream is back: the figures and \"reconnected once\"");
    }

    function run(): void {
        win.wait(1800);                                   // the tiles are dealt in, then held (parked)

        // A setup label only earns a second line when it adds information.
        svc.load("integrated");
        const detail = sideLoader.item as DisplaySettings;
        detail.secondaryKey = svc.displays[0].name;
        win.wait(250);
        win.grab("integrated.png");
        win.grab("side-laptop.png");
        const laptopSize = win.findShown(detail, "laresScale");
        win.check(!!laptopSize && laptopSize.current === "default", "scale: physical display starts configured");
        win.click(laptopSize);
        win.wait(200);
        win.check(laptopSize.open && detail.handleEscape() && !laptopSize.open, "scale: Escape closes the size list");
        laptopSize.chosen("1.25");
        win.check(ShellScale.choice(detail.scaleId) === 1.25 && !svc.dirty, "scale: immediate, outside the display trial");
        laptopSize.chosen("default");
        win.check(ShellScale.choice(detail.scaleId) === null, "scale: back to the file");
        win.check(svc.setupName === svc.displays[0].label && popup._captionH === 0, "panel: no duplicate setup label");
        win.check(!popup.hints.length && !!win.textLike(detail, "HDMI is off"), "panel: the routine HDMI explanation lives in the laptop detail");
        svc.setupName = "Travel";
        win.check(popup._caption === "Travel", "panel: a custom setup name stays");
        svc.diagnostics = svc.diagnostics.concat([{ id: "mode-failed", kind: "mode-failed", severity: "error", title: "Mode rejected", body: "Try another mode." }]);
        win.check(popup.hints.length === 1 && popup.hints[0].id === "mode-failed", "panel: an actionable warning stays in view");
        win.grab("warning.png");
        svc.load("laptop");
        detail.secondaryKey = null;

        // ---- off
        win.check(win.count(popup, "castChip") === 0 && win.symbols(popup) === 0, "off: no chip, no cast mark anywhere in the popup (a census)");
        popup.selected = "eDP-1";
        win.until(() => !!sideLoader.item && sideLoader.item.ok, 1000);
        win.check(!!sideLoader.item && win.count(sideLoader.item, "castFigures") === 0, "off: no figures in a display's detail (a census)");
        popup.selected = "";
        win.wait(300);
        const h0 = popup.implicitHeight;
        win.grab("off_a.png");
        svc.cast = cm;                                    // a cast service is there, the config still says false
        svc.popupOpen = true;
        win.wait(400);
        win.check(win.scans === 0 && svc.castEnabled === false && svc.castDevices.length === 0, "off: a cast service and the view open: no scan, no devices (" + win.scans + ")");
        win.check(win.count(popup, "castChip") === 0 && popup.implicitHeight === h0, "off: still no chip, the popup's height is the same (" + popup.implicitHeight + ")");
        win.grab("off_b.png");

        // ---- chip: the config turns it on, the scan runs, ONE chip
        cm.scanMs = 400;
        let st = win.stepsOf(() => { svc.castConfig = true; }, 850);
        win.check(win.scans === 1 && svc.castDevices.length === 2, "chip: the scan ran once and found two devices (" + win.scans + ")");
        win.check(win.count(popup, "castChip") === 1 && win.chip().deviceName === win.tvName, "chip: ONE chip, for the capable TV (the phone has none)");
        win.check(popup.implicitHeight === h0 + win.canvas._rowH && st.popup === 2, "chip: one height step each for scan and results (" + st.popup + ")");
        const chip = win.chip(), scan = win.findShown(popup, "castScan");
        const pre = sideLoader.item as DisplaySettings;
        cm.scanMs = 600;
        win.click(scan);
        win.wait(120);
        win.check(svc.castScanning && !scan.enabled && !!win.textLike(popup, "Scanning"), "scan: manual refresh shows progress");
        win.grab("scan.png");
        win.until(() => !svc.castScanning, 1500);
        win.check(scan.enabled && win.scans === 2 && !win.textLike(popup, "Scanning"), "scan: refresh available again when idle");
        win.click(win.findShown(chip, "castSettings"));
        pre.secondaryKey = popup.secondaryKey;
        win.wait(150);
        win.check(popup.secondaryOpen && pre.beforeCast && !!win.findShown(pre, "castRes") && !!win.findShown(pre, "castFps")
                  && !!win.findShown(pre, "castBitrate") && !!win.findShown(pre, "castMirror"), "setup: all picture controls and mirror before casting");
        pre.setQ("res", "1280x720");
        win.check(pre.qNow.res === "1280x720" && cm.startCalls === 0, "setup: changing quality leaves the laptop alone");
        pre.setQ("res", "1920x1080");
        pre.setQ("fps", 30);
        win.check(!popup.handleEscape() && popup.stepBack() && !popup.secondaryOpen && !popup.stepBack(), "setup: Escape closes settings");
        cm.script("ok");
        cm.stepMs = 250;
        win._samples = [];
        sampler.running = true;
        win.click(win.findShown(chip, "castButton"));
        win.check(svc.castActive, "connect: one click on the icon starts casting");
        if (!svc.castActive)
            return;
        const seen = {};
        let tileEarly = false;
        const hConn = popup.implicitHeight;
        let hStable = true;
        for (let i = 0; i < 100 && svc.castPhase !== "streaming"; i++) {
            const t = chip.status;
            if (t !== "")
                seen[t] = true;
            if (svc.castPhase !== "streaming" && win.canvas.tileItem("LARES-CAST-1"))
                tileEarly = true;
            if (svc.castPhase !== "streaming" && popup.implicitHeight !== hConn)
                hStable = false;
            win.wait(20);
        }
        win.check(!!seen["Preparing…"] || !!seen["Connecting…"], "connect: the chip says what is going on: " + JSON.stringify(Object.keys(seen)));
        win.check(!tileEarly, "connect: the TV is no tile until the stream is up");
        win.check(hStable, "connect: the popup does not change size while it connects");
        win.check(svc.phase === "idle" && svc.postedToasts.length === 0, "connect: no keep prompt, no toast (phase " + svc.phase + ")");

        // ---- tile
        win.until(() => svc.castPhase === "streaming", 4000);
        win.wait(400);
        sampler.running = false;
        let tileSteps = 0;
        for (let i = 1; i < win._samples.length; i++)
            if (win._samples[i][0] !== win._samples[i - 1][0])
                tileSteps++;
        const tile = win.canvas.tileItem("LARES-CAST-1");
        win.check(!!tile && tile.cast === true && tile.label === win.tvName, "tile: the TV is a normal tile with its name (" + (tile ? tile.label : "none") + ")");
        win.check(!!tile && win.symbols(tile) >= 1, "tile: the cast mark is drawn in its corner");
        win.check(win.count(popup, "castChip") === 0, "tile: the chip is gone");
        win.check(win.canvas._rowH === win.canvas._castHeader && tileSteps === 1 && svc.phase === "idle", "tile: the parked row went in ONE step of implicitHeight, from the click to the tile (" + tileSteps + ")");
        win.check(!!win.canvas.tileItem("eDP-1") && win.canvas.tileItem("eDP-1").carry.cy > tile.carry.cy, "tile: placed ABOVE the laptop");

        // ---- detail
        win.click(tile);
        win.until(() => popup.secondaryOpen && popup.secondaryKey === "LARES-CAST-1", 2000);
        const sec = sideLoader.item as DisplaySettings;
        sec.secondaryKey = popup.secondaryKey;
        win.wait(300);
        const line = sec ? win.findShown(sec, "castLine") : null;
        win.check(!!line && line.text.indexOf("Casting · 1920 × 1080 @ 30 fps") === 0, "detail: the state line with the mode (" + (line ? line.text : "none") + ")");
        win.check(!!sec && !!win.findShown(sec, "stopCasting"), "detail: Stop casting");
        win.check(!!sec && !win.findShown(sec, "brightnessSlider") && !!win.textLike(sec, "Mirror the laptop"), "detail: no brightness, Mirror stays");
        win.check(!!sec && !win.textLike(sec, "Bit depth") && !win.textLike(sec, "Variable refresh") && !win.textLike(sec, "SDR"), "detail: no bit depth, no VRR, no colour blocks");
        // (the user's cast, 2026-11-23: resolution stood twice, and a rotation staged an Apply that changed nothing on the TV; ARM castdisplayrows)
        win.check(!!sec && !!win.findShown(sec, "castRes") && !win.findShown(sec, "resolutionDropdown") && !win.textLike(sec, "Rotation") && !win.textLike(sec, "Refresh"),
                  "detail: ONE resolution, the stream's; no Refresh and no Rotation of a display that is a stream");
        win.check(!!sec && !win.findShown(sec, "applyToStream"), "detail: no Apply to stream while nothing is changed");
        const sizes = win.findShown(sec, "castRes"), rates = win.findShown(sec, "castFps"), bits = win.findShown(sec, "castBitrate");
        win.check(sizes.options.length === 5 && sizes.options.some(o => o.key === "1366x768") && !sizes.options.some(o => o.key === "3840x2160")
                  && rates.options.map(o => o.key).join() === "24,25,30", "detail: only offered sizes and frame rates, no 1080p60 on this TV");
        win.click(sizes);
        win.wait(250);
        win.check(sizes.open && sec.handleEscape() && !sizes.open, "detail: Escape closes the stream size menu");
        win.until(() => !win.textLike(sec, "960 × 540"), 1000);
        win.click(bits);
        win.wait(250);
        win.check(bits.open && bits.options.some(o => o.key === "20M") && sec.handleEscape() && !bits.open, "detail: bitrate through 20M, Escape closes its menu");
        win.until(() => !win.textLike(sec, "20M"), 1000);
        const ups0 = win.ups;
        st = win.stepsOf(() => { sec.setQ("res", "1280x720"); }, 500);
        win.check(rates.options.map(o => o.key).join() === "24,25,30,60", "detail: 720p also offers 60");
        tc.mouseClick(rates, rates.width * 0.875, rates.height / 2);
        win.wait(150);
        win.check(sec.qNow.fps === 60, "detail: 60 fps selected");
        const ap = win.findShown(sec, "applyToStream");
        win.check(!!ap && st.side === 1, "detail: a changed quality offers Apply to stream, the side popup's height steps once (" + st.side + ")");
        win.check(win.ups === ups0 && svc.castPhase === "streaming", "detail: nothing restarted before the button");
        win.click(ap);
        win.until(() => svc.castPhase === "restarting", 600);
        win.until(() => svc.castPhase === "streaming", 5000);
        win.wait(200);
        win.check(win.ups === ups0 + 1 && svc.castQualityOf("LARES-CAST-1").fps === 60 && !win.findShown(sec, "applyToStream"), "detail: Apply to stream restarted the stream ONCE and saved the quality (" + (win.ups - ups0) + ")");

        // ---- figures
        win.figures(sec);

        // ---- stop
        win.click(win.findShown(sec, "stopCasting"));
        win.until(() => svc.castPhase === "idle", 5000);
        win.wait(400);
        win.check(!win.canvas.tileItem("LARES-CAST-1") || !win.canvas.tileItem("LARES-CAST-1").visible, "stop: the TV's tile is gone");
        win.check(win.count(popup, "castChip") === 1 && !popup.secondaryOpen && popup.selected === "", "stop: the chip is back and the detail is closed");
        win.check(cm.figures.holds === 0 && cm.stats === null, "figures: released with the cast's detail, nothing published any more (holds " + cm.figures.holds + ")");

        // ---- failure: the reason in the chip, then the chip is back
        cm.script("refused");
        svc.castKeeper.noticeMs = 900;
        const chip2 = win.chip();
        win.click(win.findShown(chip2, "castButton"));
        win.until(() => svc.castNotice !== null, 5000);
        win.check(chip2.notice === "Refused by the TV" && !!win.textLike(chip2, "Refused by the TV"), "failure: the chip says why (" + chip2.notice + ")");
        win.check(win.count(popup, "castChip") === 1 && svc.castPhase === "idle", "failure: the output is closed, the chip stays");
        win.until(() => chip2.notice === "", 3000);
        win.check(chip2.notice === "" && !!win.textLike(chip2, win.tvName), "failure: after its time the chip is back with the TV's name");

        // Moonlight is available during discovery, alongside Miracast.
        win.grab("miracast.png");
        cm.devices = [{ id: "moonlight", name: "Moonlight", capable: true, protocol: "moonlight" }].concat(cm.devices);
        cm.stepMs = 160;
        cm.scanMs = 5000;
        cm.script("ok");
        win.wait(150);
        win.grab("choices.png");
        const host = win.chip(), starts = cm.startCalls;
        win.check(host.deviceId === "moonlight" && win.count(popup, "castButton") === 2, "moonlight: both routes available");
        const title = win.findShown(popup, "castScanStatus"), face = win.findShown(host, "receiverFace");
        win.check(title.text === "Cast" && Math.abs(2 * title.x + title.width - title.parent.width) <= 1
                  && title.x + title.width < scan.x, "divider: centred title leaves the scan button clear");
        win.check(win.symbols(host) === 1 && win.textLike(host, "Moonlight").x === 0, "chip: only the cast icon beside the name");
        popup.parked = false;
        win.wait(850);
        const first = face ? face.poseY : 0;
        win.check(!!face && face.clock === win.canvas.floatClock && win.until(() => face.poseY !== first, 800),
                  "float: the receiver moves on the display clock");
        win.grab("floating.png");
        win.click(win.findShown(host, "castSettings"));
        pre.secondaryKey = popup.secondaryKey;
        win.wait(290);
        win.check(popup.secondaryOpen, "float: the moving receiver accepts a settings click");
        popup.parked = true;
        win.wait(120);
        win.grab("selected.png");
        const mirror = win.findShown(pre, "castMirror");
        const tvSize = win.findShown(pre, "laresScale");
        win.check(!!tvSize && tvSize.current === "auto", "scale: fit the TV before casting");
        win.click(tvSize);
        win.wait(220);
        win.click(win.textLike(pre, "75%"));
        win.wait(320);
        win.check(tvSize.current === "0.75" && !pre.menuOpen, "scale: pick a receiver size with the pointer");
        const tvRate = win.findShown(pre, "castBitrate");
        win.click(tvRate);
        win.wait(220);
        win.grab("side-bitrates.png");
        const high = win.textLike(pre, "40M");
        if (high)
            win.click(high);
        win.wait(320);
        win.check(!!high && !pre.menuOpen && pre.qNow.bitrate === "40M", "moonlight: highest bitrate is reachable before casting");
        if (pre.menuOpen)
            pre.handleEscape();
        pre.setQ("bitrate", "10M");
        win.check(pre.beforeCast && pre.moonlight && pre.qNow.res === "1280x720" && pre.qNow.fps === 60
                  && pre.qNow.bitrate === "10M" && !mirror.checked, "moonlight: starts at 720p60, 10M, extended");
        // Deliberately give the receivers opposite values. The new value
        // must already be in place on the first frame after the switch.
        svc.castSave(win.tv, null, true);
        const cover = win.find(pre, "detailCover");
        pre.secondaryKey = "cast:" + win.tv;
        win.check(!!cover && pre.secondarySwapsInPlace(pre.secondaryKey) && pre.moonlight
                  && win.until(() => cover.opacity > 0, 400), "detail: one curtain covers the controls on a switch");
        pre.secondaryKey = "cast:moonlight";
        win.wait(300);
        win.check(pre.moonlight && !mirror.checked && mirror.position === 0 && !cover.visible, "detail: fast return cancels the previous target");
        pre.secondaryKey = "cast:" + win.tv;
        win.check(win.until(() => pre.receiver === win.tv, 600) && mirror.checked && mirror.position === 1,
                  "detail: the next receiver starts on without rolling through the previous value");
        pre.secondaryKey = "cast:moonlight";
        win.check(win.until(() => pre.moonlight, 600) && !mirror.checked && mirror.position === 0,
                  "detail: returning to the first receiver starts off");
        win.wait(250);
        svc.castSave(win.tv, null, false);
        pre.setQ("res", "1920x1080");
        pre.setQ("fps", 30);
        pre.setQ("bitrate", "14M");
        win.click(mirror);
        win.wait(200);
        win.check(mirror.checked && svc.castKeeper.preferences("moonlight").mirror, "moonlight: mirror saved before casting");
        win.click(mirror);
        win.wait(200);
        win.check(!mirror.checked && cm.startCalls === starts && !svc.castActive && !svc.displays.some(d => d.cast), "moonlight: setup alone starts nothing");
        win.grab("side-before.png");
        const both = cm.devices;
        cm.devices = both.concat([{ id: "another", name: "Another TV", capable: true, protocol: "wfd" }]);
        win.wait(100);
        const kept = win.chip() === host && popup.secondaryOpen && pre.qNow.bitrate === "14M";
        win.check(kept, "moonlight: scan keeps the button and settings");
        if (!kept)
            return;
        const last = win.canvas._castSlot(2);
        win.check(last.width > 0 && last.x + last.width <= win.canvas.width - popup.style.canvasPad &&
                  last.y >= win.canvas._castSlot(0).y + last.height && last.y + last.height <= win.canvas.implicitHeight,
                  "moonlight: third receiver fits below the first two");
        cm.devices = both;
        win.wait(100);
        win.click(scan);
        win.wait(100);
        win.check(cm.scanning && popup.secondaryOpen, "moonlight: scan in progress with settings open");
        win.click(win.findShown(host, "castButton"));
        win.until(() => cm.step === "desktop", 1800);
        win.check(!cm.scanning && host.status === "Select Desktop on TV", "moonlight: fallback while waiting");
        win.grab("remote.png");
        win.until(() => svc.castPhase === "streaming", 2000);
        win.wait(300);
        win.check(cm.monitor === "LARES-CAST-1" && !cm.startOpts.audio && cm.startOpts.bitrate === "14M" &&
                  cm.startOpts.res === "1920x1080" && cm.startOpts.fps === 30 && svc.castDisplayName === cm.monitor &&
                  !!win.canvas.tileItem(cm.monitor), "moonlight: preselected picture on its own desktop");
        win.check(popup.secondaryKey === cm.monitor, "moonlight: settings follow the new tile");
        pre.secondaryKey = svc.castDisplayName;
        win.wait(200);
        win.check(tvSize.current === "0.75" && !pre.qDirty && cm.startCalls === starts + 1,
                  "scale: the receiver keeps its size on its new connector without a restart");
        tvSize.chosen("auto");
        win.check(ShellScale.choice("cast:moonlight") === null, "scale: automatic again");
        win.grab("extended.png");
        win.grab("side-up.png");
        win.check(!win.findShown(pre, "castFigures") && !!win.findShown(pre, "castMirror"), "moonlight: mirror available, no Miracast stats");
        win.click(win.findShown(pre, "castAudio"));
        pre.setQ("bitrate", "10M");
        win.click(win.findShown(pre, "applyToStream"));
        win.until(() => cm.startCalls > starts + 1 && svc.castPhase === "streaming", 3500);
        win.check(cm.startCalls === starts + 2 && cm.startOpts.bitrate === "10M" && cm.startOpts.audio === true, "moonlight: one reconnect for new bitrate and sound");
        win.click(win.findShown(pre, "castMirror"));
        win.until(() => cm.monitor === "eDP-1" && svc.castPhase === "streaming", 3500);
        win.check(cm.monitor === "eDP-1" && svc.castMirrored, "moonlight: switch to mirror");
        win.wait(300);
        win.grab("mirror.png");
        const stop = win.findShown(popup, "castQuickStop");
        win.check(!!stop, "moonlight: stop stays available");
        if (!stop)
            return;
        win.click(stop);
        win.until(() => svc.castPhase === "idle", 1500);
        win.check(!svc.castActive && cm.state === "idle" && svc.castKeeper.preferences("moonlight").mirror, "moonlight: host stops and mirror sticks");
        cm.devices = [];
        win.wait(150);
        win.check(!!win.textLike(popup, "No receivers found") && scan.visible && scan.enabled, "scan: empty result still offers refresh");
        win.grab("empty.png");

        // A TV that drops out of the scan immediately after the user chose it can still be cancelled.
        cm.devices = both.filter(d => d.id === win.tv);
        win.wait(150);
        win.click(scan);
        win.click(win.findShown(win.chip(), "castButton"));
        win.wait(100);
        win.check(cm.scanning && svc.castActive && svc.castPhase === "opening", "scan: Miracast click is held");
        cm.devices = [];
        cm.finishScan();
        win.wait(120);
        const cancel = win.findShown(popup, "castQuickStop");
        win.check(!!cancel && svc.castActive, "scan: cancellation survives a missing receiver");
        if (cancel)
            win.click(cancel);
        win.until(() => !svc.castActive, 1500);
        win.check(!svc.castActive, "scan: missing receiver stops cleanly");
    }
    Timer {
        interval: 200
        running: true
        onTriggered: {
            // a step that throws (an armed copy takes away what it reads) is a failed check, not a run with no result
            try {
                win.run();
            } catch (e) {
                win.check(false, "a step threw: " + e);
            }
            console.log("PU RESULT " + (win.bad === 0 ? "PASS" : "FAIL") + " (" + (win.total - win.bad) + " of " + win.total + ")");
            Qt.quit();
        }
    }
}

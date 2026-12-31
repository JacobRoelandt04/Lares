pragma ComponentBehavior: Bound

import QtQuick
import "../../common/components"
import "../../common/system"

import "CastParse.js" as CP
import "PanoramaModel.js" as Model
import "PanoramaStaging.js" as Staging

// =============================================================================
// CastKeeper.qml -- the glue between a cast (CastService / CastMock), the displays and the engine (docs/contracts/panorama.md section 10).
// ONE per PanoramaService and one per PanoramaMock (the same rules, so the mock cannot differ). It owns the ORDER of a cast and nothing else:
//
//   Moonlight         Opens an extended output first. Sunshine captures one connector per run, so a change of output or
//                     quality reconnects. A mirror starts on the internal display. Either stops if its source disappears.
//   Miracast          cast.start(device, quality) FIRST: finding the TV, pairing and the dialogue touch no display, so workspaces 3 and 4 stay on
//                     the laptop through every try that fails.
//                     EXTENDED: the tool says the TV wants its picture (`outputWanted`) -> openOutput(identity) -> the engine makes
//                     LARES-CAST-<n> -> the output is LISTED and the resolved setup has LANDED (liveDiff of the plan against it says "") ->
//                     cast.show(output).
//                     MIRRORED (the TV's stored setup says so: `storedFor`): NO OUTPUT AT ALL, the stream takes the internal one. `virtual`
//                     is true and the host shows the TV as a display that mirrors (a stand-in record).
//                     A MIRRORING OR DISABLED OUTPUT CANNOT BE REMOVED AND ONE DISABLED AS IT IS BORN KILLS THE CLIENTS BINDING IT (the
//                     2026-11-23 session: hyprpaper, the browser, the terminals and the shell died at 13:38:38), so a cast output only
//                     ever exists on and extended.
//   no picture        for `pictureMs` while a cast is made or made again: it is stopped (the tool's own end comes sooner: this is for a tool that
//                     hangs). A stop the tool does not end within `stopMs` closes the output all the same: the workspaces come back
//   the stream ends   (any reason: stopped / failed / peer-gone) -> closeOutput(name) ONCE and keepNames([]) -> idle; a failure leaves a
//                     `notice` for 6 s (the chip says why), then the cast service's failure is cleared
//   Miracast quality  another bitrate goes to the running stream; another size, rate or sound is agreed with the TV anew: ONE stop, ONE start
//                     (a change during that start: once more). A start that fails is the end, with its notice, like any other cast's
//   Miracast mirror   while it streams: the stream is given its other output, no pairing. To a mirror the cast's own output is closed, from a
//                     mirror it is made and waited for
//   scanIfDue()       cast.scan() at most once per `scanEveryMs`, never while a cast or a scan runs
//
// There is no keep trial: a cast display is the user's click, and stopping it is the revert. The engine sweeps a LARES-CAST output no
// live cast keeps (keepNames), so a crash anywhere in here leaves nothing behind.
//
// INPUTS the host sets: `cast`, `armed` (the config's "cast" AND the engine active AND a cast service), `popupOpen`, `outputs` (the present
// outputs, `castId` filled), `castMap` (output name -> cast identity, the engine's table), `plan` (resolve's answer).
// OUTPUTS the host connects: openOutput(identity), closeOutput(name), keepNames(names).
// =============================================================================
Item {
    id: root
    visible: false

    property var cast: null
    property bool armed: false
    // the quality of a TV not set up yet (panorama.jsonc castQuality)
    property var defaultQuality: Staging.CAST_QUALITY
    property bool popupOpen: false
    property var outputs: []
    property var castMap: ({})
    property var plan: null
    property int scanEveryMs: 30000
    property int openWaitMs: 10000         // under the tool's own wait for it (12 s), so the reason said is this one
    property int pictureMs: 150000         // over the tool's own end of the way to a picture (120 s)
    property int stopMs: 5000
    property int noticeMs: 6000
    // function(identity): {mirror, quality|null} -- the TV's stored setup (the host asks its store; null: none)
    property var storedFor: null

    signal openOutput(string identity)
    signal closeOutput(string name)
    signal keepNames(var names)

    // idle | opening (held by a scan) | starting | streaming | stopping | restarting
    readonly property string phase: root._phase
    readonly property string device: root._device
    readonly property string identity: root._ident
    readonly property string outputName: root._name
    readonly property bool active: root._phase !== "idle"
    // a cast is being made or made again (a lost link, a restart), from the click until the stream is up, has failed or was stopped; also one that
    // something else started on the cast service (the bar's glyph says so: PanoramaBarButton.working)
    readonly property bool working: root._phase === "opening" || root._phase === "starting" || root._phase === "restarting"
                                    || (root.cast !== null && (root.cast.state === "connecting" || root.cast.state === "negotiating"))
    // { device, text } for `noticeMs` after a cast that did not hold; null otherwise
    readonly property var notice: root._notice
    readonly property bool mirrored: root.active && root._virtual
    // the cast has no output of its own (it mirrors): the host stands a display record in for the TV
    readonly property bool virtual: root._phase !== "idle" && root._virtual

    // the words a chip shows while this device is the one being cast (instant swaps; "" when it is not the device or nothing is going on)
    function statusText(deviceId: string): string {
        if (root._phase === "idle" || root._device !== deviceId)
            return "";
        const st = root.cast ? root.cast.state : "idle";
        if (root._phase === "opening")
            return root._held ? "Waiting for the scan…" : "Preparing…";
        if (root._phase === "stopping" || st === "stopping")
            return "Stopping…";
        if (root._phase === "restarting" && !(st === "connecting" && root.cast.step === "desktop"))
            return "Restarting…";
        // the tool lost the link of a stream that was up and makes it again
        if (root._phase === "streaming" && (st === "connecting" || st === "negotiating"))
            return "Reconnecting…";
        if (st === "streaming")
            return "Casting";
        return (root.cast && CP.stepText(root.cast.step, root.cast.retried)) || "Preparing…";
    }

    function noticeFor(deviceId: string): string {
        return root._notice !== null && root._notice.device === deviceId ? root._notice.text : "";
    }

    // ---- the calls -----------------------------------------------------------------------------------------------------------------------
    // A CLICK IS NEVER DROPPED IN SILENCE: a refusal leaves its reason as the device's notice (the chip shows it), and the popup's own
    // scan is no refusal at all -- the cast is prepared and starts when the scan has ended (it ran 9-12 s with the chips on show, and
    // a Cast click in that span did nothing: "I had to press twice").
    function start(deviceId: string): bool {
        if (deviceId === "")
            return false;
        if (!root.armed || root.cast === null)
            return root._refuse(deviceId, "Casting is not ready");
        // (the device being cast says so on its own chip: no notice over its status)
        if (root._phase !== "idle")
            return root._device === deviceId ? false : root._refuse(deviceId, "Another cast is still going on");
        const st = root.cast.state;
        if (st !== "idle" && st !== "failed")
            return root._refuse(deviceId, "The last cast is still stopping");
        if (st === "failed")
            root.cast.clearFailure();
        root._clearNotice();
        root._device = deviceId;
        root._ident = "cast:" + deviceId;
        root._name = "";
        root._closed = true;
        root._phase = "opening";
        root._enter();
        return true;
    }

    function stop(): void {
        if (root._phase === "idle" || root._phase === "stopping")
            return;
        // nothing runs yet, held by the scan: there is no end to wait for
        if (!root._running()) {
            root._finish();
            return;
        }
        root._phase = "stopping";
        root._waiting = false;
        openWait.stop();
        stopWait.restart();
        root.cast.stop();
    }

    function applyQuality(q: var): void {
        if (root._phase !== "streaming" && root._phase !== "starting" && root._phase !== "restarting")
            return;
        const want = Staging.castQuality(q, root.defaultQuality);
        const now = root._quality && CP.quality(root.cast.mode, root._quality, true);
        if (root._device !== "moonlight" && root._phase === "streaming" && now !== null && want.res === now.res && want.fps === now.fps && want.audio === now.audio) {
            if (want.bitrate !== now.bitrate)
                root.cast.setBitrate(want.bitrate);
            root._quality = want;
            return;
        }
        root._restart(want);
    }

    function _restart(want: var): void {
        root._wanted = want;
        root._phase = "restarting";
        // (between the two runs: the one to come takes it)
        if (!root._running())
            return;
        root._again = true;
        root._waiting = false;
        openWait.stop();
        root.cast.stop();
    }

    // the chip was clicked while its notice stood: the notice goes, the click counts
    function dismissNotice(): void {
        root._clearNotice();
        if (root.cast && root.cast.state === "failed" && root._phase === "idle")
            root.cast.clearFailure();
    }

    function rescan(): bool {
        root._lastScan = 0;
        return root.scanIfDue();
    }

    function scanIfDue(): bool {
        if (!root.armed || root.cast === null || root._phase !== "idle" || root.cast.scanning || root._castBusy())
            return false;
        const now = Date.now();
        if (root._lastScan > 0 && now - root._lastScan < root.scanEveryMs)
            return false;
        if (!root.cast.scan())
            return false;                 // rejoin still pending, try again when it finishes
        root._lastScan = now;
        return true;
    }

    // The shell's start (or the engine becoming active): tell the engine which cast outputs are live (none unless a cast runs)
    function sync(): void {
        root.keepNames(root._name !== "" && !root._closed ? [root._name] : []);
        // (a mirrored cast keeps no name: it has no output)
    }

    // ---- private ---------------------------------------------------------------------------------------------------------------------------
    property string _phase: "idle"
    property string _device: ""
    property string _ident: ""
    property string _name: ""
    property bool _closed: true              // no output of this cast is open (never opened, or closed already)
    property bool _virtual: false            // the cast mirrors: no output, the stream takes the internal one
    property bool _waiting: false            // the output is wanted and not there (or its setup has not landed) yet
    property bool _held: false               // ready to begin, held by the popup's scan
    property var _quality: null              // what the running stream was started with
    property var _wanted: null               // the quality a restart takes (null: the stored one)
    property bool _again: false              // the run that is ending is followed by another
    property var _notice: null
    property real _lastScan: 0

    // the cast service has a run of its tool
    function _running(): bool {
        return !root._held && !!root.cast && root.cast.state !== "idle" && root.cast.state !== "failed";
    }

    function _castBusy(): bool {
        const st = root.cast.state;
        return root.cast.scanning || (st !== "idle" && st !== "failed");
    }

    function _outOf(ident: string): var {
        for (const o of root.outputs)
            if (o.castId === ident && o.standIn !== true)
                return o;
        return null;
    }

    function _internalName(): string {
        for (const o of root.outputs)
            if (Model.isInternal(o.name) && !Model.isIgnored(o.name))
                return o.name;
        return "";
    }

    function _stored(): var {
        return (typeof root.storedFor === "function" && root.storedFor(root._ident)) || { mirror: false, quality: null };
    }

    // Wi-Fi Direct only discloses modes after pairing. Remember the last successful offer per receiver.
    StateFile {
        id: offers
        statePath: stateHome + "/panorama/receivers.json"
        persist: !!root.cast && root.cast.handover === true
        property var saved: ({})
        function toState(): var { return { devices: offers.saved }; }
        function fromState(o: var): var {
            if (!o || !o.devices || typeof o.devices !== "object")
                return false;
            offers.saved = o.devices;
            return true;
        }
    }
    function preferences(deviceId: string): var {
        const saved = typeof root.storedFor === "function" ? root.storedFor("cast:" + deviceId) : null;
        const host = deviceId === "moonlight";
        const q = Staging.castQuality(saved && saved.quality, host ? Staging.MOONLIGHT_QUALITY : root.defaultQuality);
        const known = CP.usableModes(offers.saved[deviceId]);
        const options = host ? CP.MOONLIGHT : known || CP.usableModes(root.cast && root.cast.senderModes) || CP.COMMON;
        // Match rtsp.choose when a stored mode is no longer available.
        const want = q.res.split("x");
        const distance = key => {
            const pair = key.split("x");
            return Math.abs(Number(pair[0]) - Number(want[0])) + Math.abs(Number(pair[1]) - Number(want[1]));
        };
        const res = options[q.res] ? q.res : Object.keys(options).sort((a, b) => distance(a) - distance(b))[0];
        const size = res.split("x");
        const mode = { width: Number(size[0]), height: Number(size[1]), fps: q.fps, choices: options };
        const quality = CP.quality(mode, q, false);
        mode.fps = quality.fps;
        return { quality, mode, mirror: !!saved && saved.mirror, known: !!known || host };
    }

    function _wantMirror(): bool {
        return root._internalName() !== "" && root._stored().mirror === true;
    }

    // The cast begins (or begins again: a restart), in the shape now wanted. An extended one has no output yet; a restart's is there, and the new
    // setup is to have landed on it.
    function _enter(): void {
        root._held = root.cast.scanning;
        if (root._held) {
            if (root._device === "moonlight")
                root.cast.finishScan();
            return;
        }
        root._virtual = root._wantMirror();
        if (root._virtual) {
            if (!root._enabled(root._internalName())) {
                root._fail("Laptop display is off");
                return;
            }
            root._closeOutput();
            root._name = "";
            root._begin(root._internalName());
        } else if (!root._closed) {
            root._await();
        } else if (root._device === "moonlight") {
            // Sunshine captures a fixed connector from process startup.
            root._open();
        } else {
            root._begin("");
        }
    }

    // the TV wants its picture (or the mirror was switched off): the cast's own output is made, and shown once it is ready
    function _open(): void {
        root._virtual = false;
        root._closed = false;
        root.openOutput(root._ident);
        root._await();
    }

    function _await(): void {
        root._waiting = true;
        openWait.restart();
        root._look();
    }

    // while it streams the stored setup may have changed its mind
    function _follow(): void {
        if (root._phase !== "streaming" || root._wantMirror() === root._virtual)
            return;
        if (root._device === "moonlight") {
            root._restart(root._quality);
            return;
        }
        if (root._virtual) {
            root._open();
            return;
        }
        root._toMirror();
    }

    // the stream takes the laptop's output first, then the cast's own one goes
    function _toMirror(): void {
        root._waiting = false;
        openWait.stop();
        root._virtual = true;
        root.cast.show(root._internalName());
        root._closeOutput();
        root._name = "";
    }

    function _closeOutput(): void {
        if (root._closed)
            return;
        root._closed = true;
        const name = root._name !== "" ? root._name : root._nameOf(root._ident);
        if (name !== "")
            root.closeOutput(name);
        root.keepNames([]);
    }

    function _refuse(deviceId: string, text: string): bool {
        root._notice = { device: deviceId, text: text };
        noticeTimer.interval = root.noticeMs;
        noticeTimer.restart();
        return false;
    }

    function _opts(): var {
        const q = root._quality, o = { res: q.res, fps: q.fps, bitrate: q.bitrate };
        if (root._device === "moonlight" || q.audio === false)
            o.audio = q.audio;
        return o;
    }

    // the output is listed and the resolved setup has landed: it is shown
    function _look(): void {
        if (!root._waiting)
            return;
        const out = root._outOf(root._ident);
        const sp = out && root.plan && root.plan.specs ? root.plan.specs[out.name] : null;
        if (!out || !sp || Model.liveDiff(out, sp) !== "")
            return;
        root._waiting = false;
        openWait.stop();
        root._name = out.name;
        root.keepNames([root._name]);
        if (root._running())
            root.cast.show(root._name);
        else
            root._begin(root._name);
    }

    // `output`: what to show, "" when the cast's own one is made later (the tool's trial takes an output there is)
    function _begin(output: string): void {
        if (root._phase !== "restarting")
            root._phase = "starting";
        root._quality = root._wanted || (root._device === "moonlight" || offers.saved[root._device]
            ? root.preferences(root._device).quality : Staging.castQuality(root._stored().quality, root.defaultQuality));
        root._wanted = null;
        const o = root._opts();
        if (output === "")
            o.standIn = root._internalName() || root._anyName();
        if (!root.cast.start(root._device, output, o)) {
            root._setNotice("The cast could not start");
            root._finish();
        }
    }

    function _anyName(): string {
        const o = root.outputs.find(x => x.enabled !== false && !Model.isIgnored(x.name) && x.standIn !== true && x.castId !== root._ident);
        return o ? o.name : "";
    }

    function _enabled(name: string): bool {
        return name !== "" && root.outputs.some(o => o.name === name && o.enabled !== false);
    }

    function _fail(text: string): void {
        root._setNotice(text);
        root.stop();
    }

    // the one exit: the output goes (once), the engine is told nothing is live, and the cast service's failure outlives it only as the notice
    function _finish(): void {
        openWait.stop();
        stopWait.stop();
        root._waiting = false;
        root._held = root._again = false;
        root._closeOutput();
        root._virtual = false;
        root._name = "";
        root._phase = "idle";
        root._quality = root._wanted = null;
        if (root.popupOpen && root.armed && root.cast && root.cast.watchTV === true)
            root.cast.refreshHosts(false);
    }

    function _nameOf(ident: string): string {
        for (const n in root.castMap)
            if (root.castMap[n] === ident)
                return n;
        return "";
    }

    function _setNotice(text: string): void {
        root._notice = { device: root._device, text: text };
        noticeTimer.interval = root.noticeMs;
        noticeTimer.restart();
    }

    function _clearNotice(): void {
        noticeTimer.stop();
        root._notice = null;
    }

    function _onEnded(reason: string): void {
        if (root._phase === "idle")
            return;
        if (root._phase === "restarting" && root._again) {
            root._again = false;
            root._enter();
            return;
        }
        if (reason !== "stopped")
            root._setNotice(CP.failureText(root.cast.failure, reason));
        root._finish();
    }

    Connections {
        target: root.cast
        ignoreUnknownSignals: true
        function onRejoined(found: bool) {
            if (found) {
                root._device = root.cast.device;
                root._ident = "cast:" + root._device;
                root._virtual = !Model.isCast(root.cast.monitor);
                root._name = root._virtual ? "" : root.cast.monitor;
                root._closed = root._name === "";
                root._quality = root.preferences(root._device).quality;
                root._phase = "streaming";
                if (!root.armed)
                    root.stop();
            }
            root.sync();
            if (!found && root.popupOpen)
                root.scanIfDue();
        }
        function onOutputWanted() {
            if (root._phase !== "starting" && root._phase !== "restarting")
                return;
            if (root._wantMirror())
                root._toMirror();
            else
                root._open();
        }
        function onStarted() {
            if (root._device.startsWith("wfd:") && root.cast.mode && root.cast.mode.choices) {
                const choices = root.cast.mode.choices;
                if (JSON.stringify(offers.saved[root._device]) !== JSON.stringify(choices)) {
                    offers.saved = Object.assign({}, offers.saved, { [root._device]: choices });
                    offers.save();
                }
            }
            if (root._phase !== "starting" && root._phase !== "restarting")
                return;
            root._phase = "streaming";
            root._follow();
        }
        function onScanningChanged() {
            if (root._held && !root.cast.scanning)
                root._enter();
        }
        function onEnded(reason: string) {
            root._onEnded(reason);
        }
    }

    // A sleeping laptop loses its transport. End the cast before sleep, or on resume if the first signal was missed.
    Connections {
        target: root.active && root.cast && root.cast.handover === true ? Sleep.watcher : null
        function onAboutToSleep() { root.stop(); }
        function onResumed() { root.stop(); }
    }

    // the output's coming, the setup landing
    onOutputsChanged: {
        // Sunshine can fall back to another output if the requested one disappears.
        if (root._device === "moonlight" && (root._phase === "starting" || root._phase === "streaming"
                || (root._phase === "restarting" && !root._again && root._running()))
                && !root._enabled(root.cast.monitor))
            root.stop();
        else
            root._look();
    }
    onPlanChanged: {
        root._look();
        // (not inside the plan's own change: what it does changes the outputs, and with them the plan)
        Qt.callLater(root._follow);
    }
    onArmedChanged: {
        if (!root.armed || !root.cast) {
            if (root._phase !== "idle")
                root.stop();
            return;
        }
        // Reclaim a stream before the engine's first sweep. A mirror keeps no headless output.
        if (root._phase === "idle" && root.cast.handover === true && root.cast.rejoin())
            return;
        root.sync();
        if (root.popupOpen)
            root.scanIfDue();
    }
    onPopupOpenChanged: {
        if (!root.popupOpen)
            return;
        // Never offer yesterday's TV while verifying it, even inside the Wi-Fi scan cooldown.
        if (root.armed && !root.active && root.cast && root.cast.watchTV === true)
            root.cast.refreshHosts(true);
        root.scanIfDue();
    }

    Timer {
        interval: 12000
        repeat: true
        running: root.popupOpen && root.armed && !root.active && !!root.cast && root.cast.watchTV === true
        onTriggered: root.cast.refreshHosts(false)
    }

    Timer {
        interval: root.pictureMs
        running: root.active && root.working
        onTriggered: root._fail("No picture came through")
    }
    Timer {
        id: stopWait
        interval: root.stopMs
        onTriggered: root._closeOutput()
    }
    Timer {
        id: openWait
        interval: root.openWaitMs
        onTriggered: {
            if (root._waiting)
                root._fail("The display could not be made");
        }
    }
    Timer {
        id: noticeTimer
        onTriggered: {
            root._notice = null;
            if (root.cast && root.cast.state === "failed" && root._phase === "idle")
                root.cast.clearFailure();
        }
    }
}

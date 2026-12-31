pragma ComponentBehavior: Bound

import QtQuick
import QtQml
import Quickshell.Io

import "../../common/system"
import "CastParse.js" as CP

// =============================================================================
// CastService -- the cast to a display (Miracast or Moonlight). Contract: docs/contracts/panorama.md
// "Cast"; the tool: tools/panorama/lares-cast (JSON lines); the rules of reading its lines: CastParse.js.
//
// The service never creates or removes a Hyprland output: the Panorama engine owns it. `start()` is told its name, or "" with `opts.standIn` (an
// output there is now, for the tool's trial): then `outputWanted` comes once the TV has set up, and `show(name)` answers it.
// `live` is false until a host says so (a host that forgets cannot reach the machine). A cast is NEVER restarted by backoff
// (SupervisedStream would): one `start()` is one run of the tool, with its own bounded retries inside the tool.
//
// Surface:  live, enabled, toolPath | devices, scanning, scanError, function scan() |
//           state "idle"|"connecting"|"negotiating"|"streaming"|"stopping"|"failed", device, monitor, mode, failure, retried, step |
//           stats (the stream's figures, CastStats: null unless held), function holdStats(), function releaseStats() |
//           function start(deviceId, monitorName, opts): bool, function stop(), function clearFailure() |
//           function show(monitorName), function setBitrate(rate) (the cast goes on: no new pairing) |
//           signals outputWanted(), started(deviceId, monitorName) (the stream is up), ended(reason) (exactly once per accepted start:
//           "stopped" | "failed" | "peer-gone"), and the automatic stateChanged.
// =============================================================================
QtObject {
    id: root

    property bool live: false
    property bool enabled: true
    property string toolPath: RepoRoot.dir + "/tools/panorama/lares-cast"
    // The production shell can reclaim a running stream across a deploy. A standalone client owns its tool directly.
    property bool handover: false
    readonly property string _session: RepoRoot.dir + "/tools/panorama/lares-cast-session"
    property bool joining: false
    signal rejoined(bool found)
    // Seconds the tool scans for (its --seconds).
    property int scanSeconds: 8
    // The tool's own way out takes 7 s at the longest; this is the last resort on it.
    property int killAfterMs: 15000
    // A process's exit can be heard before the last bytes of its stdout: an end is judged this long after the exit.
    property int exitGraceMs: 80

    readonly property var devices: root._hosts.concat(root._receivers)
    property var _hosts: []
    property bool watchTV: false
    property var senderModes: null
    property var _receivers: []
    readonly property bool scanning: root._scanning
    property string scanError: ""

    property var _m: CP.initial()
    readonly property string state: root._m.state
    readonly property string device: root._m.device
    readonly property string monitor: root._m.monitor
    readonly property var mode: root._m.mode
    readonly property var failure: root._m.failure
    readonly property bool retried: root._m.retried
    readonly property string step: root._m.step
    // the stream's figures, once a beat while something shows them (CastStats)
    readonly property CastStats figures: CastStats {}
    readonly property var stats: root.figures.value
    function holdStats(): void {
        root.figures.hold();
    }
    function releaseStats(): void {
        root.figures.release();
    }

    signal outputWanted
    signal started(string deviceId, string monitorName)
    signal ended(string reason)

    property bool _scanning: false
    property bool _endedSent: true
    property var _argv: []
    property string _probeFor: ""

    function _tool(args: var): var {
        return ["setpriv", "--pdeathsig", "TERM", "--", root.toolPath].concat(args);
    }

    function rejoin(): bool {
        if (!root.handover || !root.live || !root.enabled || root._scanning || CP.active(root._m))
            return false;
        if (!root.joining) {
            root.joining = true;
            root._gen++;
            root._exitTimer.stop();
            root._launch(["setpriv", "--pdeathsig", "TERM", "--", root._session, "attach"]);
            root._joinTimer.restart();
        }
        return true;
    }

    function scan(): bool {
        if (root.joining)
            return false;
        if (!root.live || !root.enabled || root._scanning || CP.active(root._m))
            return false;
        root._scanning = true;
        root.scanError = "";
        root._probeFor = "scan";
        root._probe.command = ["test", "-x", root.toolPath];
        root._probe.running = true;
        return true;
    }

    // A paired host can start as soon as the Wi-Fi Direct scan releases its discovery request.
    function finishScan(): void {
        root._finishEarly = root._scanning;
        if (root._scan.running)
            root._scan.signal(15);
    }

    function start(deviceId: string, monitorName: string, opts: var): bool {
        if (!root.live || !root.enabled || root.joining || root._scanning || CP.active(root._m) || deviceId === "" || (monitorName === "" && !(opts && opts.standIn)))
            return false;
        const o = opts || {};
        let a = ["start", "--device", deviceId].concat(monitorName !== "" ? ["--monitor", monitorName] : ["--stand-in", String(o.standIn)]);
        if (o.res)
            a = a.concat(["--res", String(o.res)]);
        if (o.fps)
            a = a.concat(["--fps", String(o.fps)]);
        if (o.bitrate)
            a = a.concat(["--bitrate", String(o.bitrate)]);
        if (o.audio === false)
            a.push("--no-audio");
        else if (deviceId === "moonlight" && o.audio === true)
            a.push("--audio");
        if (o.audioDevice)
            a = a.concat(["--audio-device", String(o.audioDevice)]);
        root._gen++;
        root._exitTimer.stop();
        root._endedSent = false;
        root._argv = a;
        root.figures.take({ event: "begin", same: root._m.device === deviceId });
        root._m = CP.begin(deviceId, monitorName);
        root._probeFor = "start";
        root._probe.command = ["test", "-x", root.toolPath];
        root._probe.running = true;
        return true;
    }

    // what the tool shows from now on
    function show(monitorName: string): void {
        if (monitorName === "" || !CP.active(root._m) || root._m.state === "stopping")
            return;
        root._m = CP.shown(root._m, monitorName);
        root._tell({ output: monitorName });
    }
    function setBitrate(rate: string): void {
        root._tell({ bitrate: rate });
    }
    function _tell(words: var): void {
        if (root._castProc !== null && root._castProc.running)
            root._castProc.write(JSON.stringify(words) + "\n");
    }

    function stop(): void {
        if (!CP.active(root._m) || root._m.state === "stopping")
            return;
        root._m = CP.requestStop(root._m);
        if (root._castProc !== null && root._castProc.running) {
            if (root.handover)
                root._tell({ stop: true });
            else
                root._castProc.signal(15);
            root._killTimer.restart();
        } else {
            // not started yet (the executable test is out): there is nothing to wait for
            root._finish({ event: "ended", code: 0 });
        }
    }

    function clearFailure(): void {
        if (root._m.state === "failed")
            root._m = CP.initial();
    }

    // One reducer step; the signals follow the model's own latches.
    function _finish(ev: var): void {
        if (root.joining) {
            if (ev.event !== "resume")
                return;
            root._joinTimer.stop();
            root._endedSent = false;
            if (ev.device === "moonlight")
                root._hosts = [{ id: ev.device, name: ev.name, protocol: "moonlight", capable: true, note: "" }];
            else
                root._receivers = [{ id: ev.device, name: ev.name, protocol: "wfd", capable: true, note: "" }];
            root.figures.take({ event: "begin", same: false });
            root._m = CP.begin(ev.device, ev.monitor);
            root.rejoined(true);
            root.joining = false;  // the keeper has taken over the notification hold
            return;
        }
        root.figures.take(ev);
        if (ev.event === "stats")
            return;
        const before = root._m;
        const next = CP.reduce(before, ev);
        root._m = next;
        if (ev.event === "want-output" && next.ended === "" && next.state !== "stopping")
            root.outputWanted();
        if (!before.started && next.started)
            root.started(next.device, next.monitor);
        if (next.ended !== "" && !root._endedSent) {
            root._endedSent = true;
            root._killTimer.stop();
            root.ended(next.ended);
        }
    }

    function _onCastData(data: string): void {
        const parts = String(data).split("\n");
        for (let i = 0; i < parts.length; i++) {
            const ev = CP.parseLine(parts[i]);
            if (ev !== null)
                root._finish(ev);
        }
    }

    function _probed(code: int): void {
        if (root._probeFor === "scan") {
            if (code !== 0) {
                root._finishEarly = false;
                root._scanning = false;
                root.scanError = "tool: " + root.toolPath + " is not executable";
                return;
            }
            root.refreshHosts(false);
            if (root._finishEarly) {
                root._scanDone("");
                return;
            }
            root._scan.command = root._tool(["scan", "--seconds", String(root.scanSeconds)]);
            root._scan.running = true;
            return;
        }
        if (root._m.state !== "connecting" || root._endedSent)
            return;
        if (code !== 0) {
            root._finish({ event: "failed", reason: "tool", detail: root.toolPath + " is not executable" });
            root._finish({ event: "ended", code: 1 });
            return;
        }
        if (root.handover) {
            const tv = root.devices.find(d => d.id === root.device);
            root._launch(["setpriv", "--pdeathsig", "TERM", "--", root._session, "start", root.toolPath, tv ? tv.name : "TV"].concat(root._argv.slice(1)));
        } else {
            root._launch(root._tool(root._argv));
        }
    }

    // One Process per cast: a run's late exit or last bytes belong to its generation, never to the next cast.
    function _launch(argv: var): void {
        if (root._castProc !== null) {
            if (root._castProc.running)
                root._castProc.signal(9);
            root._castProc.destroy(2000);
        }
        root._castProc = root._castComp.createObject(root, { gen: root._gen, command: argv });
        root._castProc.running = true;
    }

    function _scanDone(text: string): void {
        if (!root._scanning)
            return;
        if (root._finishEarly) {
            root._finishEarly = false;
            root._scanning = false;
            return;
        }
        root._scanning = false;
        const r = CP.parseScan(text);
        if (r.error !== undefined) {
            root.scanError = r.error;
            return;
        }
        root._receivers = r.devices;
    }

    property Process _probe: Process {
        onExited: code => root._probed(code)
    }
    property bool _finishEarly: false
    // Independent of the longer Wi-Fi Direct scan. Never remove the controls for a running cast.
    function refreshHosts(fresh: bool): void {
        if (!root.handover || !root.live || !root.enabled || root.joining || CP.active(root._m))
            return;
        if (fresh)
            root._hosts = [];
        if (!root._local.running)
            root._local.running = true;
    }
    property Process _local: Process {
        command: root._tool(["hosts"])
        stdout: StdioCollector {
            id: localCollector
            onStreamFinished: {
                const found = CP.parseScan(localCollector.text);
                root.watchTV = found.watchTV === true;
                if (!CP.active(root._m))
                    root._hosts = found.devices || [];
                root.senderModes = found.senderModes || null;
            }
        }
    }
    property Process _scan: Process {
        stdout: StdioCollector {
            id: scanCollector
            onStreamFinished: root._scanDone(scanCollector.text)
        }
        onExited: code => {
            if (code !== 0 && root._scanning)
                scanFallback.restart();
        }
    }
    // an error line on stdout arrives with the stream's end; this only covers a tool that died without one
    property Timer _scanFallback: Timer {
        id: scanFallback
        interval: 300
        onTriggered: root._scanDone("")
    }
    property int _gen: 0
    property var _castProc: null
    property Component _castComp: Component {
        Process {
            id: castProc
            property int gen: 0
            stdinEnabled: true
            stdout: SplitParser {
                onRead: data => {
                    if (castProc.gen === root._gen)
                        root._onCastData(data);
                }
            }
            onExited: code => {
                if (castProc.gen === root._gen) {
                    root._exitCode = code;
                    root._exitTimer.restart();
                }
            }
        }
    }
    property int _exitCode: 0
    property Timer _joinTimer: Timer {
        interval: 2000
        onTriggered: if (root.joining) {
            root._castProc.signal(9);
            root.joining = false;
            root.rejoined(false);
        }
    }
    property Timer _exitTimer: Timer {
        interval: root.exitGraceMs
        onTriggered: {
            if (root.joining) {
                root._joinTimer.stop();
                root.joining = false;
                root.rejoined(false);
            } else if (!root._endedSent)
                root._finish({ event: "ended", code: root._exitCode });
        }
    }
    property Timer _killTimer: Timer {
        interval: root.killAfterMs
        onTriggered: if (root._castProc !== null && root._castProc.running)
            root._castProc.signal(9)
    }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../../auth/data"
import "../../common/theme"
import "LtopModel.js" as M

// =============================================================================
// LtopService.qml -- ltop's ONE connection to ltopd (docs/contracts/ltop.md), one per shell (ShellServices), and the
// model every popup reads: the latest tick, the history rings continued by every tick's own sample (`h`), the
// processes by pid while somebody watches, the windows by pid (app mode, the icon column).
//
//   live          false by default: nothing is opened (a host that forgets cannot reach the machine)
//   mock          LtopMock answers instead of the socket (the mockup, probes, SHELL_SERVICES=mock)
//   status        "off" | "connecting" | "up" | "absent" (no daemon on the socket: `lares setup`'s step)
//   hello, tick, rev (bumps on every tick), histLen
//   series(name, n)          the last n samples of a history series (oldest first; null: no figure)
//   procList                 this beat's processes (M.fromRow objects) while held, else []
//   windows                  pid -> { cls, title, address } while held
//   holdProcs() / releaseProcs()    a popup that shows the process list holds it (the daemon scans only then)
//   detail(pid, cb)          cb(answer)
//   signal(pid, sig, cb)     cb(ok, why); another user's process asks for the password through PasswordAsk
//   trackPid                 a pid whose memory is kept per beat for the detail's graph (`pidSeries`)
//   procSeries(pid, n)       a process's last n cpu figures (btop's mini graph; kept for every process while held)
//   interval                 the view's update interval (ms; the ladder INTERVALS), kept in view.json. While a popup
//                            holds the rate (holdRate / releaseRate) and it is under the beat, ltopd is asked for it
//                            (`rate`); with no popup open nothing is asked (the user's rule: no fast beat in the
//                            background). Over the beat the popup takes every n-th tick itself.
//                            The same holds say ltop is open (`open`): with none, ltopd lets go of a dGPU that is not
//                            busy (the GPU watch rule, docs/contracts/ltop.md section 5).
//   gpuWatch                 config/ltop.jsonc `gpuWatch` ({busyPct, windowS, resumeS}; ShellServices hands it), sent
//                            to ltopd at every hello and when it changes
//   savedView / saveView(o)  the view's state across opens and starts ($XDG_STATE_HOME/lares/ltop/view.json)
//   powerW / powerKind / powerSource   the whole machine's draw (LtopPower: a sensor, the discharging battery, or an estimate learned
//                            on battery; NaN / "" / "" when none); powerConfig is config/ltop.jsonc `power`. lumaWanted /
//                            lumaIntervalMs / takeLuma(v): the internal panel's luminance sampler (ScreenLuma in ShellScreen)
// =============================================================================
Scope {
    id: root

    property bool live: false
    property bool mock: false
    property string socketPath: "/run/lares/ltop.sock"
    // The asker of passwords (the shell's auth toast); a probe hands its own.
    property PasswordAsk passwordAsk: PasswordAsk {}

    readonly property string status: root.mock ? "up" : !root.live ? "off" : root._up ? "up" : root._everFailed ? "absent" : "connecting"
    property var hello: null
    property var tick: null
    property int rev: 0
    property int histLen: 0
    // every sample pushed since the connection (monotonic: the dot graphs' groups are pinned to it)
    property int histSeq: 0
    property var procList: []
    property var windows: ({})
    property int trackPid: 0
    readonly property var pidSeries: root._pidSeries
    readonly property int procHolds: root._holds
    readonly property var intervals: [250, 500, 1000, 2000, 3000, 5000, 10000]
    property int interval: 1000
    readonly property int rateHolds: root._rateHolds

    // ---- the popup's size, kept across opens and starts ($XDG_STATE_HOME/lares/ltop/size.json; "" keeps none) ----------
    property string statePath: ""
    property var savedSize: null
    function saveSize(w: real, h: real, shift: real): void {
        root.savedSize = { w: Math.round(w), h: Math.round(h), shift: Math.round(shift) };
        if (root.statePath === "")
            return;
        sizeFile.setText(JSON.stringify(root.savedSize) + "\n");
    }
    FileView {
        id: sizeFile
        path: root.statePath
        blockLoading: true
        atomicWrites: true
        printErrors: false
    }
    Process {
        id: stateDir
        command: ["mkdir", "-p", root.statePath.substring(0, root.statePath.lastIndexOf("/"))]
    }
    function _loadSize() {
        if (root.statePath === "")
            return;
        stateDir.running = true;
        try {
            const o = JSON.parse(sizeFile.text() || "null");
            if (o && o.w > 0 && o.h > 0)
                root.savedSize = o;
        } catch (e) {
            root.savedSize = null;
        }
        try {
            const v = JSON.parse(viewFile.text() || "null");
            if (v && typeof v === "object") {
                root.savedView = v;
                if (root.intervals.indexOf(v.interval) >= 0)
                    root.interval = v.interval;
            }
        } catch (e) {
            root.savedView = null;
        }
    }

    // ---- the view's state: btop remembers its interval, boxes, sort, columns...; ltop does in view.json, beside the
    // size (never in config/ltop.jsonc, which is the user's: it holds the defaults). Written once a beat at most.
    readonly property string viewPath: root.statePath === "" ? "" : root.statePath.substring(0, root.statePath.lastIndexOf("/")) + "/view.json"
    property var savedView: null
    property var _viewPending: null
    function saveView(v: var): void {
        root.savedView = v;
        root._viewPending = v;
        if (root.viewPath !== "")
            viewTimer.restart();
    }
    Timer {
        id: viewTimer
        interval: 1000
        onTriggered: {
            if (root._viewPending && root.viewPath !== "")
                viewFile.setText(JSON.stringify(root._viewPending) + "\n");
            root._viewPending = null;
        }
    }
    FileView {
        id: viewFile
        path: root.viewPath
        blockLoading: true
        atomicWrites: true
        printErrors: false
    }
    Component.onDestruction: if (root._viewPending && root.viewPath !== "") viewFile.setText(JSON.stringify(root._viewPending) + "\n")

    // ---- the interval ----------------------------------------------------------------------------------------------
    property int _rateHolds: 0
    function holdRate(): void {
        root._rateHolds++;
        root._sendRate();
        root._sendOpen();
    }
    function releaseRate(): void {
        root._rateHolds = Math.max(0, root._rateHolds - 1);
        root._sendRate();
        root._sendOpen();
    }
    // ltop is open while a popup holds the rate: ltopd reads the dGPU then, and lets go of it when nothing is open.
    property int _openSent: -1
    function _sendOpen(): void {
        const on = root._rateHolds > 0 ? 1 : 0;
        if (on === root._openSent)
            return;
        root._openSent = on;
        root._send({ cmd: "open", on: on === 1 });
    }
    property var gpuWatch: null
    onGpuWatchChanged: root._sendGpuWatch()
    function _sendGpuWatch(): void {
        const g = root.gpuWatch;
        if (g)
            root._send({ cmd: "gpuWatch", busyPct: Number(g.busyPct), windowS: Number(g.windowS), resumeS: Number(g.resumeS) });
    }
    function setInterval(ms: int): void {
        if (root.intervals.indexOf(ms) < 0 || ms === root.interval)
            return;
        root.interval = ms;
        root._sendRate();
    }
    readonly property int beatMs: root.hello && root.hello.beatMs > 0 ? root.hello.beatMs : 1000
    readonly property int askedRate: root._rateHolds > 0 && root.interval < root.beatMs ? root.interval : 0
    property int _rateSent: -1
    function _sendRate(): void {
        const ms = root.askedRate;
        if (ms === root._rateSent)
            return;
        root._rateSent = ms;
        root._send({ cmd: "rate", ms: ms });
    }

    // ---- history ----------------------------------------------------------------------------------------------------
    property var _rings: ({})
    property int _cap: 1800
    readonly property int historyCap: root._cap
    function series(name: string, n: int): var {
        // rev: the dependency that makes a binding re-read the ring on every tick.
        return root.rev < 0 ? [] : M.seriesTail(root._rings[name], n);
    }
    function _ring(name) {
        let r = root._rings[name];
        if (!r) {
            r = root._rings[name] = { buf: new Float64Array(root._cap).fill(NaN), head: 0, len: 0 };
            // A series that appears late starts where the others stand (null before it), as the daemon pads it.
            r.len = root.histLen;
        }
        return r;
    }
    function _push(sample) {
        for (const k in root._rings) {
            if (!(k in sample)) {
                const r = root._rings[k];
                r.buf[r.head] = NaN;
                r.head = (r.head + 1) % root._cap;
                r.len = Math.min(root._cap, r.len + 1);
            }
        }
        for (const k in sample) {
            const r = root._ring(k);
            const v = sample[k];
            r.buf[r.head] = v === null || v === undefined ? NaN : Number(v);
            r.head = (r.head + 1) % root._cap;
            r.len = Math.min(root._cap, r.len + 1);
        }
        root.histLen = Math.min(root._cap, root.histLen + 1);
        root.histSeq++;
    }
    function _loadHistory(h) {
        const rings = {};
        // The ring's SIZE is the daemon's `historyCap`. An older ltopd sent its history's LENGTH as `historyBeats`: a
        // daemon a minute old sized every ring to 60 and each graph stopped half way across its 120-sample span, the
        // oldest samples overwritten (round 3's "cull at the halfway point", after a reinstall). Never smaller than the
        // daemon's default of 30 minutes.
        const hc = Number(root.hello && root.hello.historyCap) || 0;
        root._cap = hc > 0 ? Math.max(60, hc) : Math.max(1800, Number(h.len) || 0);
        const len = Math.min(root._cap, Number(h.len) || 0);
        for (const k in h.series) {
            const a = h.series[k];
            const r = { buf: new Float64Array(root._cap).fill(NaN), head: 0, len: len };
            const from = Math.max(0, a.length - len);
            for (let i = from; i < a.length; i++)
                r.buf[i - from] = a[i] === null ? NaN : a[i];
            r.head = len % root._cap;
            rings[k] = r;
        }
        root._rings = rings;
        root.histLen = len;
        root.histSeq = Math.max(root.histSeq, len);
        root.rev++;
    }

    // ---- processes --------------------------------------------------------------------------------------------------
    property var _static: ({})
    property int _holds: 0
    property var _pidSeries: ({ cpu: [], mem: [] })
    // pid -> { buf: Float32Array(PROC_RING), head, len }: every process's cpu, one figure a tick, while the list is held.
    readonly property int procRing: 120
    property var _procRings: ({})
    function procSeries(pid: int, n: int): var {
        const r = root.rev < 0 ? null : root._procRings[pid];
        return r ? M.seriesTail(r, n) : [];
    }
    // The same two reads with no dependency on the tick: a popup that shows every n-th tick (an interval over the beat)
    // re-reads them on ITS serial, so its graphs move with its figures.
    function seriesNow(name: string, n: int): var {
        return M.seriesTail(root._rings[name], n);
    }
    function procSeriesNow(pid: int, n: int): var {
        const r = root._procRings[pid];
        return r ? M.seriesTail(r, n) : [];
    }
    function holdProcs() {
        root._holds++;
        if (root._holds === 1)
            root._send({ cmd: "watch", procs: true });
    }
    function releaseProcs() {
        root._holds = Math.max(0, root._holds - 1);
        if (root._holds === 0) {
            root._send({ cmd: "watch", procs: false });
            root._static = {};
            root._procRings = {};
            root.procList = [];
            root.windows = {};
        }
    }
    function _procs(p) {
        if (!p) {
            if (root.procList.length > 0)
                root.procList = [];
            return;
        }
        const st = root._static;
        for (let i = 0; i < p.new.length; i++) {
            const n = p.new[i];
            st[n[0]] = { comm: n[1], cmd: n[2], user: n[3], uid: n[4], start: n[5], kernel: n[6] };
        }
        for (let i = 0; i < p.gone.length; i++) {
            delete st[p.gone[i]];
            delete root._procRings[p.gone[i]];
        }
        const list = new Array(p.rows.length);
        const rings = root._procRings;
        for (let i = 0; i < p.rows.length; i++) {
            list[i] = M.fromRow(st[p.rows[i][0]], p.rows[i]);
            let r = rings[p.rows[i][0]];
            if (!r)
                r = rings[p.rows[i][0]] = { buf: new Float32Array(root.procRing).fill(NaN), head: 0, len: 0 };
            r.buf[r.head] = p.rows[i][3];
            r.head = (r.head + 1) % root.procRing;
            r.len = Math.min(root.procRing, r.len + 1);
        }
        if (root.trackPid > 0) {
            const me = list.find(x => x.pid === root.trackPid);
            const s = root._pidSeries;
            s.cpu.push(me ? me.cpu : null);
            s.mem.push(me ? me.mem : null);
            if (s.cpu.length > 600) {
                s.cpu.shift();
                s.mem.shift();
            }
        }
        root.procList = list;
    }
    // The detail opens with the cpu the list already kept for that process (its mini graph's ring), not an empty graph.
    onTrackPidChanged: root._pidSeries = { cpu: root.trackPid > 0 ? root.procSeriesNow(root.trackPid, root.procRing) : [], mem: [] }

    // ---- windows (app mode, the icon column) ----------------------------------------------------------------------------
    // `windowReader` (LtopWindows, made by the owner: Hyprland's toplevels, no fork) is asked while the list is held; the
    // mock has its own windows. Kept out of this file so a mockup or a probe needs no compositor.
    property var windowReader: null
    readonly property bool windowsWanted: root._holds > 0 && root.live && !root.mock
    onWindowsWantedChanged: if (root.windowReader) root.windowReader.wanted = root.windowsWanted
    onWindowReaderChanged: if (root.windowReader) root.windowReader.wanted = root.windowsWanted
    Connections {
        target: root.windowReader
        function onWindowsChanged() {
            if (root.windowsWanted)
                root.windows = root.windowReader.windows;
        }
    }
    function focusWindow(address: string): void {
        if (root.windowReader && address !== "")
            root.windowReader.focus(address);
    }

    // ---- requests -----------------------------------------------------------------------------------------------------
    property int _seq: 0
    property var _waiting: ({})     // id -> callback
    property var _detailWait: []    // callbacks, in order (detail answers carry the pid)
    function detail(pid: int, cb: var): void {
        root._detailWait.push({ pid: pid, cb: cb });
        root._send({ cmd: "detail", pid: pid });
    }
    function signal(pid: int, sig: int, cb: var): void {
        const proc = root.procList.find(x => x.pid === pid);
        const name = proc ? proc.comm : String(pid);
        const ask = (password) => {
            const id = "s" + (++root._seq);
            root._waiting[id] = answer => {
                if (answer.ok) {
                    cb(true, "");
                    return;
                }
                if (answer.needs === "password" && password === undefined) {
                    root._askPassword(pid, sig, name, answer.owner, cb);
                    return;
                }
                cb(false, String(answer.why || "refused"), answer);
            };
            const o = { cmd: "signal", pid: pid, sig: sig, id: id };
            if (password !== undefined)
                o.password = password;
            root._send(o);
        };
        ask(undefined);
    }
    function _askPassword(pid, sig, name, owner, cb) {
        if (!root.passwordAsk) {
            cb(false, "no way to ask for a password");
            return;
        }
        const id = root.passwordAsk.ask({
            source: "ltop", iconName: "utilities-system-monitor",
            title: "Send " + M.signalName(sig),
            body: "to " + name + " (" + pid + "), a process of " + (owner || "another user"),
            detail: "Your own password: ltop asks no face scan for this."
        }, (secret, reply) => {
            const sid = "s" + (++root._seq);
            root._waiting[sid] = answer => {
                if (answer.ok) {
                    reply(true);
                    cb(true, "");
                } else if (answer.needs === "password") {
                    reply(false, answer.why || "wrong password");
                } else {
                    reply(null, answer.why || "refused");
                    cb(false, String(answer.why || "refused"));
                }
            };
            root._send({ cmd: "signal", pid: pid, sig: sig, id: sid, password: secret });
        });
        const onCancel = cid => {
            if (cid === id) {
                root.passwordAsk.cancelled.disconnect(onCancel);
                cb(false, "cancelled");
            }
        };
        root.passwordAsk.cancelled.connect(onCancel);
    }

    property var _heldTicks: []
    function _takeTick(m) {
        if (m.h)
            root._push(m.h);
        root._procs(m.procs);
        if (root.mock && root._holds > 0)
            root.windows = mockFeed.windows;
        root.tick = m;
        root.rev++;
    }
    Connections {
        target: Theme
        function onCrossfadingChanged() {
            if (Theme.crossfading || root._heldTicks.length === 0)
                return;
            const held = root._heldTicks;
            root._heldTicks = [];
            for (let i = 0; i < held.length; i++)
                root._takeTick(held[i]);
        }
    }

    // ---- the wire --------------------------------------------------------------------------------------------------------
    function _line(text: string): void {
        let m = null;
        try {
            m = JSON.parse(text);
        } catch (e) {
            console.warn("ltop: an unreadable line from ltopd");
            return;
        }
        switch (m.t) {
        case "hello":
            root.hello = m;
            root._send({ cmd: "history" });
            if (root._holds > 0)
                root._send({ cmd: "watch", procs: true });
            // A daemon (re)started has no ask of ours.
            root._rateSent = -1;
            root._sendRate();
            root._openSent = -1;
            root._sendOpen();
            root._sendGpuWatch();
            break;
        case "tick":
            // A theme crossfade is a still picture of the frame before: a beat that lands under it would be a second copy
            // of every figure and graph for the fade. It waits, and lands in the turn the fade ends.
            if (Theme.crossfading)
                root._heldTicks.push(m);
            else
                root._takeTick(m);
            break;
        case "history":
            root._loadHistory(m);
            break;
        case "detail": {
            const i = root._detailWait.findIndex(w => w.pid === m.pid);
            if (i >= 0) {
                const w = root._detailWait.splice(i, 1)[0];
                if (typeof w.cb === "function")
                    w.cb(m);
            }
            break;
        }
        case "signal": {
            const cb = root._waiting[m.id];
            delete root._waiting[m.id];
            if (typeof cb === "function")
                cb(m);
            break;
        }
        }
    }
    function _send(o: var): void {
        if (root.mock) {
            mockFeed.handle(o);
            return;
        }
        if (!root._sock || !root._up)
            return;
        root._sock.write(JSON.stringify(o) + "\n");
        root._sock.flush();
    }

    // ---- the total power (LtopPower; docs/ltop.md "Total power") -----------------------------------------------------------------
    property var powerConfig: null
    readonly property real powerW: powerModel.totalW
    readonly property string powerKind: powerModel.kind
    readonly property string powerSource: powerModel.source
    readonly property bool lumaWanted: powerModel.lumaWanted
    readonly property int lumaIntervalMs: powerModel.lumaIntervalMs
    function takeLuma(v: real): void {
        powerModel.takeLuma(v, Date.now());
    }
    LtopPower {
        id: powerModel
        tick: root.tick
        open: root._rateHolds > 0
        // the mock's ticks never teach the machine's model
        stateDir: root.mock || root.statePath === "" ? "" : root.statePath.substring(0, root.statePath.lastIndexOf("/"))
        estimate: !root.powerConfig || root.powerConfig.estimate !== false
        screenContent: !root.powerConfig || root.powerConfig.screenContent !== false
    }

    // The mock's world, for the mockup and the probes.
    property alias mockLoad: mockFeed.load
    property alias mockDgpuAwake: mockFeed.dgpuAwake
    property alias mockFrozen: mockFeed.frozen
    readonly property int mockRate: mockFeed.rate
    function mockBeat(): void {
        if (root.mock)
            mockFeed.beat();
    }

    LtopMock {
        id: mockFeed
        running: root.mock
        onLine: text => root._line(text)
    }

    // Sockets are made fresh for every attempt and torn down one turn after an error (MpdClient's two laws: an errored
    // Quickshell Socket does not reconnect, and one destroyed inside its own error signal crashes the shell).
    property var _sock: null
    property bool _up: false
    property bool _everFailed: false
    property int _attempt: 0
    onLiveChanged: root._sync()
    onMockChanged: root._sync()
    Component.onCompleted: {
        root._loadSize();
        root._sync();
    }
    function _sync() {
        if (root.live && !root.mock) {
            if (!root._sock)
                root._connect();
        } else {
            root._close();
        }
    }
    function _connect() {
        root._close();
        const s = sockComponent.createObject(root, { path: root.socketPath });
        s.error.connect(() => Qt.callLater(() => {
            if (!s.dead)
                root._dropped();
        }));
        root._sock = s;
        s.connected = true;
    }
    function _close() {
        const s = root._sock;
        root._sock = null;
        root._up = false;
        if (s) {
            s.dead = true;
            s.connected = false;
            s.destroy();
        }
    }
    function _dropped() {
        root._close();
        root._everFailed = true;
        if (!root.live || root.mock)
            return;
        retry.interval = Math.min(30000, 1000 * Math.pow(2, Math.min(root._attempt, 5)));
        root._attempt++;
        retry.restart();
    }
    Timer {
        id: retry
        repeat: false
        onTriggered: if (root.live && !root.mock) root._connect()
    }
    Component {
        id: sockComponent
        Socket {
            id: sock
            property bool dead: false
            parser: SplitParser {
                splitMarker: "\n"
                onRead: data => {
                    if (!sock.dead)
                        root._line(data);
                }
            }
            onConnectionStateChanged: {
                if (sock.dead)
                    return;
                if (sock.connected) {
                    root._up = true;
                    root._attempt = 0;
                } else {
                    root._dropped();
                }
            }
        }
    }
}

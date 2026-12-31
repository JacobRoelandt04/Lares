pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../../auth/data"
import "../../common/system/DrmRules.js" as Drm
import "../../common/theme"
import "LtopModel.js" as M

// =============================================================================
// LtopService.qml -- ltop's ONE connection to ltopd (docs/contracts/ltop.md), one per shell (ShellServices), and the
// model every popup reads: the latest tick, the history, the processes by pid while a popup shows them, the windows by
// pid (app mode, the icon column).
//
// CLOSED, NOTHING HAPPENS HERE. ltopd keeps the history by itself; this shell hears from it once in five minutes (`askedRate`), with the
// rows it has not had (`past`), so an open has few to read. Open, a tick comes at the view's interval, and holds what the popup said it
// shows (`show`). `_tell` says all of it, a line a subject, and only what changed.
//
//   live          false by default: nothing is opened (a host that forgets cannot reach the machine)
//   mock          LtopMock answers instead of the socket (the mockup, probes, SHELL_SERVICES=mock)
//   status        "off" | "connecting" | "up" | "absent" (no daemon on the socket: `lares setup`'s step)
//   hello, tick, rev (bumps on every tick), histLen
//   series(name, n)          the last n samples of a history series (oldest first; null: no figure)
//   show(popup, what)        what a popup shows: { procs, cols (LtopLayout.dataCols), sensors }; null as it goes. ltopd reads no more
//                            than all of them need
//   procList                 the processes (M.fromRow objects) while one shows them, else []: a process whose figures stood still is
//                            the object it was
//   windows                  pid -> { cls, title, address } while the processes are shown
//   detail(pid, cb)          cb(answer)
//   signal(pid, sig, cb)     cb(ok, why); another user's process asks for the password through PasswordAsk
//   trackPid                 a pid whose memory is kept per tick for the detail's graph (`pidSeries`)
//   procSeries(pid, n)       a process's last n cpu figures (btop's mini graph; kept for every process while they are shown)
//   interval                 the view's update interval (ms; the ladder INTERVALS), kept in view.json: the ticks' while a popup holds
//                            the rate (holdRate / releaseRate). The same holds say ltop is open (`open`): with none, ltopd
//                            lets go of a dGPU that is not busy (the GPU watch rule, docs/contracts/ltop.md section 5)
//   config                   config/ltop.jsonc (ShellServices hands it): `gpuWatch` and the graphs' words go to ltopd, `power` to LtopPower
//   savedView / saveView(o)  the view's state across opens and starts ($XDG_STATE_HOME/lares/ltop/view.json)
//   powerW / powerKind / powerSource   the whole machine's draw (LtopPower: a sensor, the discharging battery, or an estimate learned
//                            on battery; NaN / "" / "" when none). lumaWanted / lumaIntervalMs / takeLuma(v): the internal
//                            panel's luminance sampler (ScreenLuma in ShellScreen)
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
    // every row had so far (monotonic: the dot graphs' groups are pinned to it)
    property int histSeq: 0
    property var procList: []
    property var windows: ({})
    property int trackPid: 0
    readonly property var pidSeries: root._pidSeries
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

    // ---- what ltopd is asked for ------------------------------------------------------------------------------------
    property int _rateHolds: 0
    function holdRate(): void {
        root._rateHolds++;
    }
    function releaseRate(): void {
        root._rateHolds = Math.max(0, root._rateHolds - 1);
    }
    function setInterval(ms: int): void {
        if (root.intervals.indexOf(ms) >= 0)
            root.interval = ms;
    }
    readonly property int askedRate: root._rateHolds > 0 ? root.interval : powerModel.lesson ? 5000 : 300000
    property var config: null
    // the monitors (FocusedScreen.outputs): the panel's mode is one of the things its draw hangs on
    property var outputs: []

    property var _shown: []         // [{ by, what }]
    function show(by: QtObject, what: var): void {
        root._shown = root._shown.filter(s => s.by !== by).concat(what ? [{ by: by, what: what }] : []);
    }
    readonly property bool procsShown: root._shown.some(s => s.what.procs)
    // A share of the CPU takes two looks: the second comes soon after the first, while the popup still opens.
    Timer {
        id: secondLook
        interval: 300
        onTriggered: if (root.procsShown) root._send([{ cmd: "tick" }])
    }

    // the series ltopd keeps for a graph that draws them only ("cpu.user", "gpu.watts")
    function _words(box: string): var {
        const c = root.config?.[box];
        return [c?.graphUpper, c?.graphLower].filter(w => !!w).map(w => box + "." + w);
    }
    readonly property var _asks: [
        { cmd: "quiet", draws: root._words("cpu").concat(root._words("gpu")) },
        root.config?.gpuWatch ? Object.assign({ cmd: "gpuWatch" }, root.config.gpuWatch) : null,
        { cmd: "open", on: root._rateHolds > 0 },
        { cmd: "watch", procs: root.procsShown, cols: ["gpu", "net", "io"].filter(c => root._shown.some(s => s.what.cols.indexOf(c) >= 0)), sensors: root._shown.some(s => s.what.sensors) },
        { cmd: "rate", ms: root.askedRate }
    ]
    // (once a turn: an open says all it wants in one go, and gets one tick for it)
    on_AsksChanged: Qt.callLater(root._tell)
    property var _told: ({})
    function _tell() {
        const news = root.hello ? root._asks.filter(o => o && root._told[o.cmd] !== JSON.stringify(o)) : [];
        for (const o of news)
            root._told[o.cmd] = JSON.stringify(o);
        root._send(news);
        // (here, not as the popup goes: with another in its place in the same turn ltopd hears nothing, and says only what changed)
        if (!root.procsShown && root.procList.length > 0)
            root._forgetProcs();
    }

    // ---- history ----------------------------------------------------------------------------------------------------
    property var _rings: ({})
    property int _cap: 1800
    readonly property int historyCap: root._cap
    function series(name: string, n: int): var {
        // rev: the dependency that makes a binding re-read the ring on every tick.
        return root.rev < 0 ? [] : M.seriesTail(root._rings[name], n);
    }
    // Rows of the history, oldest first: `n` of them, `series` each one's figures, or one figure that stood through all of them. A series
    // without a word has none in these rows.
    function _past(n, series) {
        const cap = root._cap;
        for (const k in series)
            if (!root._rings[k])
                // one that is new starts where the others stand
                root._rings[k] = { buf: new Float64Array(cap).fill(NaN), head: root.histSeq % cap, len: root.histLen };
        for (const k in root._rings) {
            const r = root._rings[k];
            const v = series[k];
            const each = v instanceof Array;
            for (let i = 0; i < n; i++) {
                const x = each ? v[i] : v;
                r.buf[r.head] = x === null || x === undefined ? NaN : x;
                r.head = (r.head + 1) % cap;
            }
            r.len = Math.min(cap, r.len + n);
        }
        root.histLen = Math.min(cap, root.histLen + n);
        root.histSeq += n;
    }
    // A daemon's history from its start. The rings' SIZE is its `historyCap`: sized by the rows it had, a daemon a minute old cut every graph
    // half way across its span.
    function _newHistory() {
        root._cap = Math.max(60, Number(root.hello.historyCap) || 1800);
        root._rings = {};
        root.histLen = 0;
    }

    // ---- processes --------------------------------------------------------------------------------------------------
    // ltopd says who is new, who is gone and whose figures changed; the others stand as they were.
    property var _byPid: ({})
    property var _static: ({})
    property var _pidSeries: ({ cpu: [], mem: [] })
    // pid -> { buf: Float32Array(procRing), head, len, at, cpu }: every process's cpu, a figure a look. One whose figures stand still is not
    // written: its ring is brought up to date (from look `at`, with the `cpu` it had) when it is next written or read.
    readonly property int procRing: 120
    property var _procRings: ({})
    property int _looks: 0
    function _catchUp(r, look) {
        const n = Math.min(root.procRing, look - r.at);
        for (let i = 0; i < n; i++) {
            r.buf[r.head] = r.cpu;
            r.head = (r.head + 1) % root.procRing;
        }
        r.len = Math.min(root.procRing, r.len + Math.max(0, n));
        r.at = look;
    }
    function procSeries(pid: int, n: int): var {
        const r = root.rev < 0 ? null : root._procRings[pid];
        if (!r)
            return [];
        root._catchUp(r, root._looks);
        return M.seriesTail(r, n);
    }
    function _forgetProcs() {
        root._byPid = {};
        root._static = {};
        root._procRings = {};
        root.procList = [];
        root.windows = {};
    }
    function _procs(p) {
        if (!p || !root.procsShown)
            return;
        const st = root._static;
        const rings = root._procRings;
        const byPid = root._byPid;
        for (const pid of p.gone) {
            delete st[pid];
            delete rings[pid];
            delete byPid[pid];
        }
        for (const n of p.new)
            st[n[0]] = { comm: n[1], cmd: n[2], user: n[3], uid: n[4], start: n[5], kernel: n[6] };
        root._looks++;
        if (root.procList.length === 0)
            secondLook.start();
        for (const row of p.rows) {
            const pid = row[0];
            byPid[pid] = M.fromRow(st[pid], row);
            const r = rings[pid] || (rings[pid] = { buf: new Float32Array(root.procRing).fill(NaN), head: 0, len: 0, at: root._looks - 1, cpu: 0 });
            root._catchUp(r, root._looks - 1);
            r.cpu = row[3];
        }
        root.procList = Object.values(byPid);
        if (root.trackPid > 0) {
            const me = byPid[root.trackPid];
            const add = (list, v) => list.slice(-599).concat([v]);
            root._pidSeries = { cpu: add(root._pidSeries.cpu, me ? me.cpu : null), mem: add(root._pidSeries.mem, me ? me.mem : null) };
        }
    }
    // The detail opens with the cpu the list already kept for that process (its mini graph's ring), not an empty graph.
    onTrackPidChanged: root._pidSeries = { cpu: root.trackPid > 0 ? root.procSeries(root.trackPid, root.procRing) : [], mem: [] }

    // ---- windows (app mode, the icon column) ----------------------------------------------------------------------------
    // `windowReader` (LtopWindows, made by the owner: Hyprland's toplevels, no fork) is asked while the list is shown; the
    // mock has its own windows. Kept out of this file so a mockup or a probe needs no compositor.
    property var windowReader: null
    readonly property bool windowsWanted: root.procsShown && root.live && !root.mock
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
        root._send([{ cmd: "detail", pid: pid }]);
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
            root._send([o]);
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
            root._send([{ cmd: "signal", pid: pid, sig: sig, id: sid, password: secret }]);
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
        // (a daemon of the first protocol: each second's own row)
        if (m.h)
            root._past(1, m.h);
        else if (m.past)
            root._past(m.past.n, m.past.series);
        root._procs(m.procs);
        if (root.mock && root.procsShown)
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
            // A daemon (re)started: it knows nothing of us, nor we of its processes.
            root.hello = m;
            root._newHistory();
            root._forgetProcs();
            root._told = {};
            if (!(m.v >= 2))
                root._send([{ cmd: "history" }]);
            root._tell();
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
            root._newHistory();
            root._past(m.len, m.series);
            root.rev++;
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
    // Lines that go out as one.
    function _send(lines) {
        if (root.mock)
            mockFeed.hear(lines);
        if (lines.length === 0 || !root._sock || !root._up)
            return;
        root._sock.write(lines.map(o => JSON.stringify(o) + "\n").join(""));
        root._sock.flush();
    }

    // ---- the total power (LtopPower; docs/ltop.md "Total power") -----------------------------------------------------------------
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
        hello: root.hello
        panelMode: root.outputs.filter(o => Drm.isPanel(o.name, "")).map(o => [o.width, o.height, Math.round(o.refresh), o.cm].join(" ")).join()
        open: root._rateHolds > 0
        // the mock's ticks never teach the machine's model
        stateDir: root.mock || root.statePath === "" ? "" : root.statePath.substring(0, root.statePath.lastIndexOf("/"))
        estimate: root.config?.power?.estimate !== false
        screenContent: root.config?.power?.screenContent !== false
    }

    // The mock's world, for the mockup and the probes.
    property alias mockLoad: mockFeed.load
    property alias mockDgpuAwake: mockFeed.dgpuAwake
    property alias mockFrozen: mockFeed.frozen
    property alias mockFirst: mockFeed.first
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

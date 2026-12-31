pragma ComponentBehavior: Bound

import QtQuick

// =============================================================================
// LtopMock.qml -- ltopd's stand-in: lines in the daemon's own shapes (docs/contracts/ltop.md) for the mockup, the probes
// and the mock shell. A laptop: 16 cores, an iGPU driving the panel, a dGPU asleep (until `dgpuAwake`), an NPU, sensors,
// a battery; a process tree of ~70 with a browser, a terminal, an editor and a game that wakes the dGPU. Its answers:
// detail; a signal to its own user's processes is sent (the row goes), to root's asks for the password ("right").
//
//   line(text)   one line, as the socket would deliver it     hear(lines)  commands, as the service sends them in one go
//   running, beatMs, load (0..1, scales the cpu), dgpuAwake, frozen (no new ticks: a still for a grab)
//   rate         the last `rate` asked (ms): a tick that often, with the history's rows since the one before
//   first        it speaks the FIRST protocol, as an ltopd from before the second: a tick a second with that second's row, the past on
//                asking, every process's row (a probe's)
// =============================================================================
QtObject {
    id: mk

    property bool running: false
    property int beatMs: 1000
    property real load: 0.35
    property bool dgpuAwake: false
    property bool frozen: false
    property int historyBeats: 1800
    // How far the daemon's history has filled when the shell comes.
    property int historyLen: 600
    property bool first: false
    property int rate: 0
    // What the shell told the daemon (the `open` and `gpuWatch` commands), for a probe to read.
    property bool open: false
    property var gpuWatch: null
    // The tick's `power` (the machine's total draw from a sensor): null by default (this laptop has none), a figure
    // to stand in for a machine with psys or a PSU chip; `powerSource` names it.
    property var totalW: null
    property string powerSource: "psys"
    readonly property int _every: mk.first ? mk.beatMs : mk.rate
    readonly property var windows: mk._windows

    signal line(string text)

    // What is watched: { procs, cols, sensors }.
    property var _watch: ({})
    // The rows sent, by pid: one goes again when it says something else.
    property var _sent: ({})
    // The machine's clock in beats, the moment its figures are made for, the ticks so far, and the last beat whose row the shell has.
    property real _t: 0
    property real _now: 0
    property int _seq: 0
    property int _have: 0
    property var _gone: ({})

    readonly property int cores: 16
    // [pid, ppid, comm, cmd, user, uid, kernel, base cpu, mem MiB, threads, gpu %, gpu MiB, net KiB/s, disk KiB/s]
    readonly property var _procs: [
        [1, 0, "systemd", "/sbin/init", "root", 0, false, 0.1, 14, 1, null, null, 0, 0],
        [2, 0, "kthreadd", "", "root", 0, true, 0, 0, 1, null, null, 0, 0],
        [180, 2, "kworker/u64:1", "", "root", 0, true, 0.2, 0, 1, null, null, 0, 0],
        [412, 1, "systemd-journal", "/usr/lib/systemd/systemd-journald", "root", 0, false, 0.1, 48, 1, null, null, 0, 40],
        [640, 1, "NetworkManager", "/usr/bin/NetworkManager --no-daemon", "root", 0, false, 0.2, 22, 4, null, null, 1, 0],
        [702, 1, "sshd", "sshd: /usr/bin/sshd -D [listener]", "root", 0, false, 0, 9, 1, null, null, 0, 0],
        [790, 1, "ltopd", "/usr/local/libexec/ltopd --allow-uid 1000", "root", 0, false, 0.2, 6, 1, null, null, 0, 0],
        [1010, 1, "systemd", "/usr/lib/systemd/systemd --user", "user", 1000, false, 0, 12, 1, null, null, 0, 0],
        [1100, 1010, "pipewire", "/usr/bin/pipewire", "user", 1000, false, 0.6, 24, 3, null, null, 0, 0],
        [1102, 1010, "wireplumber", "/usr/bin/wireplumber", "user", 1000, false, 0.1, 31, 5, null, null, 0, 0],
        [1200, 1010, "Hyprland", "/usr/bin/Hyprland", "user", 1000, false, 2.4, 210, 9, 3.1, 180, 0, 0],
        [1250, 1200, "quickshell", "quickshell -n -p ~/.config/quickshell/shell.qml", "user", 1000, false, 1.8, 420, 18, 1.2, 96, 0, 1],
        [1300, 1200, "kitty", "kitty", "user", 1000, false, 0.6, 140, 12, 0.4, 40, 0, 0],
        [1310, 1300, "zsh", "-zsh", "user", 1000, false, 0, 8, 1, null, null, 0, 0],
        [1320, 1310, "nvim", "nvim src/collect.rs", "user", 1000, false, 0.3, 96, 6, null, null, 0, 2],
        [1330, 1320, "rust-analyzer", "/usr/bin/rust-analyzer", "user", 1000, false, 4.0, 1380, 24, null, null, 0, 60],
        [1340, 1300, "zsh", "-zsh", "user", 1000, false, 0, 8, 1, null, null, 0, 0],
        [1350, 1340, "cargo", "cargo build --release", "user", 1000, false, 1.0, 120, 4, null, null, 0, 300],
        [1351, 1350, "rustc", "rustc --crate-name ltopd --edition=2021 src/lib.rs", "user", 1000, false, 38, 880, 17, null, null, 0, 900],
        [1400, 1200, "firefox", "/usr/lib/firefox/firefox", "user", 1000, false, 3.2, 640, 98, 2.2, 260, 420, 30],
        [1410, 1400, "Isolated Web Co", "/usr/lib/firefox/firefox -contentproc -isForBrowser 1 tab", "user", 1000, false, 5.8, 520, 31, null, 60, 0, 0],
        [1411, 1400, "Isolated Web Co", "/usr/lib/firefox/firefox -contentproc -isForBrowser 2 tab", "user", 1000, false, 1.1, 310, 28, null, 22, 0, 0],
        [1412, 1400, "RDD Process", "/usr/lib/firefox/firefox -contentproc rdd", "user", 1000, false, 2.0, 90, 8, 6.5, 120, 0, 0],
        [1420, 1400, "Socket Process", "/usr/lib/firefox/firefox -contentproc socket", "user", 1000, false, 0.4, 48, 6, null, null, 2100, 0],
        [1500, 1200, "code", "/usr/lib/code/code", "user", 1000, false, 1.6, 380, 40, 0.8, 110, 3, 4],
        [1510, 1500, "code", "/usr/lib/code/code --type=utility", "user", 1000, false, 0.9, 240, 20, null, null, 0, 0],
        [1600, 1200, "steam", "steam -silent", "user", 1000, false, 0.8, 520, 64, null, null, 60, 20],
        [1610, 1600, "game.x86_64", "./game.x86_64 -fullscreen", "user", 1000, false, 22, 2400, 36, 64, 3900, 80, 120],
        [1700, 1010, "syncthing", "/usr/bin/syncthing serve --no-browser", "user", 1000, false, 0.4, 88, 14, null, null, 160, 220]
    ]
    readonly property var _windowsByPid: ({
            1300: { cls: "kitty", title: "nvim src/collect.rs", address: "0x1" },
            1400: { cls: "firefox", title: "btop source — Mozilla Firefox", address: "0x2" },
            1500: { cls: "code", title: "collect.rs — ltop — Visual Studio Code", address: "0x3" },
            1610: { cls: "steam_app_1", title: "The Game", address: "0x4" }
        })
    property var _windows: ({})

    function _n(x) {
        return Math.sin(mk._now * 0.37 + x * 1.7) * 0.5 + Math.sin(mk._now * 0.11 + x * 0.6) * 0.5;
    }
    function _hello() {
        return {
            t: "hello", v: mk.first ? 1 : 2, beatMs: mk.beatMs, historyBeats: mk.historyBeats, historyCap: mk.historyBeats, cpuName: "Mock 16-core", cores: mk.cores,
            memTotal: 32 * 1073741824, host: "mock", clkTck: 100, netPerProcess: true, kernel: "7.3.8-mock"
        };
    }
    function _gameOn() {
        return mk.dgpuAwake;
    }
    // The machine at beat `t`.
    function _world(t) {
        mk._now = t;
        const L = mk.load;
        const cores = [];
        for (let i = 0; i < mk.cores; i++)
            cores.push(Math.max(0.3, Math.min(100, Math.round((L * 70 + mk._n(i) * 30 * L + (i % 5 === 0 ? 12 : 0)) * 10) / 10)));
        const total = Math.round(cores.reduce((a, b) => a + b, 0) / cores.length * 10) / 10;
        const memTotal = 32 * 1073741824;
        const used = Math.round(memTotal * (0.42 + 0.04 * mk._n(40)));
        const down = Math.max(0, Math.round(2.4e6 * (0.6 + mk._n(50))));
        const up = Math.max(0, Math.round(3.1e5 * (0.6 + mk._n(51))));
        const igpu = Math.max(1, Math.round((18 + 14 * mk._n(60)) * 10) / 10);
        const dgpu = mk._gameOn() ? {
            id: "card0", pci: "0000:01:00.0", vendor: "nvidia", driver: "nvidia", name: "Mock RTX", separate: true,
            display: false, state: "read", runtime: "active", users: ["game.x86_64"],
            util: Math.round(62 + 20 * mk._n(70)), vramUsed: 3.9 * 1073741824, vramTotal: 8 * 1073741824, tempC: 71,
            watts: 74, wattsMax: 115, clockMHz: 1830, memClockMHz: 7000, pstate: "P0",
            enc: 0, dec: Math.round(12 + 6 * mk._n(71)), memUtil: Math.round(38 + 12 * mk._n(72))
        } : {
            id: "card0", pci: "0000:01:00.0", vendor: "nvidia", driver: "nvidia", name: "Mock RTX", separate: true,
            display: false, state: "asleep", runtime: "suspended", users: []
        };
        const gpus = [{
                id: "card1", pci: "0000:00:02.0", vendor: "intel", driver: "i915", name: "Mock Arc", separate: false,
                display: true, state: "read", runtime: "active", users: ["Hyprland", "quickshell", "firefox"],
                util: igpu, vramUsed: null, gttUsed: 1.2 * 1073741824, clockMHz: Math.round(900 + 600 * mk._n(61)),
                watts: Math.round((3 + 2 * mk._n(62)) * 10) / 10, engines: { render: igpu, video: 4, copy: 0 }
            }, dgpu];
        const temps = [{ id: "coretemp/Package id 0", chip: "coretemp", label: "Package id 0", c: Math.round(52 + 18 * L + 6 * mk._n(80)), crit: 100, nvme: false }];
        for (let i = 0; i < 8; i++)
            temps.push({ id: "coretemp/Core " + i * 4, chip: "coretemp", label: "Core " + i * 4, c: Math.round(48 + 18 * L + 7 * mk._n(81 + i)), crit: 100, nvme: false });
        temps.push({ id: "nvme/Composite", chip: "nvme", label: "Composite", c: 38, crit: 84, nvme: true });
        temps.push({ id: "acpitz/temp1", chip: "acpitz", label: "temp1", c: 46, crit: 105, nvme: false });
        temps.push({ id: "iwlwifi_1/temp1", chip: "iwlwifi_1", label: "temp1", c: 41, crit: 95, nvme: false });
        const sensors = {
            temps: temps, fans: [{ id: "asus/cpu_fan", rpm: Math.round(2400 + 900 * L) }], cpu: { c: temps[0].c, crit: 100, id: temps[0].id },
            battery: { percent: 74, watts: 12.4, seconds: 13200, status: "discharging" }
        };
        const mem = {
            total: memTotal, used: used, available: memTotal - used, cached: Math.round(memTotal * 0.21), free: Math.round(memTotal * 0.18),
            swapTotal: 8 * 1073741824, swapUsed: 0.4 * 1073741824, swapFree: 7.6 * 1073741824,
            disks: [
                { mount: "/", name: "root", fstype: "btrfs", dev: "nvme0n1p2", total: 950e9, used: 612e9, free: 338e9, read: Math.round(2e5 * (1 + mk._n(90))), write: Math.round(9e5 * (1 + mk._n(91))), busy: 3 },
                { mount: "/boot", name: "boot", fstype: "vfat", dev: "nvme0n1p1", total: 1073741824, used: 2.4e8, free: 8.3e8, read: 0, write: 0, busy: 0 }
            ],
            devices: [{ dev: "nvme0n1", model: "Mock NVMe 1TB", size: 1e12, read: Math.round(2e5 * (1 + mk._n(90))), write: Math.round(9e5 * (1 + mk._n(91))), busy: 3 }]
        };
        const net = {
            ifaces: [
                { name: "wlan0", kind: "wifi", connected: true, down: down, up: up, downTotal: 7.1e9 + t * 1.44e6, upTotal: 9.3e8 + t * 1.86e5, downTop: 9.8e6, upTop: 1.2e6, ipv4: "192.0.2.24" },
                { name: "eth0", kind: "wired", connected: false, down: 0, up: 0, downTotal: 0, upTotal: 0, downTop: 0, upTop: 0, ipv4: null },
                { name: "docker0", kind: "virtual", connected: false, down: 0, up: 0, downTotal: 0, upTotal: 0, downTop: 0, upTop: 0, ipv4: "198.51.100.1" }
            ], auto: "wlan0"
        };
        const npus = [{ id: "accel0", driver: "intel_vpu", vendor: "0x8086", device: "0x7d1d", state: "awake", util: Math.max(0, Math.round(8 + 8 * mk._n(95))), freqMHz: 700 }];
        const cpu = {
            total: total, cores: cores, freqMHz: Math.round(3400 + 1200 * L),
            load: [Math.round(L * 600) / 100, Math.round(L * 520) / 100, Math.round(L * 480) / 100], uptime: 86400 + t, watts: Math.round((9 + 30 * L) * 10) / 10
        };
        return { cpu: cpu, mem: mem, net: net, gpus: gpus, npus: npus, sensors: sensors, power: { totalW: mk.totalW, source: mk.totalW === null ? null : mk.powerSource } };
    }
    // A tick as many beats after the last one.
    function _tick(beats) {
        const was = Math.floor(mk._t);
        mk._t += beats;
        const now = Math.floor(mk._t);
        const w = mk._world(mk._t);
        const past = mk.first ? { h: mk._row(w) } : { past: { n: now - mk._have, series: mk._series(mk._have, now) } };
        mk._have = now;
        const procs = mk._watch.procs ? mk._procRows() : null;
        if (!mk.first && !mk._watch.sensors) {
            delete w.sensors.temps;
            delete w.sensors.fans;
        }
        return Object.assign({ t: "tick", seq: ++mk._seq, wall: Date.now(), whole: now > was }, w, { procs: procs }, past);
    }
    function _procRows() {
        const fresh = [];
        const rows = [];
        const seen = {};
        // (a column nobody shows is not read)
        const has = c => mk.first || !mk._watch.cols || mk._watch.cols.indexOf(c) >= 0;
        for (let i = 0; i < mk._procs.length; i++) {
            const p = mk._procs[i];
            if (mk._gone[p[0]])
                continue;
            if (p[2] === "game.x86_64" && !mk._gameOn())
                continue;
            seen[p[0]] = true;
            if (mk._sent[p[0]] === undefined) {
                mk._sent[p[0]] = "";
                fresh.push([p[0], p[2], p[3], p[4], p[5], 3600 + p[0], p[6]]);
            }
            const cpu = Math.max(0, Math.round(p[7] * (1 + 0.6 * mk._n(p[0])) * 10) / 10);
            const gpu = p[10] === null ? null : p[2] === "game.x86_64" || p[0] < 1600 ? Math.max(0, Math.round(p[10] * (1 + 0.4 * mk._n(p[0] + 3)) * 10) / 10) : p[10];
            const net = has("net") ? p[12] * 1024 : null;
            const io = has("io") ? p[13] * 1024 : null;
            const part = (v, k) => v === null ? null : v * k;
            const row = [p[0], p[1], cpu > 5 ? "R" : "S", cpu, p[8] * 1048576, p[9], 0, part(io, 0.3), part(io, 0.7),
                has("gpu") && !p[6] && (p[0] >= 1200 && p[0] < 1300 || p[0] >= 1400 && p[0] < 1600 || p[0] === 1610) ? gpu : null,
                has("gpu") && p[11] !== null ? p[11] * 1048576 : null, part(net, 0.9), part(net, 0.1), Math.round(p[0] + (cpu > 0 ? mk._t * p[7] : 0))];
            const said = JSON.stringify(row);
            if (mk.first || said !== mk._sent[p[0]])
                rows.push(row);
            mk._sent[p[0]] = said;
        }
        const gone = [];
        for (const k in mk._sent)
            if (!seen[k]) {
                gone.push(Number(k));
                delete mk._sent[k];
            }
        const w = {};
        for (const k in mk._windowsByPid)
            if (seen[k])
                w[k] = mk._windowsByPid[k];
        mk._windows = w;
        return { new: fresh, gone: gone, rows: rows };
    }
    // A beat's row of the history, as the daemon writes one.
    function _row(t) {
        const total = t.cpu.total;
        const s = { "cpu.total": total, "cpu.freq": t.cpu.freqMHz, "cpu.watts": t.cpu.watts, "cpu.temp": t.sensors.cpu.c, "cpu.user": Math.round(total * 0.7),
                    "cpu.system": Math.round(total * 0.22), "cpu.nice": 0, "cpu.idle": Math.round(100 - total), "cpu.iowait": 0.4, "cpu.irq": 0.2, "cpu.softirq": 0.3, "cpu.steal": 0 };
        t.cpu.cores.forEach((v, i) => s["cpu.core." + i] = v);
        for (const k of ["used", "available", "cached", "free"])
            s["mem." + k] = t.mem[k] * 100 / t.mem.total;
        s["mem.swap"] = t.mem.swapUsed * 100 / t.mem.swapTotal;
        t.mem.devices.forEach(d => {
            s["dev." + d.dev + ".read"] = d.read;
            s["dev." + d.dev + ".write"] = d.write;
        });
        t.mem.disks.forEach(d => {
            s["disk." + d.mount + ".read"] = d.read;
            s["disk." + d.mount + ".write"] = d.write;
        });
        t.net.ifaces.forEach(i => {
            s["net." + i.name + ".down"] = i.down;
            s["net." + i.name + ".up"] = i.up;
        });
        t.gpus.forEach(g => {
            if (g.util !== undefined)
                s["gpu." + g.id + ".util"] = g.util;
            if (g.watts !== undefined)
                s["gpu." + g.id + ".watts"] = g.watts;
            if (g.tempC !== undefined)
                s["gpu." + g.id + ".temp"] = g.tempC;
            if (g.clockMHz !== undefined)
                s["gpu." + g.id + ".clock"] = g.clockMHz;
            if (g.vramUsed && g.vramTotal)
                s["gpu." + g.id + ".vram"] = g.vramUsed * 100 / g.vramTotal;
        });
        t.npus.forEach(n => s["npu." + n.id + ".util"] = n.util);
        return s;
    }
    // The rows of the beats after `from` up to `to`, by series: one figure for a series that stood still through them.
    function _series(from, to) {
        const series = {};
        for (let i = 0; i < to - from; i++) {
            const s = mk._row(mk._world(from + 1 + i));
            for (const k in s)
                (series[k] = series[k] || new Array(i).fill(null)).push(s[k]);
        }
        for (const k in series)
            if (series[k].every(v => v === series[k][0]))
                series[k] = series[k][0];
        mk._now = mk._t;
        return series;
    }

    // What came in one go is answered with one tick, if it asks for any.
    function hear(lines) {
        const asked = lines.filter(o => mk._handle(o) === true).length > 0;
        if (asked && !mk.first && !mk.frozen)
            Qt.callLater(() => mk.line(JSON.stringify(mk._tick(0))));
    }
    // True: a tick is wanted now.
    function _handle(o) {
        switch (o.cmd) {
        case "rate": {
            const faster = o.ms > 0 && (mk.rate === 0 || o.ms < mk.rate);
            mk.rate = Number(o.ms) || 0;
            return faster;
        }
        case "tick":
            return true;
        case "open":
            mk.open = !!o.on;
            break;
        case "gpuWatch":
            mk.gpuWatch = { busyPct: Number(o.busyPct), windowS: Number(o.windowS), resumeS: Number(o.resumeS) };
            break;
        case "watch": {
            const seen = !mk._watch.procs !== !o.procs || (o.cols || []).length > (mk._watch.cols || []).length || (o.sensors && !mk._watch.sensors);
            if (o.procs && !mk._watch.procs)
                mk._sent = {};
            mk._watch = o;
            return seen && (o.procs || o.sensors);
        }
        case "history":
            mk._emit({ t: "history", len: mk.historyLen, series: mk._series(Math.floor(mk._t) - mk.historyLen, Math.floor(mk._t)) });
            break;
        case "detail": {
            const p = mk._procs.find(x => x[0] === o.pid);
            mk._emit(p ? {
                t: "detail", pid: o.pid, comm: p[2], state: "S", status: "Sleeping", elapsed: 3600 + o.pid, rss: p[8] * 1048576,
                pss: p[8] * 900000, swap: 0, readTotal: 1.2e8, writeTotal: 3.4e7, exe: p[3].split(" ")[0], cwd: "/home/user",
                ctxVoluntary: 18210, ctxInvoluntary: 410, oomScore: 666, cgroup: "/user.slice/user-1000.slice/session-2.scope"
            } : { t: "detail", pid: o.pid, gone: true });
            break;
        }
        case "signal": {
            const p = mk._procs.find(x => x[0] === o.pid);
            const base = { t: "signal", id: o.id, pid: o.pid, sig: o.sig };
            if (!p || mk._gone[o.pid])
                mk._emit(Object.assign(base, { ok: false, why: "the process is gone" }));
            else if (o.pid <= 2 || p[6])
                mk._emit(Object.assign(base, { ok: false, why: o.pid <= 2 ? "the system's own process" : "a kernel thread" }));
            else if (p[5] !== 1000 && o.password === undefined)
                mk._emit(Object.assign(base, { ok: false, needs: "password", owner: p[4] }));
            else if (p[5] !== 1000 && o.password !== "right")
                mk._emit(Object.assign(base, { ok: false, needs: "password", why: "wrong password", owner: p[4] }));
            else {
                if (o.sig === 9 || o.sig === 15 || o.sig === 2 || o.sig === 1 || o.sig === 3)
                    mk._gone[o.pid] = true;
                mk._emit(Object.assign(base, { ok: true }));
            }
            break;
        }
        }
    }
    function beat(): void {   // one beat now (a probe's: no waiting on the clock)
        mk.line(JSON.stringify(mk._tick(1)));
    }
    function _emit(o) {
        Qt.callLater(() => mk.line(JSON.stringify(o)));
    }
    property Timer _beat: Timer {
        interval: Math.max(1, mk._every)
        repeat: true
        running: mk.running && !mk.frozen && mk._every > 0
        onTriggered: mk.line(JSON.stringify(mk._tick(mk._every / mk.beatMs)))
    }
    onRunningChanged: if (mk.running) {
        mk._t = mk.historyLen;
        mk._have = 0;
        mk._watch = {};
        mk._emit(mk._hello());
    }
}

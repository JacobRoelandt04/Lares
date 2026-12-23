.pragma library

// =============================================================================
// mockups/ltop_style/FakeData.js -- the fixed fake numbers of the two ltop STYLE mockups
// (ltop_style_dense.qml, ltop_style_skeuo.qml). Low-effort stills for choosing a look:
// no collector, no clock; every series is a seeded function, so a grab repeats to the pixel.
// =============================================================================

// A small seeded generator (mulberry32), so the "random" history is the same every run.
function rng(seed) {
    let a = seed >>> 0;
    return function () {
        a = (a + 0x6D2B79F5) >>> 0;
        let t = a;
        t = Math.imul(t ^ (t >>> 15), t | 1);
        t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

// n samples 0..1: a slow wander with bursts, the shape a CPU or a network history has.
function series(seed, n, base, burst) {
    const r = rng(seed);
    const out = [];
    let v = base;
    for (let i = 0; i < n; i++) {
        v += (r() - 0.5) * 0.12;
        v += (base - v) * 0.08;
        let s = v;
        if (r() < burst)
            s += 0.25 + r() * 0.45;
        out.push(Math.max(0.02, Math.min(1, s)));
    }
    return out;
}

var cpuName = "AMD Ryzen 7 7840U";
var cpuGhz = "3.1 GHz";
var cpuTotal = series(11, 120, 0.22, 0.06);
var cpuPct = 27;
var cpuTemp = 58;
var load = "1.84  2.10  1.97";
var uptime = "up 3d 04:12";
var battery = { pct: 87, watts: "7.2 W", charging: false, eta: "5:41" };

// 16 logical cores: a usage each, a temperature for the physical ones.
var cores = (function () {
    const r = rng(5);
    const out = [];
    for (let i = 0; i < 16; i++)
        out.push({ id: i, pct: Math.round(Math.pow(r(), 2.2) * 100), temp: 48 + Math.round(r() * 16) });
    out[3].pct = 94;
    out[7].pct = 71;
    return out;
})();

var mem = { total: "30.7 GiB", used: 0.52, available: 0.48, cached: 0.31, free: 0.19, swap: 0.04,
            usedS: "16.0 GiB", availableS: "14.7 GiB", cachedS: "9.5 GiB", freeS: "5.8 GiB", swapS: "0.3 / 8.0 GiB" };

var disks = [
    { name: "root", mount: "/", used: 0.64, usedS: "602 GiB", totalS: "937 GiB", read: "1.2 MiB/s", write: "84 KiB/s" },
    { name: "home", mount: "/home", used: 0.71, usedS: "667 GiB", totalS: "937 GiB", read: "0 B/s", write: "2.1 MiB/s" },
    { name: "swap", mount: "zram0", used: 0.04, usedS: "0.3 GiB", totalS: "8 GiB", read: "0 B/s", write: "0 B/s" }
];

var net = { iface: "wlan0", down: series(23, 120, 0.12, 0.08), up: series(29, 120, 0.05, 0.04),
            downS: "3.42 MiB/s", upS: "184 KiB/s", downTop: "12.0 MiB/s", upTop: "2.0 MiB/s",
            downTotal: "18.4 GiB", upTotal: "1.27 GiB" };

var gpu = { name: "Radeon 780M", pct: 14, memUsed: 0.18, memS: "1.4 / 7.6 GiB", temp: null, watts: "3.1 W",
            hist: series(41, 120, 0.12, 0.05),
            dgpu: "GeForce RTX 3050 Laptop · asleep (not woken)" };
var npu = { pct: 6, hist: series(47, 120, 0.04, 0.03) };

var sensors = [
    { name: "Package", v: 58, max: 100, unit: "°C" },
    { name: "NVMe", v: 41, max: 85, unit: "°C" },
    { name: "Battery", v: 31, max: 60, unit: "°C" },
    { name: "PL1", v: 18, max: 45, unit: "W" }
];

// The process table. An app's icon is a coloured square with its letter in these stills.
var procs = [
    { pid: 48211, prog: "zen-bin", app: "Zen", hue: "#4480F4", cmd: "/opt/zen-browser-bin/zen-bin -contentproc", thr: 42, user: "user", mem: "1.21G", cpu: 18.4, gpu: 6, vram: "212M", netd: "2.9M", netu: "96K", rd: "0", wr: "1.1M" },
    { pid: 1734, prog: "Hyprland", app: "Hyprland", hue: "#00BEC4", cmd: "Hyprland", thr: 19, user: "user", mem: "412M", cpu: 9.7, gpu: null, vram: "88M", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 2210, prog: "quickshell", app: "Lares", hue: "#C838C6", cmd: "quickshell -n -p ~/.local/state/lares/shell/current/shell.qml", thr: 31, user: "user", mem: "688M", cpu: 6.2, gpu: null, vram: "141M", netd: "0", netu: "0", rd: "0", wr: "12K" },
    { pid: 51022, prog: "code", app: "VS Code", hue: "#1E66F5", cmd: "/usr/lib/electron/electron --type=renderer", thr: 24, user: "user", mem: "934M", cpu: 4.9, gpu: 2, vram: "64M", netd: "4K", netu: "1K", rd: "220K", wr: "48K" },
    { pid: 3388, prog: "kitty", app: "kitty", hue: "#FE640B", cmd: "kitty --hold fastfetch", thr: 8, user: "user", mem: "141M", cpu: 1.8, gpu: null, vram: "22M", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 812, prog: "pipewire", app: "", hue: "#40A02B", cmd: "/usr/bin/pipewire", thr: 3, user: "user", mem: "38M", cpu: 1.2, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 1, prog: "systemd", app: "", hue: "#8A8A8C", cmd: "/sbin/init", thr: 1, user: "root", mem: "14M", cpu: 0.4, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 61540, prog: "yay", app: "", hue: "#F0AA0B", cmd: "yay -Syu", thr: 12, user: "user", mem: "102M", cpu: 0.9, gpu: null, vram: "", netd: "1.4M", netu: "8K", rd: "0", wr: "3.0M" },
    { pid: 948, prog: "NetworkManager", app: "", hue: "#8A8A8C", cmd: "/usr/bin/NetworkManager --no-daemon", thr: 4, user: "root", mem: "21M", cpu: 0.2, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 4410, prog: "mpd", app: "mpd", hue: "#EA76CB", cmd: "/usr/bin/mpd --no-daemon", thr: 6, user: "user", mem: "44M", cpu: 0.3, gpu: null, vram: "", netd: "0", netu: "0", rd: "320K", wr: "0" },
    { pid: 5120, prog: "ollama", app: "", hue: "#5D5D5F", cmd: "/usr/bin/ollama serve", thr: 18, user: "ollama", mem: "2.40G", cpu: 0.1, gpu: 0, vram: "1.1G", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 7701, prog: "screentimed", app: "", hue: "#8A8A8C", cmd: "screentimed run", thr: 2, user: "user", mem: "9M", cpu: 0.1, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "4K" },
    { pid: 690, prog: "systemd-journal", app: "", hue: "#8A8A8C", cmd: "/usr/lib/systemd/systemd-journald", thr: 1, user: "root", mem: "33M", cpu: 0.1, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "16K" },
    { pid: 3390, prog: "fastfetch", app: "kitty", hue: "#FE640B", cmd: "fastfetch", thr: 1, user: "user", mem: "6M", cpu: 0.0, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 1022, prog: "wireplumber", app: "", hue: "#40A02B", cmd: "/usr/bin/wireplumber", thr: 6, user: "user", mem: "29M", cpu: 0.0, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" },
    { pid: 1188, prog: "hypridle", app: "", hue: "#8A8A8C", cmd: "hypridle", thr: 2, user: "user", mem: "7M", cpu: 0.0, gpu: null, vram: "", netd: "0", netu: "0", rd: "0", wr: "0" }
];
// Each process's small cpu graph (btop's proc_cpu_graphs).
function procHist(i) { return series(100 + i, 24, Math.min(0.9, procs[i].cpu / 25 + 0.03), 0.1); }

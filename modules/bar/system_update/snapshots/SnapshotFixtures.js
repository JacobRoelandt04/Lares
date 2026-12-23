.pragma library

// Rows for the mock service and the mockup: records as `lares-snapshot-root list` prints them (docs/contracts/snapshots.md section 5),
// real package names; both `restic` (8-hex ids, byte sizes) and `btrfs` (snapper numbers, important marks, no per-row byte sizes).
var GB = 1000 * 1000 * 1000
var NOW = 1795000000   // overridden by records(now) / btrfsRecords(now)

function _ch(name, from, to) { return { name: name, from: from, to: to } }
var _LIB = ["glib2", "gtk4", "cairo", "pango", "harfbuzz", "freetype2", "fontconfig", "libpng", "libjpeg-turbo", "libtiff", "libwebp",
    "ffmpeg", "x265", "x264", "libvpx", "svt-av1", "dav1d", "vulkan-icd-loader", "vulkan-intel", "libdrm", "wayland-protocols",
    "xorg-xwayland", "qt6-svg", "qt6-wayland", "qt6-shadertools", "qt6-multimedia", "qt6-5compat", "python-numpy", "python-pillow",
    "python-setuptools", "git", "curl", "openssh", "gnupg", "zstd", "xz", "lz4", "sqlite", "nss", "ca-certificates-mozilla"]
function _many(n, seed) {
    var out = []
    for (var i = 0; i < n; i++) {
        var name = _LIB[(i + seed) % _LIB.length] + (i >= _LIB.length ? "-" + (Math.floor(i / _LIB.length) + 1) : "")
        out.push(_ch(name, "1." + (i % 9) + "." + (i % 5), "1." + (i % 9) + "." + ((i % 5) + 1) + "-1"))
    }
    return out
}

function records(now) {
    var t = Math.floor(now / 1000), H = 3600, D = 86400
    var crit1 = [_ch("linux", "7.3.4.arch1-1", "7.3.5.arch1-1"), _ch("mesa", "26.2.1-1", "26.2.2-1"), _ch("nvidia-open", "615.35.01-1", "615.40.02-1"),
                 _ch("glibc", "2.43-2", "2.43-3")]
    return [
        { version: 1, id: "6a493314" + "0".repeat(56), short: "6a493314", time: t - 20 * H, reason: "update", run: null, count: 112,
          critical: ["linux", "mesa", "nvidia-open", "glibc"], targets: [], changed: crit1.concat(_many(108, 0)), state: "done", keep: false,
          note: "", added: 2.4 * GB, files: 41000, bytes: 11 * GB, seconds: 61 },
        { version: 1, id: "b01c7e22" + "0".repeat(56), short: "b01c7e22", time: t - 4 * D - 3 * H, reason: "update", run: null, count: 179,
          critical: ["linux", "systemd", "pacman"], changed: [_ch("linux", "7.3.3.arch1-1", "7.3.4.arch1-1"), _ch("systemd", "259.1-1", "259.2-1"),
          _ch("pacman", "7.1.0-1", "7.1.1-1")].concat(_many(176, 7)), state: "done", keep: true, note: "", added: 1.1 * GB, files: 38000, bytes: 11 * GB, seconds: 40 },
        { version: 1, id: "c3d4e5f6" + "0".repeat(56), short: "c3d4e5f6", time: t - 6 * D, reason: "manual", critical: [], changed: [], state: "done",
          keep: false, note: "", count: 0, added: 0.6 * GB, files: 38000, bytes: 11 * GB, seconds: 33 },
        { version: 1, id: "d7e8f9a0" + "0".repeat(56), short: "d7e8f9a0", time: t - 9 * D, reason: "update", critical: ["python", "openssl"],
          changed: [_ch("python", "3.14.0-1", "3.14.1-1"), _ch("openssl", "3.6.0-1", "3.6.1-1")].concat(_many(51, 3)), count: 53, state: "done", keep: false,
          note: "", added: 3.9 * GB, files: 39000, bytes: 11 * GB, seconds: 70 },
        { version: 1, id: "e1f2a3b4" + "0".repeat(56), short: "e1f2a3b4", time: t - 12 * D, reason: "undo", critical: ["mesa"],
          changed: [_ch("mesa", "26.2.2-1", "26.2.1-1")], count: 1, state: "done", keep: false, note: "d7e8f9a0", undoneTime: t - 12 * D - 5 * H, added: 0.8 * GB,
          files: 38000, bytes: 11 * GB, seconds: 30 },
        { version: 1, id: "f5a6b7c8" + "0".repeat(56), short: "f5a6b7c8", time: t - 17 * D, reason: "update", critical: [], changed: _many(61, 11), count: 61,
          state: "done", keep: false, note: "", added: 2.2 * GB, files: 37000, bytes: 11 * GB, seconds: 52 },
        { version: 1, id: "0a1b2c3d" + "0".repeat(56), short: "0a1b2c3d", time: t - 24 * D, reason: "rescue", critical: [], changed: [], count: 0,
          state: "done", keep: false, note: "", added: 0.7 * GB, files: 36000, bytes: 11 * GB, seconds: 28 },
        { version: 1, id: "1d2e3f40" + "0".repeat(56), short: "1d2e3f40", time: t - 31 * D, reason: "update", critical: ["hyprland", "quickshell-git"],
          changed: [_ch("hyprland", "0.57.1-1", "0.57.2-1"), _ch("quickshell-git", "0.3.1.r12-1", "0.3.2.r4-1")].concat(_many(70, 5)), count: 72, state: "done",
          keep: false, note: "", added: 12 * GB, files: 36000, bytes: 11 * GB, seconds: 524 }
    ]
}

function btrfsRecords(now) {
    var t = Math.floor(now / 1000), H = 3600, D = 86400
    var crit1 = [_ch("linux", "7.3.6.arch1-1", "7.3.7.arch1-1"), _ch("systemd-ukify", "262.1-1", "262.2-1"),
                 _ch("mesa", "26.2.1-1", "26.2.2-1"), _ch("nvidia-open", "615.35.01-1", "615.40.02-1")]
    return [
        { version: 1, id: "148", short: "148", time: t - 5 * H, reason: "update", run: "4810:91820", count: 84,
          critical: ["linux", "systemd-ukify", "mesa", "nvidia-open"], important: true,
          changed: crit1.concat(_many(80, 0)), state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: 149 },
        { version: 1, id: "145", short: "145", time: t - 2 * D - 4 * H, reason: "update", run: "3102:70112", count: 14,
          critical: ["hyprland", "quickshell-git", "qt6-declarative"], important: true,
          changed: [_ch("hyprland", "0.57.1-1", "0.57.2-1"), _ch("quickshell-git", "0.3.1.r12-1", "0.3.2.r4-1"),
                    _ch("qt6-declarative", "6.12.0-1", "6.12.1-1")].concat(_many(11, 4)),
          state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: 146 },
        { version: 1, id: "142", short: "142", time: t - 4 * D - 2 * H, reason: "update", run: "2210:50011", count: 3,
          critical: [], important: false,
          changed: [_ch("ripgrep", "14.1.0-1", "14.1.1-1"), _ch("fd", "10.2.0-1", "10.3.0-1"), _ch("bat", "0.25.0-1", "0.25.1-1")],
          state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: 143 },
        { version: 1, id: "139", short: "139", time: t - 6 * D, reason: "manual", run: null, count: 0,
          critical: [], important: false, changed: [], state: "done", keep: true, note: "", added: 0, addedPacked: 0, post: null },
        { version: 1, id: "136", short: "136", time: t - 8 * D - 6 * H, reason: "rollback", run: null, count: 0,
          critical: [], important: false, changed: [], state: "done", keep: false, note: "131", undoneTime: t - 11 * D,
          added: 0, addedPacked: 0, post: null },
        { version: 1, id: "131", short: "131", time: t - 11 * D, reason: "update", run: "1804:33100", count: 129,
          critical: ["linux", "btrfs-progs", "sbctl", "cryptsetup"], important: true,
          changed: [_ch("linux", "7.3.5.arch1-1", "7.3.6.arch1-1"), _ch("btrfs-progs", "7.2-1", "7.3-1"),
                    _ch("sbctl", "0.17-1", "0.18-2"), _ch("cryptsetup", "2.8.0-1", "2.8.1-1")].concat(_many(125, 9)),
          state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: 132 },
        { version: 1, id: "128", short: "128", time: t - 15 * D, reason: "update", run: "1409:19900", count: 1,
          critical: [], important: false, changed: [_ch("htop", "3.3.0-1", null)],
          state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: 129 }
    ]
}

function btrfsSnapperInfo() {
    return { version: "0.13.2", config: "root", otherCount: 20, timelineCount: 20 }
}

function btrfsExcludedSubvolumes() {
    return ["@home", "@var_log", "@pkg", "@ollama", "@swap"]
}

function plan(short, rec) {
    if (rec && !(rec.changed && rec.changed.length)) return { ok: true, short: short, files: [], missing: [], newSince: [], removedSince: [] }
    return { ok: true, short: short, files: [ { name: "linux", now: "7.3.5.arch1-1", to: "7.3.4.arch1-1", source: "pacman", path: "/var/cache/pacman/pkg/linux" },
        { name: "mesa", now: "26.2.2-1", to: "26.2.1-1", source: "pacman", path: "/var/cache/pacman/pkg/mesa" } ],
        missing: [ { name: "nvidia-open", now: "615.40.02-1", to: "615.35.01-1" } ], newSince: [], removedSince: [] }
}

function btrfsPlan(short, rec, rollbackPending) {
    var ch = (rec && rec.changed) ? rec.changed : []
    var back = [], newSince = [], removedSince = []
    for (var i = 0; i < ch.length; i++) {
        var c = ch[i]
        if (c.from && c.to) back.push({ name: c.name, now: c.to, to: c.from })
        else if (!c.from && c.to) newSince.push(c.name)
        else if (c.from && !c.to) removedSince.push({ name: c.name, to: c.from })
    }
    if (short === "148" && newSince.length === 0) newSince = ["ripgrep-all", "tokei"]
    if (short === "145" && newSince.length === 0) newSince = ["ripgrep-all"]
    var kernelCross = false, qs = []
    for (var j = 0; j < back.length; j++) {
        var nm = back[j].name
        if (nm === "linux" || nm === "linux-lts") kernelCross = true
        if (nm.indexOf("quickshell") === 0 || nm.indexOf("qt6-") === 0) qs.push(nm)
    }
    // Older snapshots behind a newer kernel update also cross the kernel
    if (short === "145" || short === "142" || short === "139" || short === "136" || short === "131" || short === "128")
        kernelCross = short !== "142"
    if (short === "131" || short === "128")
        qs = ["quickshell-git", "qt6-declarative"]
    var blocked = rollbackPending ? ["a rollback is already pending; restart or cancel it first"] : []
    return {
        ok: blocked.length === 0,
        backend: "btrfs",
        short: String(short),
        time: rec ? rec.time : Math.floor(Date.now() / 1000),
        title: rec && rec.reason === "manual" ? "Manual" : ("Snapshot #" + short),
        packagesBack: back,
        newSince: newSince,
        removedSince: removedSince,
        kernelCross: kernelCross,
        espCopy: true,
        quickshell: qs,
        blockedBy: blocked
    }
}

function btrfsFiles(short) {
    if (short === "139" || short === "136") {
        return {
            ok: true, backend: "btrfs", short: String(short), scope: "now", toShort: "now",
            etc: [{ path: "/etc/pacman.conf", status: "modified", diffable: true }],
            etcTotal: 1, packages: []
        }
    }
    return {
        ok: true, backend: "btrfs", short: String(short), scope: "update", toShort: String((Number(short) || 148) + 1),
        etc: [
            { path: "/etc/mkinitcpio.conf", status: "modified", diffable: true },
            { path: "/etc/pacman.d/mirrorlist.pacnew", status: "added", diffable: true },
            { path: "/etc/shadow", status: "modified", diffable: false }
        ],
        etcTotal: 3,
        packages: []
    }
}

function btrfsEtcDiff(short, etcPath) {
    if (etcPath === "/etc/pacman.conf") {
        return "--- a/etc/pacman.conf (#" + short + ")\n+++ b/etc/pacman.conf (now)\n@@ -34,3 +34,4 @@\n Color\n-ParallelDownloads = 5\n+ParallelDownloads = 10"
    }
    return "--- a" + etcPath + " (#" + short + ")\n+++ b" + etcPath + " (#" + ((Number(short) || 148) + 1) + ")\n@@ -52,3 +52,3 @@\n-MODULES=(btrfs)\n+MODULES=(btrfs nvidia nvidia_modeset nvidia_uvm nvidia_drm)"
}

function homeStatus(now) {
    var t = Math.floor((now || Date.now()) / 1000)
    return {
        ok: true, available: true, reason: "", user: "user", subvolume: "/home",
        count: 24, newest: "58", newestTime: t - 1800, oldest: "35", oldestTime: t - 7 * 86400
    }
}

function homeEntries(relPath, now) {
    var t = Math.floor((now || Date.now()) / 1000), H = 3600
    var rel = String(relPath || "")
    if (rel === "") {
        return {
            ok: true, relPath: "", total: 5, truncated: false,
            entries: [
                { name: ".config", relPath: ".config", kind: "dir", existsNow: true, size: 0, mtime: t - 2 * H, lastSnap: "58", lastSnapTime: t - 1800 },
                { name: "Documents", relPath: "Documents", kind: "dir", existsNow: true, size: 0, mtime: t - H, lastSnap: "58", lastSnapTime: t - 1800 },
                { name: "Projects", relPath: "Projects", kind: "dir", existsNow: true, size: 0, mtime: t - 5 * H, lastSnap: "58", lastSnapTime: t - 1800 },
                { name: "Scripts", relPath: "Scripts", kind: "dir", existsNow: true, size: 0, mtime: t - 18 * H, lastSnap: "58", lastSnapTime: t - 1800 },
                { name: ".bashrc", relPath: ".bashrc", kind: "file", existsNow: true, size: 3840, mtime: t - 24 * H, lastSnap: "58", lastSnapTime: t - 1800 }
            ]
        }
    }
    if (rel === "Documents") {
        return {
            ok: true, relPath: "Documents", total: 3, truncated: false,
            entries: [
                { name: "Archive", relPath: "Documents/Archive", kind: "dir", existsNow: true, size: 0, mtime: t - 48 * H, lastSnap: "58", lastSnapTime: t - 1800 },
                { name: "budget-2026.csv", relPath: "Documents/budget-2026.csv", kind: "file", existsNow: false, size: 18420, mtime: t - 4 * H, lastSnap: "56", lastSnapTime: t - 3 * H },
                { name: "thesis.tex", relPath: "Documents/thesis.tex", kind: "file", existsNow: true, size: 64210, mtime: t - 900, lastSnap: "58", lastSnapTime: t - 1800 }
            ]
        }
    }
    return {
        ok: true, relPath: rel, total: 1, truncated: false,
        entries: [
            { name: "notes.md", relPath: rel + "/notes.md", kind: "file", existsNow: true, size: 2480, mtime: t - 3 * H, lastSnap: "58", lastSnapTime: t - 1800 }
        ]
    }
}

function homeVersions(relPath, now) {
    var t = Math.floor((now || Date.now()) / 1000), H = 3600, D = 86400
    var deleted = String(relPath || "").indexOf("budget-2026.csv") >= 0
    if (deleted) {
        return {
            ok: true, relPath: String(relPath), existsNow: false, liveKind: "", liveSize: 0, liveMtime: 0,
            versions: [
                { snap: "58", firstSnap: "57", time: t - 1800, firstTime: t - 2 * H, kind: "deleted", size: 0, mtime: 0, entryCount: 0, matchesLive: true, description: "timeline" },
                { snap: "56", firstSnap: "51", time: t - 3 * H, firstTime: t - D, kind: "file", size: 18420, mtime: t - 4 * H, entryCount: 0, matchesLive: false, description: "timeline" },
                { snap: "50", firstSnap: "44", time: t - D - 2 * H, firstTime: t - 3 * D, kind: "file", size: 16100, mtime: t - D - 3 * H, entryCount: 0, matchesLive: false, description: "timeline" }
            ]
        }
    }
    return {
        ok: true, relPath: String(relPath), existsNow: true, liveKind: "file", liveSize: 64210, liveMtime: t - 900,
        versions: [
            { snap: "58", firstSnap: "55", time: t - 1800, firstTime: t - 4 * H, kind: "file", size: 61880, mtime: t - 4 * H, entryCount: 0, matchesLive: false, description: "timeline" },
            { snap: "54", firstSnap: "48", time: t - 5 * H, firstTime: t - 2 * D, kind: "file", size: 58340, mtime: t - 2 * D, entryCount: 0, matchesLive: false, description: "timeline" },
            { snap: "47", firstSnap: "39", time: t - 2 * D - 3 * H, firstTime: t - 5 * D, kind: "file", size: 51200, mtime: t - 5 * D, entryCount: 0, matchesLive: false, description: "timeline" }
        ]
    }
}

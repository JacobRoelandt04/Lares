.pragma library

// =============================================================================
// LtopModel.js -- ltop's pure rules: figures, sort, filter, tree and app grouping, the presets and the keymap. Where
// things go on screen (the boxes, the columns, the labels) is LtopLayout.js. No QML, no I/O: LtopService feeds it, the popup draws what it returns,
// and the probe (tools/dev/ltop_model_cases.js) holds it to its cases in node.
//
// The keymap is btop 1.4.8's (src/btop_input.cpp), with the user's two rules: Escape is the only key that closes, and
// NO letter ever closes (q does nothing): a popup that took a letter while you typed would eat it.
// =============================================================================

// ---- figures ---------------------------------------------------------------------------------------------------------

const UNITS = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"];

// btop's floating_humanizer, shortened: 3 significant figures, binary units.
function bytes(n) {
    if (n === null || n === undefined || isNaN(n))
        return "—";
    let v = Number(n);
    let u = 0;
    while (Math.abs(v) >= 1024 && u < UNITS.length - 1) {
        v /= 1024;
        u++;
    }
    const s = u === 0 ? String(Math.round(v)) : v >= 100 ? v.toFixed(0) : v >= 10 ? v.toFixed(1) : v.toFixed(2);
    return s + " " + UNITS[u];
}

// The table's short form: "0", "512", "12K", "1.2M", "3.4G" (binary), so a column holds it in 4-5 characters.
function short(n) {
    if (n === null || n === undefined || isNaN(n))
        return "—";
    let v = Math.abs(Number(n));
    if (v < 1)
        return "0";
    const u = ["", "K", "M", "G", "T", "P"];
    let i = 0;
    while (v >= 1024 && i < u.length - 1) {
        v /= 1024;
        i++;
    }
    return (i === 0 || v >= 10 ? Math.round(v).toString() : v.toFixed(1)) + u[i];
}

function rate(n) {
    return n === null || n === undefined ? "—" : bytes(n) + "/s";
}

// btop's net rate in bits (decimal units, as a link speed is said): "24.1 Mbps".
function bits(n) {
    if (n === null || n === undefined || isNaN(n))
        return "—";
    let v = Number(n) * 8;
    const u = ["bps", "Kbps", "Mbps", "Gbps", "Tbps"];
    let i = 0;
    while (v >= 1000 && i < u.length - 1) {
        v /= 1000;
        i++;
    }
    return (i === 0 || v >= 100 ? Math.round(v).toString() : v >= 10 ? v.toFixed(1) : v.toFixed(2)) + " " + u[i];
}

function pct(v) {
    if (v === null || v === undefined || isNaN(v))
        return "—";
    return (v < 10 ? Number(v).toFixed(1) : Math.round(v).toString()) + "%";
}

// "4d 03:12", "03:12:09", "12:09"
function duration(sec) {
    if (sec === null || sec === undefined || isNaN(sec))
        return "—";
    let s = Math.max(0, Math.floor(sec));
    const d = Math.floor(s / 86400);
    s -= d * 86400;
    const h = Math.floor(s / 3600);
    s -= h * 3600;
    const m = Math.floor(s / 60);
    s -= m * 60;
    const p2 = x => (x < 10 ? "0" : "") + x;
    if (d > 0)
        return d + "d " + p2(h) + ":" + p2(m);
    if (h > 0)
        return p2(h) + ":" + p2(m) + ":" + p2(s);
    return p2(m) + ":" + p2(s);
}

// btop's process cpu figure: 1.2, 12.3, 123, 1.2k (no %: the header says Cpu%).
function cpuFig(v) {
    if (v === null || v === undefined || isNaN(v))
        return "—";
    if (v >= 10000)
        return (v / 1000).toFixed(1) + "k";
    return v >= 100 ? Math.round(v).toString() : v.toFixed(1);
}

// btop's sec_to_dhms for the uptime: "3d 02:12" past a day, else "02:12:09"; seconds go when it is long.
function uptime(sec) {
    if (sec === null || sec === undefined || isNaN(sec))
        return "";
    const d = Math.floor(sec / 86400);
    const h = Math.floor(sec % 86400 / 3600);
    const m = Math.floor(sec % 3600 / 60);
    const s = Math.floor(sec % 60);
    const p2 = x => (x < 10 ? "0" : "") + x;
    return d > 0 ? d + "d " + p2(h) + ":" + p2(m) : p2(h) + ":" + p2(m) + ":" + p2(s);
}

// "1000ms", "2.0s", "10s": btop's interval figure.
function interval(ms) {
    return ms < 2000 ? ms + "ms" : (ms % 1000 === 0 ? String(ms / 1000) : (ms / 1000).toFixed(1)) + "s";
}

function mhz(v) {
    if (v === null || v === undefined)
        return "—";
    return v >= 1000 ? (v / 1000).toFixed(v >= 10000 ? 1 : 2) + " GHz" : Math.round(v) + " MHz";
}

// ---- the process table -----------------------------------------------------------------------------------------------

// A process as the table reads it: the daemon's static facts plus the latest row (docs/contracts/ltop.md, "procs").
//   { pid, ppid, comm, cmd, user, uid, start, kernel, state, cpu, mem, threads, nice, rd, wr, gpu, gmem, down, up, cpuT }
function fromRow(stat, row) {
    return {
        pid: row[0], ppid: row[1], state: row[2], cpu: row[3], mem: row[4], threads: row[5], nice: row[6],
        rd: row[7], wr: row[8], gpu: row[9], gmem: row[10], down: row[11], up: row[12], cpuT: row[13],
        comm: stat ? stat.comm : "", cmd: stat ? stat.cmd : "", user: stat ? stat.user : "",
        uid: stat ? stat.uid : null, start: stat ? stat.start : 0, kernel: stat ? stat.kernel : false
    };
}

// btop's sort keys plus ltop's, in the order Left / Right walk them.
const SORTS = ["pid", "name", "command", "threads", "user", "memory", "cpu direct", "cpu lazy", "gpu", "gpu memory", "network", "disk"];

function _sortValue(p, key) {
    switch (key) {
    case "pid": return p.pid;
    case "name": return (p.comm || "").toLowerCase();
    case "command": return (p.cmd || p.comm || "").toLowerCase();
    case "threads": return p.threads || 0;
    case "user": return (p.user || "").toLowerCase();
    case "memory": return p.mem || 0;
    case "cpu direct": return p.cpu || 0;
    case "cpu lazy": return p.lazy !== undefined ? p.lazy : p.cpu || 0;
    case "gpu": return p.gpu === null || p.gpu === undefined ? -1 : p.gpu;
    case "gpu memory": return p.gmem === null || p.gmem === undefined ? -1 : p.gmem;
    case "network": return (p.down || 0) + (p.up || 0);
    case "disk": return (p.rd || 0) + (p.wr || 0);
    }
    return 0;
}

// Text sorts A..Z and numbers high..low by default (btop); `reversed` flips either. Ties by pid, so the order is stable.
function sortList(list, key, reversed) {
    const text = key === "name" || key === "command" || key === "user";
    const dir = (text ? 1 : -1) * (reversed ? -1 : 1);
    return list.slice().sort((a, b) => {
        const va = _sortValue(a, key);
        const vb = _sortValue(b, key);
        if (va < vb)
            return -dir;
        if (va > vb)
            return dir;
        return a.pid - b.pid;
    });
}

// btop's filter: a case-insensitive substring of the pid, the name, the command or the user; several words separated
// by spaces must all match; a leading "!" takes the rest as a regular expression (an invalid one matches nothing).
function filterList(list, text) {
    const t = String(text || "").trim();
    if (t === "")
        return list;
    if (t[0] === "!") {
        let re = null;
        try {
            re = new RegExp(t.slice(1), "i");
        } catch (e) {
            return [];
        }
        return list.filter(p => re.test(String(p.pid)) || re.test(p.comm || "") || re.test(p.cmd || "") || re.test(p.user || ""));
    }
    const words = t.toLowerCase().split(/[ \t]+/);
    return list.filter(p => {
        const hay = (p.pid + " " + (p.comm || "") + " " + (p.cmd || "") + " " + (p.user || "")).toLowerCase();
        return words.every(w => hay.indexOf(w) >= 0);
    });
}

// btop's tree: every process under its parent, siblings in the sort order; a collapsed process hides its subtree and
// shows the subtree's sums (cpu, mem, gpu, net, disk) beside its own. `matched` (a filter): a process that does not
// match is still shown when a descendant does (as btop keeps the path). Returns rows with `depth`, `guides`, `kids`
// (count of direct children) and `collapsed`. `guides` is btop's prefix as geometry, one code per level above the row:
// 0 nothing, 1 a line running through (│), 2 a tee (├─), 3 an elbow (└─); the table draws them as lines a whole row
// tall, so they join (round 1 drew the glyphs, and the line height left gaps).
function treeList(all, key, reversed, collapsed, matched) {
    const byPid = {};
    for (let i = 0; i < all.length; i++)
        byPid[all[i].pid] = all[i];
    const kids = {};
    const roots = [];
    for (let i = 0; i < all.length; i++) {
        const p = all[i];
        if (p.ppid && byPid[p.ppid] && p.ppid !== p.pid)
            (kids[p.ppid] = kids[p.ppid] || []).push(p);
        else
            roots.push(p);
    }
    const keep = {};
    if (matched) {
        for (let i = 0; i < matched.length; i++) {
            let q = matched[i];
            while (q && !keep[q.pid]) {
                keep[q.pid] = true;
                q = byPid[q.ppid];
            }
        }
    }
    const out = [];
    const sums = p => {
        const s = { cpu: p.cpu || 0, mem: p.mem || 0, gpu: p.gpu || 0, gmem: p.gmem || 0, down: p.down || 0, up: p.up || 0, rd: p.rd || 0, wr: p.wr || 0 };
        const k = kids[p.pid] || [];
        for (let i = 0; i < k.length; i++) {
            const c = sums(k[i]);
            for (const f in s)
                s[f] += c[f];
        }
        return s;
    };
    const walk = (list, depth, lead) => {
        const sorted = sortList(list, key, reversed).filter(p => !matched || keep[p.pid]);
        for (let i = 0; i < sorted.length; i++) {
            const p = sorted[i];
            const last = i === sorted.length - 1;
            const k = kids[p.pid] || [];
            const isCollapsed = !!collapsed[p.pid] && k.length > 0;
            const row = Object.assign({}, p, {
                depth: depth, guides: depth === 0 ? [] : lead.concat([last ? 3 : 2]), kids: k.length, collapsed: isCollapsed
            });
            if (isCollapsed)
                row.sum = sums(p);
            out.push(row);
            if (!isCollapsed && k.length > 0)
                walk(k, depth + 1, depth === 0 ? [] : lead.concat([last ? 0 : 1]));
        }
    };
    walk(roots, 0, []);
    return out;
}

// ltop's app mode: one row per app, its processes under it (expandable, like a tree node). An app is the window class of
// the nearest ancestor (or the process itself) that has a window; a process with no windowed ancestor is grouped by its
// own name. `windows` maps pid -> { cls, title, address }. Rows: { app: true, key, cls, title, name, count, pids, cpu,
// mem, gpu, gmem, down, up, rd, wr, expanded } followed, when expanded, by the members (as process rows, depth 1).
function appList(all, windows, key, reversed, expanded) {
    const byPid = {};
    for (let i = 0; i < all.length; i++)
        byPid[all[i].pid] = all[i];
    const groups = {};
    const order = [];
    for (let i = 0; i < all.length; i++) {
        const p = all[i];
        let q = p;
        let w = null;
        for (let hops = 0; q && hops < 64; hops++) {
            if (windows[q.pid]) {
                w = windows[q.pid];
                break;
            }
            q = byPid[q.ppid];
        }
        const k = w ? "win:" + (w.cls || "?").toLowerCase() : "proc:" + (p.comm || "?");
        let g = groups[k];
        if (!g) {
            g = groups[k] = {
                app: true, key: k, cls: w ? w.cls : "", title: w ? w.title : "", address: w ? w.address : "",
                name: w ? (w.cls || p.comm) : p.comm, comm: w ? (w.cls || p.comm) : p.comm, pid: w ? q.pid : p.pid,
                count: 0, members: [], cpu: 0, mem: 0, gpu: null, gmem: null, down: null, up: null, rd: null, wr: null,
                threads: 0, user: p.user, cmd: ""
            };
            order.push(g);
        }
        g.count++;
        g.members.push(p);
        g.cpu += p.cpu || 0;
        g.mem += p.mem || 0;
        g.threads += p.threads || 0;
        const add = (f) => {
            if (p[f] !== null && p[f] !== undefined)
                g[f] = (g[f] || 0) + p[f];
        };
        add("gpu");
        add("gmem");
        add("down");
        add("up");
        add("rd");
        add("wr");
    }
    const sorted = sortList(order, key, reversed);
    const out = [];
    for (let i = 0; i < sorted.length; i++) {
        const g = sorted[i];
        g.expanded = !!expanded[g.key];
        g.cmd = g.title || (g.count > 1 ? g.count + " processes" : (g.members[0].cmd || ""));
        out.push(g);
        if (g.expanded) {
            const m = sortList(g.members, key, reversed);
            for (let j = 0; j < m.length; j++)
                out.push(Object.assign({}, m[j], { depth: 1, guides: [j === m.length - 1 ? 3 : 2], member: g.key }));
        }
    }
    return out;
}

// ---- boxes, presets and the layout ------------------------------------------------------------------------------------

// The boxes and the number keys that toggle them. btop: 1 cpu, 2 mem, 3 net, 4 proc, 5-0 one GPU each. ltop: 5 is the
// GPU box (every card in it), 6 sensors, 7 the disks (btop's disk panel, its own box: `i` shows each disk's I/O), 8 the NPU.
const BOXES = ["cpu", "mem", "net", "disks", "proc", "gpu", "sensors", "npu"];
const BOX_KEYS = { "1": "cpu", "2": "mem", "3": "net", "4": "proc", "5": "gpu", "6": "disks", "7": "sensors", "8": "npu" };

// btop's default presets, in ltop's words (config/ltop.jsonc `presets` replaces them; preset 0 is "what you toggled").
const PRESETS = [
    ["cpu", "mem", "net", "disks", "proc", "gpu"],
    ["cpu", "proc"],
    ["cpu", "mem", "net", "disks", "gpu"],
    ["cpu", "gpu", "sensors", "disks", "npu"]
];

function toggleBox(shown, name) {
    const i = shown.indexOf(name);
    if (i >= 0)
        return shown.length > 1 ? shown.slice(0, i).concat(shown.slice(i + 1)) : shown;
    return BOXES.filter(b => b === name || shown.indexOf(b) >= 0);
}

// ---- keys ---------------------------------------------------------------------------------------------------------------

// What a key does, btop's map (src/btop_input.cpp) in ltop's words. `key` is Qt's key code, `text` the typed text,
// `ctx` { filtering, tree, procShown, dialog, detail }. Returns an action name or "" (not ours: nothing happens). There is
// no "quit": Escape closes through the engine (handleEscape answers false), and no letter closes.
const QtKey = {
    Escape: 0x01000000, Tab: 0x01000001, Backspace: 0x01000003, Return: 0x01000004, Enter: 0x01000005, Delete: 0x01000007,
    Home: 0x01000010, End: 0x01000011, Left: 0x01000012, Up: 0x01000013, Right: 0x01000014, Down: 0x01000015,
    PageUp: 0x01000016, PageDown: 0x01000017, F1: 0x01000030, F2: 0x01000031, Space: 0x20
};

function keyAction(key, text, ctx) {
    const c = ctx || {};
    if (c.dialog) {
        if (key === QtKey.Escape)
            return "dialog-cancel";
        if (key === QtKey.Return || key === QtKey.Enter)
            return "dialog-accept";
        if (key === QtKey.Left || key === QtKey.Right || key === QtKey.Tab)
            return "dialog-toggle";
        if (key === QtKey.Up)
            return "dialog-up";
        if (key === QtKey.Down)
            return "dialog-down";
        if (text === "y" || text === "Y")
            return "dialog-accept";
        if (text === "n" || text === "N")
            return "dialog-cancel";
        return "dialog-eat";
    }
    // The options (o / F2, a secondary popup): the arrows pick a row, Space / Enter switches it.
    if (c.options) {
        if (key === QtKey.Up)
            return "opt-up";
        if (key === QtKey.Down)
            return "opt-down";
        if (key === QtKey.Return || key === QtKey.Enter || text === " ")
            return "opt-toggle";
        if (key === QtKey.Escape)
            return "escape";
        if (key === QtKey.F2 || text === "o")
            return "options";
    }
    if (c.filtering) {
        if (key === QtKey.Escape)
            return "filter-cancel";
        if (key === QtKey.Return || key === QtKey.Enter || key === QtKey.Down)
            return "filter-accept";
        if (key === QtKey.Backspace)
            return "filter-backspace";
        if (key === QtKey.Delete)
            return "filter-clear";
        if (text && text.length === 1 && text >= " ")
            return "filter-type";
        return "filter-eat";
    }
    switch (key) {
    case QtKey.Escape: return "escape";
    case QtKey.Left: return "sort-prev";
    case QtKey.Right: return "sort-next";
    case QtKey.Up: return "select-up";
    case QtKey.Down: return "select-down";
    case QtKey.PageUp: return "select-pageup";
    case QtKey.PageDown: return "select-pagedown";
    case QtKey.Home: return "select-home";
    case QtKey.End: return "select-end";
    case QtKey.Return:
    case QtKey.Enter: return "detail";
    case QtKey.Delete: return "filter-clear";
    case QtKey.F1: return "help";
    case QtKey.F2: return "options";        // btop's options menu: ltop's is the process table's columns
    }
    if (!text || text.length !== 1)
        return "";
    if (BOX_KEYS[text])
        return "box-" + BOX_KEYS[text];
    switch (text) {
    case "?":
    case "h": return "help";
    case "p": return "preset-next";
    case "P": return "preset-prev";
    case "f":
    case "/": return "filter";
    case "e": return "tree";
    case "E": return c.tree ? "collapse-all" : "";
    case "g": return "apps";               // ltop's: one row per app
    case "u": return "pause";
    case "F": return "follow";
    case "r": return "reverse";
    case "c": return "per-core";
    case "%": return "mem-bytes";
    // btop: in the tree with a process selected + and - open and close it; anywhere else they step the interval.
    case "+":
    case "=": return c.tree && c.selected ? "expand" : "rate-up";
    case "-": return c.tree && c.selected ? "collapse" : "rate-down";
    case "o": return "options";
    case " ": return c.tree ? "toggle" : "";
    case "C": return c.tree ? "toggle-children" : "";
    case "t": return "terminate";
    case "k": return "kill";
    case "s": return "signals";
    case "i": return "io-mode";
    case "d": return "disks";
    case "b": return "net-prev";
    case "n": return "net-next";
    case "y": return "net-sync";
    case "a": return "net-auto";
    case "z": return "net-zero";
    case "q": return "";                   // never closes (the user's rule)
    }
    return "";
}

// The signals offered by "s" (btop's list; ltopd refuses the rest).
const SIGNALS = [
    [1, "SIGHUP"], [2, "SIGINT"], [3, "SIGQUIT"], [9, "SIGKILL"], [10, "SIGUSR1"], [12, "SIGUSR2"], [15, "SIGTERM"],
    [18, "SIGCONT"], [19, "SIGSTOP"], [20, "SIGTSTP"]
];

function signalName(n) {
    for (let i = 0; i < SIGNALS.length; i++)
        if (SIGNALS[i][0] === n)
            return SIGNALS[i][1];
    return "signal " + n;
}

// A history series' last `n` values (oldest first) out of a ring { buf, head, len } (head: the next slot written).
// Missing figures are NaN in the ring and null here.
function seriesTail(ring, n) {
    if (!ring)
        return [];
    const len = Math.min(n, ring.len);
    const out = new Array(len);
    const cap = ring.buf.length;
    for (let i = 0; i < len; i++) {
        const v = ring.buf[(ring.head - len + i + cap) % cap];
        out[i] = isNaN(v) ? null : v;
    }
    return out;
}

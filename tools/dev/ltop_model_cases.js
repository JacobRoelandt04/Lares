#!/usr/bin/env node
// ltop_model_cases.js -- modules/ltop/data/LtopModel.js held to its rules in node: the keymap (no letter closes, q does
// nothing, Escape is ltop's own way out, letters inside the filter and a dialog are eaten), sort, filter, tree, app grouping,
// the box toggles. Where things go on screen is tools/dev/ltop_layout_cases.js's.
//
//   node tools/dev/ltop_model_cases.js            LTOP_MODEL RESULT PASS|FAIL
//   ARM=qcloses|filterleaks|treeorphan|plusexpands node tools/dev/ltop_model_cases.js    each must FAIL
"use strict";
const fs = require("fs");
const path = require("path");
let src = fs.readFileSync(path.join(__dirname, "../../modules/ltop/data/LtopModel.js"), "utf8").replace(/^\.pragma library\s*/, "");
const ARM = process.env.ARM || "";
if (ARM === "qcloses")
    src = src.replace('case "q": return "";', 'case "q": return "escape";');
if (ARM === "filterleaks")
    src = src.replace('return "filter-eat";', 'return "";');
if (ARM === "treeorphan")
    src = src.replace("if (p.ppid && byPid[p.ppid] && p.ppid !== p.pid)", "if (p.ppid && p.ppid !== p.pid)");
if (ARM === "plusexpands")    // round 1: + and - did nothing outside the tree (btop: they step the interval)
    src = src.replace('case "=": return c.tree && c.selected ? "expand" : "rate-up";', 'case "=": return c.tree ? "expand" : "";');
const M = new Function(src + "\nreturn { bytes, short, bits, rate, pct, duration, cpuFig, uptime, interval, fromRow, SORTS, sortList, filterList, treeList, appList, BOXES, BOX_KEYS, PRESETS, toggleBox, QtKey, keyAction, SIGNALS, signalName, seriesTail };")();

let fails = 0, n = 0;
function check(name, ok, info) {
    n++;
    if (!ok) {
        fails++;
        console.log("FAIL " + name + (info !== undefined ? "  " + JSON.stringify(info) : ""));
    }
}

// ---- keys ----
const K = M.QtKey;
const letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".split("");
for (const ch of letters) {
    const a = M.keyAction(0x41, ch, {});
    check("letter " + ch + " never closes", a !== "escape" && a !== "close", a);
}
check("q does nothing", M.keyAction(0x51, "q", {}) === "");
check("Escape is ltop's", M.keyAction(K.Escape, "", {}) === "escape");
check("Escape leaves the filter first", M.keyAction(K.Escape, "", { filtering: true }) === "filter-cancel");
check("Escape leaves a dialog first", M.keyAction(K.Escape, "", { dialog: true }) === "dialog-cancel");
for (const ch of letters) {
    check("filter eats " + ch, M.keyAction(0x41, ch, { filtering: true }) === "filter-type");
    const d = M.keyAction(0x41, ch, { dialog: true });
    check("dialog eats " + ch, d.indexOf("dialog-") === 0, d);
}
check("filter eats F1", M.keyAction(K.F1, "", { filtering: true }) === "filter-eat");
check("digits toggle boxes", M.keyAction(0x31, "1", {}) === "box-cpu" && M.keyAction(0x34, "4", {}) === "box-proc" && M.keyAction(0x38, "8", {}) === "box-npu");
check("btop's proc keys", M.keyAction(0, "e", {}) === "tree" && M.keyAction(0, "t", {}) === "terminate" && M.keyAction(0, "k", {}) === "kill"
      && M.keyAction(0, "f", {}) === "filter" && M.keyAction(0, "/", {}) === "filter" && M.keyAction(K.Return, "\r", {}) === "detail");
check("+ and - step the interval outside the tree", M.keyAction(0, "+", {}) === "rate-up" && M.keyAction(0, "-", {}) === "rate-down" && M.keyAction(0, "=", {}) === "rate-up");
check("+ and - open and close in the tree with a selection", M.keyAction(0, "+", { tree: true, selected: true }) === "expand" && M.keyAction(0, "-", { tree: true, selected: true }) === "collapse");
check("+ in the tree with nothing selected is the interval", M.keyAction(0, "+", { tree: true }) === "rate-up");
check("o and F2 are the options", M.keyAction(0, "o", {}) === "options" && M.keyAction(K.F2, "", {}) === "options");
check("the options take the arrows", M.keyAction(K.Down, "", { options: true }) === "opt-down" && M.keyAction(0x20, " ", { options: true }) === "opt-toggle" && M.keyAction(K.Escape, "", { options: true }) === "escape");
check("6 is the disks", M.keyAction(0x36, "6", {}) === "box-disks");
check("7 is the sensors", M.keyAction(0x37, "7", {}) === "box-sensors");

// ---- processes ----
const P = (pid, ppid, comm, cpu, mem, extra) => Object.assign({ pid, ppid, comm, cmd: "/usr/bin/" + comm, user: "user", cpu, mem, threads: 1, gpu: null, gmem: null, down: null, up: null, rd: null, wr: null }, extra || {});
const procs = [P(1, 0, "init", 0.1, 10), P(10, 1, "shell", 1, 50), P(11, 10, "editor", 5, 300), P(12, 11, "lsp", 20, 900),
               P(13, 10, "browser", 9, 700), P(14, 13, "tab", 30, 400), P(15, 13, "tab", 2, 200), P(99, 4242, "orphan", 0, 1)];
const byCpu = M.sortList(procs, "cpu lazy", false).map(p => p.pid);
check("sort cpu high first", byCpu[0] === 14 && byCpu[1] === 12, byCpu);
check("reverse flips", M.sortList(procs, "cpu lazy", true)[0].pid !== 14);
check("names A..Z", M.sortList(procs, "name", false)[0].comm === "browser");
check("filter words AND", M.filterList(procs, "tab user").length === 2 && M.filterList(procs, "tab nobody").length === 0);
check("filter pid", M.filterList(procs, "99").map(p => p.pid).join() === "99");
check("filter regex", M.filterList(procs, "!^ed").length === 1 && M.filterList(procs, "![").length === 0);

const tree = M.treeList(procs, "pid", false, {}, null);
check("tree keeps every process", tree.length === procs.length, tree.length);
check("tree orphan is a root", (tree.find(r => r.pid === 99) || {}).depth === 0);
check("tree depth", tree.find(r => r.pid === 12).depth === 3);
{
    // 10 is 1's only child (nothing runs past it), 11 and 13 are siblings: whichever comes first carries a line down.
    const first = tree.findIndex(r => r.pid === 11) < tree.findIndex(r => r.pid === 13) ? 11 : 13;
    const under = first === 11 ? 12 : 14;
    const g = tree.find(r => r.pid === under).guides;
    check("tree guides: a line runs past an open sibling", g.length === 3 && g[0] === 0 && g[1] === 1 && g[2] >= 2, g);
    check("tree guides: the last sibling's subtree has no line", tree.find(r => r.pid === (first === 11 ? 13 : 11)).guides.join() === "0,3");
}
check("tree guides: a root has none", tree.find(r => r.pid === 1).guides.length === 0);
const pos = pid => tree.findIndex(r => r.pid === pid);
check("tree children under parent", pos(11) > pos(10) && pos(12) === pos(11) + 1);
const coll = M.treeList(procs, "pid", false, { 13: true }, null);
check("collapsed hides subtree", !coll.find(r => r.pid === 14) && coll.find(r => r.pid === 13).collapsed);
check("collapsed sums", Math.abs(coll.find(r => r.pid === 13).sum.cpu - 41) < 1e-9, coll.find(r => r.pid === 13).sum);
const filtered = M.treeList(procs, "pid", false, {}, M.filterList(procs, "lsp"));
check("tree filter keeps the path", filtered.map(r => r.pid).join() === "1,10,11,12", filtered.map(r => r.pid));

const apps = M.appList(procs, { 13: { cls: "firefox", title: "t", address: "0x1" } }, "cpu lazy", false, {});
const ff = apps.find(a => a.key === "win:firefox");
check("app groups a window's children", ff && ff.count === 3 && Math.abs(ff.cpu - 41) < 1e-9, ff);
check("app ungrouped by name", apps.some(a => a.key === "proc:editor"));
const appsOpen = M.appList(procs, { 13: { cls: "firefox" } }, "cpu lazy", false, { "win:firefox": true });
check("app expands its members", appsOpen.filter(r => r.member === "win:firefox").length === 3);

// ---- boxes and layout ----
check("toggle off", M.toggleBox(["cpu", "proc"], "cpu").join() === "proc");
check("never the last box", M.toggleBox(["proc"], "proc").join() === "proc");
check("toggle on keeps the order", M.toggleBox(["proc"], "cpu").join() === "cpu,proc");
check("bytes", M.bytes(0) === "0 B" && M.bytes(1536) === "1.50 KiB" && M.bytes(null) === "—");
check("short", M.short(0) === "0" && M.short(1536) === "1.5K" && M.short(3 * 1048576) === "3.0M" && M.short(900) === "900");
check("cpu figure", M.cpuFig(3.21) === "3.2" && M.cpuFig(42.5) === "42.5" && M.cpuFig(250) === "250" && M.cpuFig(12345) === "12.3k");
check("bits", M.bits(3e6) === "24.0 Mbps" && M.bits(0) === "0 bps" && M.bits(125) === "1.00 Kbps", M.bits(3e6));
check("interval", M.interval(250) === "250ms" && M.interval(1000) === "1000ms" && M.interval(2000) === "2s" && M.interval(10000) === "10s");
check("duration", M.duration(59) === "00:59" && M.duration(3661) === "01:01:01" && M.duration(90061) === "1d 01:01");
const ring = { buf: [1, 2, 3, NaN], head: 0, len: 4 };
check("series tail", JSON.stringify(M.seriesTail(ring, 3)) === "[2,3,null]", M.seriesTail(ring, 3));

console.log("LTOP_MODEL RESULT " + (fails === 0 ? "PASS (" + n + " checks)" : "FAIL (" + fails + " of " + n + ")"));
process.exit(fails === 0 ? 0 : 1);

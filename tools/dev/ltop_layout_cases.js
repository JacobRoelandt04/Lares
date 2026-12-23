#!/usr/bin/env node
// ltop_layout_cases.js -- modules/ltop/data/LtopLayout.js swept over sizes, box sets and machines (the user's review of
// round 1, 2026-12-17: "no overlap, nothing half visible, no strange reorganising at any size; spare room to the list").
// Text is measured with Qt's own advances of the two faces (tools/dev/fixtures/ltop_font_advances.json, dumped from
// FontMetrics: Inter 11 tnum and Audiowide 11). For every size from the minimum up, every box set, every machine:
//   - every shown box is placed inside the content, no two boxes overlap
//   - every part of every box lies inside the box's content, no two parts overlap
//   - every part's template ("100%", "1023 MiB") fits its slot
//   - a box that does not grow has no idle line; the growing box of a column uses its room
//   - every border label kept by the fit lies on the border, none overlaps another, the box's title is always kept
//   - a graph is never cut: a series is asked by the graph's span (ARM pxseries: asked by pixels)
//
//   node tools/dev/ltop_layout_cases.js           LTOP_LAYOUT RESULT PASS|FAIL
//   ARM=nodrop|share|pxseries|nolabelfit|dotwidth node tools/dev/ltop_layout_cases.js    each must FAIL
"use strict";
const fs = require("fs");
const path = require("path");
const ARM = process.env.ARM || "";
let src = fs.readFileSync(path.join(__dirname, "../../modules/ltop/data/LtopLayout.js"), "utf8").replace(/^\.pragma library\s*/, "");
const arm = (from, to) => {
    if (src.indexOf(from) < 0) {
        console.log("LTOP_LAYOUT ARM " + ARM + ": anchor gone");
        process.exit(1);
    }
    src = src.replace(from, to);
};
if (ARM === "nodrop")         // the CPU line keeps its temperature whatever the width (btop drops it)
    arm("const tempShown = f.temp && inner >= lineMin;", "const tempShown = f.temp;");
if (ARM === "share")          // round 1's share: the cpu box 30 % of the height
    arm("            h = boxPlan(\"cpu\", _inner(W), 0, fa, m).natH + chromeH(\"cpu\");", "            h = Math.round(Math.max(150, Math.min(240, H * 0.30)));");
if (ARM === "pxseries")       // a series asked by the graph's width in pixels
    arm("function seriesSpan(span, symbol) {\n    if (symbol !== \"dots\" && symbol !== \"blocks\")\n        return span;", "function seriesSpan(span, symbol) {\n    if (symbol !== \"dots\" && symbol !== \"blocks\")\n        return Math.min(span, 300);");
if (ARM === "dotwidth")       // round 3's dots: the scale from the span over the graph's columns (a width change re-profiles)
    arm("function dotScale(span) {\n    const s = Math.max(1, span);", "function dotScale(span, cols) {\n    const s = Math.max(1, span) * DOT_COLS / (cols || DOT_COLS);");
if (ARM === "nolift")         // round 2's first draft: sub-boxes flush with the content top, their titles in the header
    arm("const LIFT = 8;", "const LIFT = 0;");
if (ARM === "nolabelfit")     // labels placed with no fit: every label kept
    arm("        if (low.l.alts && low.alt < low.l.alts.length - 1) {", "        if (true) { break; } if (low.l.alts && low.alt < low.l.alts.length - 1) {");
const L = new Function(src + "\nreturn { CH, SUB, NOTCH, fitLabels, labelKey, cpuPlan, gpuBand, gpuPlan, memPlan, disksPlan, netPlan, sensorsPlan, npuPlan, procPlan, PROC_COLS, PROC_DEFAULT_COLS, layout, minSize, boxPlan, boxLabels, chromeH, seriesSpan, dotScale, DOT_COLS, DOT_MAX_COLS };")();

const adv = JSON.parse(fs.readFileSync(path.join(__dirname, "fixtures/ltop_font_advances.json"), "utf8"));
const width = (table, s) => {
    let w = 0;
    for (const ch of String(s))
        w += table[ch] !== undefined ? table[ch] : table["W"];
    return w;
};
const m = { cw: adv.cw, lh: adv.lh, tw: s => width(adv.inter, s), twb: s => width(adv.interBold, s), tt: s => width(adv.title, s) };

let fails = 0, n = 0;
const seen = {};
function check(name, ok, info) {
    n++;
    if (!ok) {
        fails++;
        const k = name.replace(/[0-9]+/g, "#");
        seen[k] = (seen[k] || 0) + 1;
        if (seen[k] <= 3)
            console.log("FAIL " + name + (info !== undefined ? "  " + JSON.stringify(info) : ""));
    }
}
const apart = (a, b) => a.x + a.w <= b.x + 1e-6 || b.x + b.w <= a.x + 1e-6 || a.y + a.h <= b.y + 1e-6 || b.y + b.h <= a.y + 1e-6;

// ---- machines ----
const dgpuRead = { state: "read", temp: true, watts: true, pstate: true, enc: true, dec: true, vramTotal: true, vramUsed: true, memUtil: true };
const igpu = { state: "read", temp: false, watts: true, pstate: false, enc: false, dec: false, vramTotal: false, vramUsed: false, memUtil: false };
const asleep = { state: "asleep" };
const base = { temp: true, watts: true, gpuBrief: 0, swap: true, disks: ["root", "boot"], devices: ["nvme0n1"], io: false, sensors: 12, npus: 1,
               procCols: L.PROC_DEFAULT_COLS, tree: false, memBytes: true, procBanner: false };
const machines = [
    ["laptop", Object.assign({}, base, { cores: 16, gpus: [igpu, asleep] })],
    ["laptop-dgpu", Object.assign({}, base, { cores: 22, gpus: [igpu, dgpuRead] })],
    ["small", Object.assign({}, base, { cores: 4, temp: false, watts: false, gpus: [igpu], swap: false, disks: ["root"], sensors: 3, npus: 0 })],
    ["server", Object.assign({}, base, { cores: 64, gpus: [dgpuRead], disks: ["root", "home", "var", "srv", "data", "backup", "boot", "efi"], devices: ["sda", "sdb", "nvme0n1"], sensors: 30 })],
    ["iomode", Object.assign({}, base, { cores: 8, gpus: [], io: true, devices: ["nvme0n1", "sda"], procCols: L.PROC_DEFAULT_COLS.concat(["cmd"]), procBanner: true })]
];
const sets = [["cpu", "mem", "net", "proc", "gpu"], ["cpu", "proc"], ["cpu", "mem", "net", "gpu"], ["cpu", "gpu", "sensors", "disks", "npu"],
              ["proc"], ["cpu"], ["mem", "net", "disks", "sensors", "npu"], ["cpu", "mem", "net", "proc", "gpu", "disks", "sensors", "npu"]];

for (const [mname, fa0] of machines) {
    for (const shown of sets) {
        const fa = Object.assign({}, fa0, { gpus: shown.indexOf("gpu") >= 0 ? fa0.gpus : fa0.gpus, npus: fa0.npus });
        const mn = L.minSize(shown, fa, m);
        const tag0 = mname + " " + shown.join("+");
        check("minimum sane " + tag0, mn.w > 100 && mn.h > 40 && mn.w < 2400 && mn.h < 2400, mn);
        const sizes = [];
        for (let w = mn.w; w <= Math.max(mn.w, 1800); w += 37)
            for (let h = mn.h; h <= Math.max(mn.h, 1300); h += 53)
                sizes.push([w, h]);
        sizes.push([mn.w, mn.h], [856, 840], [1376, 676]);
        for (const [W, H] of sizes) {
            if (W < mn.w || H < mn.h)
                continue;
            const tag = tag0 + " " + W + "x" + H;
            const lay = L.layout(shown, W, H, fa, m);
            const names = Object.keys(lay.boxes);
            check("places every box " + tag, shown.every(b => lay.boxes[b]), names);
            for (const a of names) {
                const r = lay.boxes[a];
                check("box inside " + a + " " + tag, r.x >= 0 && r.y >= 0 && r.x + r.w <= W + 1e-6 && r.y + r.h <= H + 1e-6 && r.w > 0 && r.h > 0, r);
                for (const b of names)
                    if (a < b)
                        check("boxes apart " + a + "/" + b + " " + tag, apart(r, lay.boxes[b]), [r, lay.boxes[b]]);
                // the parts
                const p = lay.plans[a];
                const cw = r.w - 2 * L.CH.side;
                const ch = r.h - L.chromeH(a);
                const rects = p.rects || [];
                for (let i = 0; i < rects.length; i++) {
                    const q = rects[i];
                    check("part inside " + a + "." + q.id + " " + tag, q.x >= -1e-6 && q.y >= -1e-6 && q.x + q.w <= cw + 1e-6 && q.y + q.h <= ch + 1e-6 && q.w >= 0, [q, cw, ch]);
                    if (q.tpl !== undefined)
                        check("template fits " + a + "." + q.id + " " + tag, m.tw(q.tpl) <= q.w + 0.5, [q.tpl, m.tw(q.tpl), q.w]);
                    for (let j = i + 1; j < rects.length; j++)
                        check("parts apart " + a + "." + q.id + "/" + rects[j].id + " " + tag, apart(q, rects[j]), [q, rects[j]]);
                }
                if (p.graph)
                    check("graph worth drawing " + a + " " + tag, p.graph.w >= 60 || p.graph.w === 0, p.graph);
                // a sub-box's notched title stands half above it (and net's foot title half below): inside the content,
                // clear of the box's own labels
                const subs = p.sub ? [{ s: p.sub, y0: 0 }] : (p.bands || []).filter(bd => bd.sub).map(bd => ({ s: bd.sub, y0: bd.y }));
                for (const sb of subs) {
                    check("sub-box title clear " + a + " " + tag, sb.y0 + sb.s.y - L.NOTCH.h / 2 >= 0, sb);
                    if (a === "net")
                        check("sub-box foot clear " + a + " " + tag, sb.s.y + sb.s.h + L.NOTCH.h / 2 <= ch + 1e-6, [sb, ch]);
                }
                // idle room: a box that does not grow is its natural height; a growing one uses its room
                const used = p.h !== undefined ? p.h : ch;
                if (a !== "proc" && a !== "sensors" && !p.empty)
                    check("no idle line " + a + " " + tag, ch - used < m.lh, { content: ch, used: used });
                // labels
                const st = { title: true, interval: 1000, preset: 0, battery: true, clock: true, filter: "", mode: "flat", sort: "cpu lazy",
                             iface: "wlp0s20f3", auto: true, sync: false, ip: "192.0.2.24", count: "12/347", selected: true, gpus: fa.gpus.length, io: fa.io };
                const labels = L.boxLabels(a, st);
                for (const edge of ["top", "foot"]) {
                    if (!labels[edge])
                        continue;
                    const span = r.w - 2 * L.NOTCH.inset;
                    const fit = L.fitLabels(labels[edge], span, m);
                    if (edge === "top")
                        check("title kept " + a + " " + tag, fit.some(l => l.id === "title"), fit.map(l => l.id));
                    const xs = fit.map(l => {
                        const x = l.side === "r" ? span - l.xr - l.w : l.side === "c" ? Math.max(l.lo, Math.min(span - l.ro - l.w, Math.round((span - l.w) / 2))) : l.x;
                        return { id: l.id, x: x, y: 0, w: l.w, h: 1 };
                    });
                    for (let i = 0; i < xs.length; i++) {
                        check("label on the border " + a + "." + xs[i].id + " " + tag, xs[i].x >= -1e-6 && xs[i].x + xs[i].w <= span + 1e-6, [xs[i], span]);
                        for (let j = i + 1; j < xs.length; j++)
                            check("labels apart " + a + "." + xs[i].id + "/" + xs[j].id + " " + tag, apart(xs[i], xs[j]), [xs[i], xs[j]]);
                    }
                }
            }
            // the list takes the spare height
            if (lay.boxes.proc && lay.boxes.cpu)
                check("spare height is the list's " + tag, lay.boxes.cpu.h <= lay.plans.cpu.natH + L.chromeH("cpu") + 1e-6, lay.boxes.cpu);
        }
    }
}

// the graphs: asked by span, never by pixels
const s = L.seriesSpan(600, "smooth");
check("a graph asks for its whole span", s === 600, s);
// the dots: the scale is the span's alone, so one history is one profile at any width (the per-core graphs toggled), and
// the series holds what the widest graph shows at that scale
for (const sp of [30, 60, 96, 120, 150, 240, 600, 1800]) {
    const a = L.dotScale(sp, 150), b = L.dotScale(sp, 190);
    check("dots " + sp + ": the same scale at two widths", a.group === b.group && a.per === b.per, JSON.stringify([a, b]));
    check("dots " + sp + ": whole numbers", Number.isInteger(a.group) && Number.isInteger(a.per) && a.group >= 1 && a.per >= 1, JSON.stringify(a));
    const need = L.seriesSpan(sp, "dots");
    check("dots " + sp + ": the series fills the widest graph", need >= Math.ceil(L.DOT_MAX_COLS / a.per) * a.group && need >= sp, need);
}
check("dots: the default span is a sample a column", L.dotScale(120).group === 1 && L.dotScale(120).per === 1, JSON.stringify(L.dotScale(120)));

console.log("LTOP_LAYOUT RESULT " + (fails === 0 ? "PASS (" + n + " checks)" : "FAIL (" + fails + " of " + n + ")"));
process.exit(fails === 0 ? 0 : 1);

.pragma library

// =============================================================================
// LtopLayout.js -- where everything in ltop goes: btop 1.4.8's layout arithmetic (src/btop_draw.cpp: Draw::calcSizes and
// every Box::draw), ported from character cells to pixels. Pure: the popup hands it the metrics of its type and the facts
// of the machine (how many cores, which GPU fields, which mounts), it answers rectangles; the boxes draw what it answers
// and decide no geometry of their own. tools/dev/ltop_layout_cases.js sweeps it over sizes and machines and fails on any
// two parts that overlap, a part outside its box, a template that does not fit its slot, or a box with idle room.
//
// The rules that make ltop btop at any size (the user's review, 2026-12-17):
//   - every box is sized by what it holds (its NATURAL size), never by a share of the popup; the boxes that can use more
//     (the process list first, then the graphs) take what is left. No gap ever opens between parts.
//   - every line has a budget, and what does not fit drops by priority (btop's: Free before Used, Top before Total, the
//     temperature graph before the figure, a label before the box's title), so nothing overlaps and nothing is half shown.
//   - every slot is sized by a TEMPLATE ("100%", "1023 MiB"), never by today's text, so figures never jitter.
//
// Metrics `m`: { cw: a digit's advance, lh: the line height, tw(s): Inter 11 tnum width, tt(s): the box title face }.
// Every number is whole pixels.
// =============================================================================

const CH = { top: 18, bottom: 10, foot: 8, side: 10 };   // a box's chrome: notch half + pad above, pad below, a footed box's notch
const SUB = { top: 10, bottom: 6, foot: 10, side: 8 };   // a sub-box (btop's inner boxes): its notch, its pads
const NOTCH = { h: 16, pad: 6, gap: 4, inset: 14, slack: 1 };
const LIFT = 8;          // a sub-box's top under its box's content top: its own notched title stands half above it
const GAP = 10;          // a graph and its sub-box; two columns of figures
const BOX_GAP = 8;       // between two boxes
const SP = 4;            // between two parts of one line
const GRAPH_MIN = 80;    // the narrowest graph worth drawing
const VRAM_PAD = 4;      // the vram box's pad under its last line (inside its GPU's sub-box)
const VRAM_INK = 3;      // a carved box's edge: what a graph standing on its floor stays above

function _c(x) {
    return Math.ceil(x);
}
function _w(m, s) {
    return Math.ceil(m.tw(s));
}

function _share(extra, n, i) {
    return n <= 0 ? 0 : Math.floor(extra / n) + (i < extra % n ? 1 : 0);
}

// ---- border labels ---------------------------------------------------------------------------------------------------
// A label is a notch on a box's border: { id, side: "l"|"r"|"c", prio, parts, alts, on }. A part: { t, tpl (the width's
// template; t when absent), key (btop's highlighted key letter), act (a click), meter (a width: a small meter), title (the
// box title's face), elide (the narrowest the part may be cut to), align "l"|"r" }. fitLabels keeps the labels that fit
// between x0 and x1: elidable parts are cut first (in 8 px steps, so a resize does not re-cut every pixel), then the
// lowest priority label takes its next alternative, then it goes. Left labels are placed from x0 (`x`), right ones from x1
// (`xr`: the distance of the label's right end from x1), so a resize moves nothing but the right group, as a whole.
// `on`: the label is switched on. Its words are drawn BOLD (LtopLabels), and so is a key letter: a slot measured in the
// regular face was a few px short and the text was cut (round 3: the filter's last letters while typing).
function partWidth(p, m, on) {
    if (p.meter)
        return p.meter;
    const s = p.tpl !== undefined ? p.tpl : p.t;
    if (p.sup)
        return _c(m.tw(s) * 0.75) + 1;
    if (p.title)
        return _c(m.tt(s));
    return _c((on === true || p.key === true) && m.twb ? m.twb(s) : m.tw(s));
}

function fitLabels(list, span, m) {
    // a label whose every part is an empty live slot (no static words, no meter) has nothing to show: it is not placed
    const empty = l => l.parts.every(p => !p.meter && p.id !== undefined && (p.tpl !== undefined ? p.tpl : p.t) === "");
    const st = list.map(l => ({ l: l, alt: -1, cut: 0, live: !empty(l) }));
    const partsOf = s => s.alt < 0 ? s.l.parts : s.l.alts[s.alt];
    const widthOf = s => {
        let w = 0;
        const ps = partsOf(s);
        for (let i = 0; i < ps.length; i++)
            w += partWidth(ps[i], m, s.l.on);
        return Math.max(0, w - s.cut) + 2 * NOTCH.pad + NOTCH.slack;
    };
    const room = s => {
        const ps = partsOf(s);
        let r = 0;
        for (let i = 0; i < ps.length; i++)
            if (ps[i].elide !== undefined)
                r += Math.max(0, partWidth(ps[i], m, s.l.on) - ps[i].elide);
        return r - s.cut;
    };
    const tryPlace = () => {
        let l = 0;
        let r = 0;
        let c = 0;
        for (let i = 0; i < st.length; i++) {
            if (!st[i].live)
                continue;
            const w = widthOf(st[i]);
            if (st[i].l.side === "r")
                r += w + NOTCH.gap;
            else if (st[i].l.side === "c")
                c = Math.max(c, w);
            else
                l += w + NOTCH.gap;
        }
        const mid = c > 0 ? c + 2 * 8 : 0;
        return span - (l + r + mid);
    };
    for (let guard = 0; guard < 200; guard++) {
        const over = -tryPlace();
        if (over <= 0)
            break;
        // The lowest priority left gives way first: cut (when it can be cut), else its next form, else it goes. A
        // label's text is never cut while a lower one still stands (round 2: the interface's name was cut to "wla..."
        // beside sync / auto / zero).
        let low = null;
        for (let i = 0; i < st.length; i++)
            if (st[i].live && st[i].l.prio < 100 && (!low || st[i].l.prio < low.l.prio))
                low = st[i];
        if (!low)
            break;
        if (room(low) > 0) {
            low.cut += Math.min(room(low), Math.ceil(over / 8) * 8);
            continue;
        }
        if (low.l.alts && low.alt < low.l.alts.length - 1) {
            low.alt++;
            low.cut = 0;
        } else {
            low.live = false;
        }
    }
    // Place: left from 0, right from the right end, the centre between them (its limits: `lo` from the left, `ro` from
    // the right; the box centres it in the span and clamps it there).
    const out = [];
    let x = 0;
    let xr = 0;
    const rights = [];
    for (let i = 0; i < st.length; i++) {
        if (!st[i].live)
            continue;
        const w = widthOf(st[i]);
        const parts = partsOf(st[i]);
        let cut = st[i].cut;
        let px = NOTCH.pad;
        const placed = parts.map(p => {
            let pw = partWidth(p, m, st[i].l.on);
            if (p.elide !== undefined && cut > 0) {
                const c = Math.min(cut, pw - p.elide);
                pw -= c;
                cut -= c;
            }
            const o = Object.assign({}, p, { x: px, w: pw });
            px += pw;
            return o;
        });
        const o = { id: st[i].l.id, side: st[i].l.side || "l", prio: st[i].l.prio, on: st[i].l.on, alt: st[i].alt, w: w, parts: placed };
        if (o.side === "r")
            rights.push(o);
        else if (o.side === "l") {
            o.x = x;
            x += w + NOTCH.gap;
        }
        out.push(o);
    }
    for (let i = rights.length - 1; i >= 0; i--) {
        rights[i].xr = xr;
        xr += rights[i].w + NOTCH.gap;
    }
    for (let i = 0; i < out.length; i++)
        if (out[i].side === "c") {
            out[i].lo = x + 8;
            out[i].ro = xr + 8;
        }
    return out;
}

// What a fit keeps, as a key: the box re-reads its labels only when this changes (a resize moves the right group by
// arithmetic, and the label delegates stay).
function labelKey(fitted) {
    let k = "";
    for (let i = 0; i < fitted.length; i++) {
        const f = fitted[i];
        k += f.id + ":" + f.alt + ":" + f.w + ":" + (f.x !== undefined ? f.x : "") + ":" + (f.xr !== undefined ? f.xr : "") + "|";
    }
    return k;
}

// ---- the cpu box (btop: Cpu::draw, Draw::calcSizes "cpu") -------------------------------------------------------------
// The graph on the left (nothing in it but the uptime, faint, in its lower-left corner); the sub-box on the right: the
// CPU line (CPU [meter] 12% [temp graph] 45°C 19.5W), one line per core in columns (C0 [graph] 12%), the GPUs' brief
// lines when the gpu box is hidden, Load avg at the foot. Core columns: btop's three sizes (a core graph of 10 cells, 5
// cells, none), as many columns as keep the rows at 4..8 (or at the height given), never more than the width holds.
// f: { cores, temp, watts, gpuBrief, coreGraphs }
// `coreGraphs` (the sub-box's "graphs" label, round 3): false, the cores have no graphs; else they have graphs at ANY width
// the box can be (the graph on the left keeps only GRAPH_MIN when it must: round 2 kept a third of the width for it and the
// core graphs came late).
function cpuPlan(W, H, f, m) {
    const lh = m.lh;
    const cores = Math.max(1, f.cores | 0);
    const nameW = _w(m, "C" + (cores - 1));
    const pctW = _w(m, "100%");
    const graphs = f.coreGraphs !== false;
    const tiers = graphs ? [Math.round(10 * m.cw), Math.round(5 * m.cw)] : [0];
    const colGap = 12;
    const colW = gw => nameW + SP + (gw > 0 ? gw + SP : 0) + pctW;
    const coresW = (c, gw) => c * colW(gw) + (c - 1) * colGap;
    const labW = _w(m, "CPU");
    const tempGW = Math.round(5 * m.cw);
    const tempW = _w(m, "100°C");
    const wattsW = _w(m, "99.9W");
    const meterMin = 30;
    const fixedLine = labW + SP + SP + pctW + (f.watts ? 2 * SP + wattsW : 0);
    const tempPart = SP + tempGW + SP + tempW;
    const loadW = _w(m, "Load avg: 99.99 99.99 99.99");
    const gpuBrief = f.gpuBrief | 0;
    const gpuLineW = _w(m, "GPU0") + SP + meterMin + SP + pctW;
    let subMax = Math.max(0, W - GAP - Math.max(GRAPH_MIN, Math.round(W * 0.34)));
    const subOf = inner => inner + 2 * SUB.side;
    // The rows wanted: at the height given, or 4..8 (as few as the width allows: the rest of the height is the list's).
    const fixedLines = 2 + gpuBrief;
    const fit = (c, gw) => {
        const lineMin = fixedLine + meterMin;
        const inner = Math.max(coresW(c, gw), lineMin, loadW, gpuBrief > 0 ? gpuLineW : 0);
        return subOf(inner) <= subMax ? inner : -1;
    };
    const fitsAny = c => tiers.some(t => fit(c, t) >= 0);
    // graphs on and no column of them fits the third left to the graph: the graph keeps only its minimum
    if (graphs && !fitsAny(1))
        subMax = Math.max(0, W - GAP - GRAPH_MIN);
    let maxCols = 1;
    for (let c = 1; c <= cores; c++)
        if (fitsAny(c))
            maxCols = c;
    let target;
    if (H > 0)
        target = Math.max(1, Math.floor((H - LIFT - SUB.top - SUB.bottom) / lh) - fixedLines);
    else
        target = Math.max(4, Math.min(8, Math.ceil(cores / maxCols)));
    let cols = Math.ceil(cores / target);
    let gw = -1;
    let inner = -1;
    for (; cols >= 1 && inner < 0; cols--)
        for (let t = 0; t < tiers.length && inner < 0; t++) {
            const i = fit(cols, tiers[t]);
            if (i >= 0) {
                inner = i;
                gw = tiers[t];
            }
        }
    cols++;
    const ok = inner >= 0;
    if (!ok) {
        cols = 1;
        gw = 0;
        inner = Math.max(coresW(1, 0), fixedLine + meterMin);
    }
    const rows = Math.ceil(cores / cols);
    // The temperature graph goes before the figure when the line is short (btop: show_temps needs room).
    const lineMin = fixedLine + meterMin + (f.temp ? tempPart : 0);
    const tempShown = f.temp && inner >= lineMin;
    const lines = 1 + rows + gpuBrief + 1;
    const subW = subOf(inner);
    const subH = SUB.top + lines * lh + SUB.bottom;
    const natH = subH + LIFT;
    const HH = H > 0 ? Math.max(H, natH) : natH;
    const sub = { x: W - subW, y: LIFT + Math.round((HH - natH) / 2), w: subW, h: subH };
    const x0 = sub.x + SUB.side;
    const y0 = sub.y + SUB.top;
    const graph = { x: 0, y: 0, w: Math.max(0, sub.x - GAP), h: HH };
    // the CPU line
    const meterW = inner - fixedLine - (tempShown ? tempPart : 0);
    let x = x0;
    const line = { y: y0, label: { x: x, w: labW } };
    x += labW + SP;
    line.meter = { x: x, w: meterW };
    x += meterW + SP;
    line.pct = { x: x, w: pctW };
    x += pctW;
    if (tempShown) {
        line.tempGraph = { x: x + SP, w: tempGW };
        line.temp = { x: x + SP + tempGW + SP, w: tempW };
        x += tempPart;
    }
    if (f.watts) {
        line.watts = { x: x + 2 * SP, w: wattsW };
        x += 2 * SP + wattsW;
    }
    const coreCol = { w: colW(gw), gap: colGap, nameW: nameW, gw: gw, pctW: pctW, x0: x0, y0: y0 + lh };
    const gpuY = y0 + (1 + rows) * lh;
    const load = { x: x0, y: gpuY + gpuBrief * lh, w: inner };
    const uptime = { x: graph.x + 4, y: graph.y + graph.h - lh - 2, w: Math.min(graph.w - 8, _w(m, "up 9999d 23:59")) };
    const rects = [
        { id: "graph", x: graph.x, y: graph.y, w: graph.w, h: graph.h },
        { id: "cpu.label", x: line.label.x, y: line.y, w: line.label.w, h: lh, sub: 1 },
        { id: "cpu.meter", x: line.meter.x, y: line.y, w: line.meter.w, h: lh, sub: 1 },
        { id: "cpu.pct", x: line.pct.x, y: line.y, w: pctW, h: lh, sub: 1, tpl: "100%" },
        { id: "load", x: load.x, y: load.y, w: load.w, h: lh, sub: 1, tpl: "Load avg: 99.99 99.99 99.99" }
    ];
    if (line.tempGraph)
        rects.push({ id: "cpu.tempGraph", x: line.tempGraph.x, y: line.y, w: tempGW, h: lh, sub: 1 },
                   { id: "cpu.temp", x: line.temp.x, y: line.y, w: tempW, h: lh, sub: 1, tpl: "100°C" });
    if (line.watts)
        rects.push({ id: "cpu.watts", x: line.watts.x, y: line.y, w: wattsW, h: lh, sub: 1, tpl: "99.9W" });
    for (let i = 0; i < cores; i++) {
        const cx = x0 + Math.floor(i / rows) * (coreCol.w + colGap);
        const cy = coreCol.y0 + (i % rows) * lh;
        rects.push({ id: "core" + i, x: cx, y: cy, w: coreCol.w, h: lh, sub: 1 });
    }
    for (let i = 0; i < gpuBrief; i++)
        rects.push({ id: "gpu" + i, x: x0, y: gpuY + i * lh, w: inner, h: lh, sub: 1 });
    return {
        ok: ok, natH: natH, h: HH, minW: 0, sub: sub, graph: graph, line: line, cols: cols, rows: rows, core: coreCol,
        gpuY: gpuY, load: load, uptime: uptime, inner: inner, rects: rects
    };
}

// The narrowest content the cpu box can be: one column of cores, no core graphs, the shortest CPU line.
function cpuMinW(f, m) {
    const nameW = _w(m, "C" + (Math.max(1, f.cores) - 1));
    const pctW = _w(m, "100%");
    // with the core graphs on: one column of them (5 cells), next to the graph's minimum
    if (f.coreGraphs !== false) {
        const inner = Math.max(nameW + SP + Math.round(5 * m.cw) + SP + pctW, _w(m, "CPU") + 2 * SP + 30 + pctW + (f.watts ? 2 * SP + _w(m, "99.9W") : 0), _w(m, "Load avg: 99.99 99.99 99.99"));
        return inner + 2 * SUB.side + GAP + GRAPH_MIN + 2;
    }
    const inner = Math.max(nameW + SP + pctW, _w(m, "CPU") + 2 * SP + 30 + pctW + (f.watts ? 2 * SP + _w(m, "99.9W") : 0), _w(m, "Load avg: 99.99 99.99 99.99"));
    const sub = inner + 2 * SUB.side;
    // subMax = W - GAP - max(80, 0.34 W) >= sub
    return Math.max(_c((sub + GAP) / 0.66), sub + GAP + GRAPH_MIN) + 2;
}

// ---- the gpu box: one band per card (btop: Gpu::draw, one box per GPU; ltop one box, a band each) --------------------------
// A card that is read: its mirrored busy graph on the left; the sub-box (its name, its clock in the title) with btop's
// lines, each only when the card gives the field:
//   GPU [meter] 23% [temp graph] 55°C         (the temperature part only with a temperature)
//   PWR [meter] 1.72W P-state: P8             (the P-state only with one)
//   ENC [meter] 0% │ DEC [meter] 0%           (only with an encoder or a decoder)
//   vram (a divider with the memory clock): Total: / Utilization: and its graph on the left, Used: and its graph on the right
// A card that is not read is one line in the guard's words.
// f: { state, temp, watts, pstate, enc, dec, vramTotal, vramUsed, memUtil }
function gpuBand(W, f, m) {
    const lh = m.lh;
    if (f.state !== "read") {
        return { read: false, h: lh, rects: [{ id: "line", x: 0, y: 0, w: W, h: lh }] };
    }
    const pctW = _w(m, "100%");
    const labW = Math.max(_w(m, "GPU"), _w(m, "PWR"), _w(m, "ENC"));
    const tempGW = Math.round(6 * m.cw);
    const tempW = _w(m, "100°C");
    const wattW = _w(m, "999.9W");
    const pstW = _w(m, " P-state: P12");
    const meterMin = 30;
    const hasMem = !!(f.vramTotal || f.vramUsed);
    const both = !!(f.vramTotal && f.vramUsed);
    const vramLines = hasMem ? 1 + (both ? 2 + (f.memUtil ? 2 : 0) : 1) : 0;
    const vramColL = Math.max(_w(m, "Total:") + SP + _w(m, "1023 MiB"), f.memUtil ? _w(m, "Utilization:") + SP + pctW : 0);
    const vramColR = _w(m, "Used:") + SP + _w(m, "1023 MiB") + SP + pctW;
    const encW = 2 * (labW + SP + meterMin + SP + pctW) + 2 * SP + _w(m, "│");
    const gpuLineMin = labW + SP + meterMin + SP + pctW + (f.temp ? SP + tempGW + SP + tempW : 0);
    const pwrMin = f.watts ? labW + SP + meterMin + SP + wattW + (f.pstate ? pstW : 0) : 0;
    const need = Math.max(gpuLineMin, pwrMin, f.enc || f.dec ? encW : 0, both ? 2 * Math.max(vramColL, vramColR) + GAP : 0, hasMem && !both ? _w(m, "VRAM total: 1023 MiB") : 0);
    // btop: the sub-box is half the width, clamped to 41..65 cells; never narrower than its lines.
    const inner = Math.max(need, Math.min(Math.round(65 * m.cw) - 2 * SUB.side, Math.round(W * 0.5) - 2 * SUB.side));
    const subW = inner + 2 * SUB.side;
    const lines = 1 + (f.watts ? 1 : 0) + (f.enc || f.dec ? 1 : 0) + vramLines;
    // The vram box is a box inside the sub-box: its own pad under its last line, then the sub-box's (round 3: the vram graphs
    // ran past the vram box's foot, to the sub-box's).
    const subH = SUB.top + lines * lh + SUB.bottom + (hasMem ? VRAM_PAD : 0);
    const sub = { x: W - subW, y: LIFT, w: subW, h: subH };
    const graph = { x: 0, y: 0, w: Math.max(0, sub.x - GAP), h: subH + LIFT };
    const x0 = sub.x + SUB.side;
    let y = LIFT + SUB.top;
    const rects = [{ id: "graph", x: graph.x, y: graph.y, w: graph.w, h: graph.h }];
    // GPU line
    const g = { y: y };
    let x = x0;
    g.label = { x: x, w: labW };
    x += labW + SP;
    const tempShown = !!f.temp;
    const gMeter = inner - labW - SP - SP - pctW - (tempShown ? SP + tempGW + SP + tempW : 0);
    g.meter = { x: x, w: gMeter };
    x += gMeter + SP;
    g.pct = { x: x, w: pctW };
    x += pctW;
    if (tempShown) {
        g.tempGraph = { x: x + SP, w: tempGW };
        g.temp = { x: x + SP + tempGW + SP, w: tempW };
    }
    rects.push({ id: "gpu.label", x: g.label.x, y: y, w: labW, h: lh }, { id: "gpu.meter", x: g.meter.x, y: y, w: gMeter, h: lh },
               { id: "gpu.pct", x: g.pct.x, y: y, w: pctW, h: lh, tpl: "100%" });
    if (tempShown)
        rects.push({ id: "gpu.tempGraph", x: g.tempGraph.x, y: y, w: tempGW, h: lh }, { id: "gpu.temp", x: g.temp.x, y: y, w: tempW, h: lh, tpl: "100°C" });
    y += lh;
    let p = null;
    if (f.watts) {
        p = { y: y };
        const pm = inner - labW - SP - SP - wattW - (f.pstate ? pstW : 0);
        p.label = { x: x0, w: labW };
        p.meter = { x: x0 + labW + SP, w: pm };
        p.watts = { x: x0 + labW + SP + pm + SP, w: wattW };
        if (f.pstate)
            p.pstate = { x: p.watts.x + wattW, w: pstW };
        rects.push({ id: "pwr.label", x: x0, y: y, w: labW, h: lh }, { id: "pwr.meter", x: p.meter.x, y: y, w: pm, h: lh },
                   { id: "pwr.watts", x: p.watts.x, y: y, w: wattW, h: lh, tpl: "999.9W" });
        if (p.pstate)
            rects.push({ id: "pwr.pstate", x: p.pstate.x, y: y, w: pstW, h: lh, tpl: " P-state: P12" });
        y += lh;
    }
    let e = null;
    if (f.enc || f.dec) {
        e = { y: y };
        const half = Math.floor((inner - 2 * SP - _w(m, "│")) / 2);
        const em = half - labW - SP - SP - pctW;
        e.enc = { label: { x: x0, w: labW }, meter: { x: x0 + labW + SP, w: em }, pct: { x: x0 + half - pctW, w: pctW } };
        e.bar = { x: x0 + half + SP, w: _w(m, "│") };
        const dx = x0 + inner - half;
        e.dec = { label: { x: dx, w: labW }, meter: { x: dx + labW + SP, w: em }, pct: { x: x0 + inner - pctW, w: pctW } };
        rects.push({ id: "enc.label", x: x0, y: y, w: labW, h: lh }, { id: "enc.meter", x: e.enc.meter.x, y: y, w: em, h: lh },
                   { id: "enc.pct", x: e.enc.pct.x, y: y, w: pctW, h: lh, tpl: "100%" },
                   { id: "dec.label", x: dx, y: y, w: labW, h: lh }, { id: "dec.meter", x: e.dec.meter.x, y: y, w: em, h: lh },
                   { id: "dec.pct", x: e.dec.pct.x, y: y, w: pctW, h: lh, tpl: "100%" });
        y += lh;
    }
    let v = null;
    if (hasMem) {
        v = { y: y, x: x0, w: inner };
        rects.push({ id: "vram.rule", x: x0, y: y, w: inner, h: lh });
        y += lh;
        if (both) {
            const half = Math.floor((inner - GAP) / 2);
            v.l = { x: x0, w: half };
            v.r = { x: x0 + inner - half, w: half };
            v.lines = [y, y + lh];
            const valW = _w(m, "1023 MiB");
            rects.push({ id: "vram.total", x: x0, y: y, w: half, h: lh, tpl: "Total: 1023 MiB" },
                       { id: "vram.used", x: v.r.x, y: y, w: half, h: lh, tpl: "Used: 1023 MiB 100%" });
            // the graphs stand on the vram box's floor: its foot less the carve (VRAM_INK)
            const foot = y + (f.memUtil ? 4 : 2) * lh + VRAM_PAD - VRAM_INK;
            v.usedGraph = { x: v.r.x, y: y + lh, w: half, h: foot - (y + lh) };
            rects.push({ id: "vram.usedGraph", x: v.r.x, y: y + lh, w: half, h: foot - (y + lh) });
            if (f.memUtil) {
                v.util = { x: x0, y: y + lh, w: half };
                v.utilGraph = { x: x0, y: y + 2 * lh, w: half, h: foot - (y + 2 * lh) };
                rects.push({ id: "vram.util", x: x0, y: y + lh, w: half, h: lh, tpl: "Utilization: 100%" },
                           { id: "vram.utilGraph", x: x0, y: y + 2 * lh, w: half, h: foot - (y + 2 * lh) });
            }
            v.valW = valW;
            y += (f.memUtil ? 4 : 2) * lh;
        } else {
            v.single = { x: x0, y: y, w: inner };
            rects.push({ id: "vram.single", x: x0, y: y, w: inner, h: lh, tpl: "VRAM total: 1023 MiB" });
            y += lh;
        }
        // the vram box: from its notch (the rule's middle) to its own pad under its last line
        v.box = { x: x0 - 4, y: v.y + Math.round(lh / 2), w: inner + 8, h: y + VRAM_PAD - (v.y + Math.round(lh / 2)) };
    }
    return { read: true, h: subH + LIFT, sub: sub, graph: graph, inner: inner, gpu: g, pwr: p, enc: e, vram: v, rects: rects, need: need };
}

function gpuPlan(W, H, gpus, m) {
    const bands = [];
    let y = 0;
    const rects = [];
    for (let i = 0; i < gpus.length; i++) {
        if (i > 0)
            y += BOX_GAP;
        const b = gpuBand(W, gpus[i], m);
        b.y = y;
        bands.push(b);
        for (const r of b.rects)
            rects.push(Object.assign({}, r, { id: "g" + i + "." + r.id, y: r.y + y }));
        y += b.h;
    }
    const natH = Math.max(m.lh, y);
    return { natH: natH, h: Math.max(natH, H || 0), bands: bands, rects: rects };
}

function gpuMinW(gpus, m) {
    let w = 0;
    for (let i = 0; i < gpus.length; i++) {
        const b = gpuBand(10000, gpus[i], m);
        if (b.read)
            w = Math.max(w, b.need + 2 * SUB.side + GAP + GRAPH_MIN);
    }
    return Math.max(w, _w(m, "Mock GPU  asleep: not read, so it stays asleep") );
}

// ---- the mem box (btop: Mem::draw, memory only: the disks are their own box) ---------------------------------------------
// Total first; then each of Used, Available, Cached, Free (and Swap when there is one): the name with its size right-
// aligned, and under it the item's graph ending in its percentage at the right end (btop's mem_graphs: the user's example
// of btop's per-line design). Short of room every item is one line: name, meter, size, percent. More room makes the
// graphs taller (btop's graph_height), never a gap.
// f: { swap }
function memPlan(W, H, f, m) {
    const lh = m.lh;
    const n = f.swap ? 5 : 4;
    const labW = _w(m, "Available:");
    const valW = _w(m, "1023 MiB");
    const pctW = _w(m, "100%");
    const tallMin = 1 + 2 * n;
    const compactMin = 1 + n;
    const avail = H > 0 ? Math.max(compactMin, Math.floor(H / lh)) : tallMin;
    const compactW = labW + SP + 30 + SP + valW + SP + pctW;
    // Each item is tall (its name and size, then its graph and percent) while the lines allow, from the top; the rest
    // are one line each (btop's mem_size). Lines past every item tall make the graphs taller (btop's graph_height).
    const tallN = Math.min(n, avail - compactMin);
    const extra = Math.max(0, avail - tallMin);
    const rects = [{ id: "total", x: 0, y: 0, w: W, h: lh, tpl: "Total:" }];
    const items = [];
    let y = lh;
    for (let i = 0; i < n; i++) {
        if (i < tallN) {
            const gh = 1 + _share(extra, n, i);
            const it = { tall: true, y: y, label: { x: 0, w: labW }, val: { x: W - valW, w: valW },
                         graph: { x: 0, y: y + lh + 1, w: W - pctW - SP, h: gh * lh - 2 }, pct: { x: W - pctW, y: y + lh + Math.floor((gh - 1) / 2) * lh, w: pctW } };
            items.push(it);
            rects.push({ id: "i" + i + ".label", x: 0, y: y, w: labW, h: lh, tpl: "Available:" },
                       { id: "i" + i + ".val", x: it.val.x, y: y, w: valW, h: lh, tpl: "1023 MiB" },
                       { id: "i" + i + ".graph", x: 0, y: y + lh, w: it.graph.w, h: gh * lh },
                       { id: "i" + i + ".pct", x: it.pct.x, y: it.pct.y, w: pctW, h: lh, tpl: "100%" });
            y += lh + gh * lh;
        } else {
            const mw = Math.max(10, W - labW - valW - pctW - 3 * SP);
            const it = { tall: false, y: y, label: { x: 0, w: labW }, graph: { x: labW + SP, y: y + 4, w: mw, h: lh - 8 },
                         val: { x: labW + SP + mw + SP, w: valW }, pct: { x: W - pctW, y: y, w: pctW } };
            items.push(it);
            rects.push({ id: "i" + i + ".label", x: 0, y: y, w: labW, h: lh, tpl: "Available:" },
                       { id: "i" + i + ".graph", x: it.graph.x, y: y, w: mw, h: lh },
                       { id: "i" + i + ".val", x: it.val.x, y: y, w: valW, h: lh, tpl: "1023 MiB" },
                       { id: "i" + i + ".pct", x: it.pct.x, y: y, w: pctW, h: lh, tpl: "100%" });
            y += lh;
        }
    }
    return { items: items, natH: tallMin * lh, minH: compactMin * lh, h: y, rects: rects, minW: compactW };
}

// ---- the disks box (key 6; btop: Mem::draw's disks, and io_mode) -----------------------------------------------------------
// Per mount: its name with its size (and its I/O centred when there is room), "Used:" percent, meter and bytes, "Free:"
// the same (only while every mount keeps it). io mode (i): per physical disk its name, model and busy share, then its read
// over its write (mirrored) with the two rates beside it; the graphs take the room.
// f: { disks: [name], devices: [name], io }
function disksPlan(W, H, f, m) {
    const lh = m.lh;
    const rects = [];
    const pctW = _w(m, "100%");
    const valW = _w(m, "1023 GiB");
    if (f.io) {
        const nd = Math.max(1, f.devices.length);
        const avail = H > 0 ? Math.max(3 * nd, Math.floor(H / lh)) : 3 * nd;
        const extra = avail - 3 * nd;
        const rateW = _w(m, "▲ 1023 MiB/s");
        const devs = [];
        let y = 0;
        for (let i = 0; i < f.devices.length; i++) {
            const gl = 2 + _share(extra, nd, i);
            const d = { y: y, name: { x: 0, w: W - pctW - SP }, busy: { x: W - pctW, w: pctW },
                        graph: { x: 0, y: y + lh + 1, w: Math.max(20, W - rateW - SP), h: gl * lh - 2 }, rate: { x: W - rateW, w: rateW, h: gl * lh } };
            devs.push(d);
            rects.push({ id: "d" + i + ".name", x: 0, y: y, w: d.name.w, h: lh }, { id: "d" + i + ".busy", x: d.busy.x, y: y, w: pctW, h: lh, tpl: "100%" },
                       { id: "d" + i + ".graph", x: 0, y: y + lh, w: d.graph.w, h: gl * lh },
                       { id: "d" + i + ".rate", x: d.rate.x, y: y + lh, w: rateW, h: gl * lh, tpl: "▲ 1023 MiB/s" });
            y += (1 + gl) * lh;
        }
        return { io: true, devs: devs, natH: nd * 3 * lh, minH: nd * 3 * lh, h: Math.max(lh, y), rects: rects,
                 minW: _w(m, "nvme0n1") + pctW + SP + rateW + 60 };
    }
    const nd = Math.max(1, f.disks.length);
    // btop: Free only while every disk keeps it; past three lines each, the I/O graph line (its height the rest).
    const avail = H > 0 ? Math.max(2 * nd, Math.floor(H / lh)) : 3 * nd;
    const freeN = Math.min(nd, avail - 2 * nd);
    const ioLines = Math.max(0, avail - 3 * nd);
    const usedLab = _w(m, "Used:");
    const ioW = _w(m, "▲1023K ▼1023K");
    const meterW = Math.max(10, W - usedLab - SP - pctW - SP - SP - valW);
    const list = [];
    let y = 0;
    for (let i = 0; i < f.disks.length; i++) {
        const nameMin = Math.min(_w(m, "nvme0n1p2"), 60);
        const ioX = Math.round((W - ioW) / 2);
        const io = ioX >= nameMin + SP && ioX + ioW + SP <= W - valW ? { x: ioX, w: ioW } : null;
        const d = { y: y, name: { x: 0, w: io ? io.x - SP : W - valW - SP }, total: { x: W - valW, w: valW }, io: io };
        rects.push({ id: "k" + i + ".name", x: 0, y: y, w: d.name.w, h: lh }, { id: "k" + i + ".total", x: d.total.x, y: y, w: valW, h: lh, tpl: "1023 GiB" });
        if (io)
            rects.push({ id: "k" + i + ".io", x: io.x, y: y, w: ioW, h: lh, tpl: "▲1023K ▼1023K" });
        y += lh;
        const gl = ioLines > 0 ? _share(ioLines, nd, i) : 0;
        if (gl > 0) {
            d.ioGraph = { x: 0, y: y + 1, w: W, h: gl * lh - 2 };
            rects.push({ id: "k" + i + ".ioGraph", x: 0, y: y, w: W, h: gl * lh });
            y += gl * lh;
        }
        const row = (k) => {
            const r = { y: y, label: { x: 0, w: usedLab }, pct: { x: usedLab + SP, w: pctW }, meter: { x: usedLab + SP + pctW + SP, w: meterW }, val: { x: W - valW, w: valW } };
            rects.push({ id: "k" + i + "." + k + ".label", x: 0, y: y, w: usedLab, h: lh, tpl: "Used:" },
                       { id: "k" + i + "." + k + ".pct", x: r.pct.x, y: y, w: pctW, h: lh, tpl: "100%" },
                       { id: "k" + i + "." + k + ".meter", x: r.meter.x, y: y, w: meterW, h: lh },
                       { id: "k" + i + "." + k + ".val", x: r.val.x, y: y, w: valW, h: lh, tpl: "1023 GiB" });
            y += lh;
            return r;
        };
        d.used = row("used");
        if (i < freeN)
            d.free = row("free");
        list.push(d);
    }
    return { io: false, disks: list, natH: nd * 3 * lh, minH: nd * 2 * lh, h: Math.max(lh, y), rects: rects,
             minW: Math.max(usedLab + SP + pctW + SP + 30 + SP + valW, 60 + SP + valW) };
}

// ---- the net box (btop: Net::draw) -----------------------------------------------------------------------------------------
// The graph: download over upload, mirrored (upload hangs from the middle), its scale faint in the corners; the sub-box
// (btop's 27 cells, 19 when narrow) titled download / upload: the rate (and in bits when wide), Top:, Total: -- Top: goes
// first when short, then Total:.
function netPlan(W, H, f, m) {
    const lh = m.lh;
    const wide = W > Math.round(45 * m.cw);
    const subW = Math.round((wide ? 27 : 19) * m.cw) + 2 * SUB.side;
    const inner = subW - 2 * SUB.side;
    const avail = H > 0 ? H : 2 * LIFT + SUB.top + 6 * lh + SUB.foot;
    const linesFit = Math.floor((avail - 2 * LIFT - SUB.top - SUB.foot) / lh);
    const per = Math.max(1, Math.min(3, Math.floor(linesFit / 2)));
    const subH = SUB.top + 2 * per * lh + SUB.foot;
    const HH = Math.max(subH + 2 * LIFT, H || 0);
    const sub = { x: W - subW, y: LIFT + Math.round((HH - subH - 2 * LIFT) / 2), w: subW, h: subH };
    const graph = { x: 0, y: 0, w: Math.max(0, sub.x - GAP), h: HH };
    const x0 = sub.x + SUB.side;
    const rects = [{ id: "graph", x: 0, y: 0, w: graph.w, h: HH }];
    const dirs = [];
    for (let d = 0; d < 2; d++) {
        const y0 = sub.y + SUB.top + d * per * lh;
        const o = { y: y0, lines: [] };
        const kinds = per === 3 ? ["rate", "top", "total"] : per === 2 ? ["rate", "total"] : ["rate"];
        for (let k = 0; k < kinds.length; k++) {
            o.lines.push({ kind: kinds[k], y: y0 + k * lh, x: x0, w: inner });
            rects.push({ id: "n" + d + "." + kinds[k], x: x0, y: y0 + k * lh, w: inner, h: lh, tpl: kinds[k] === "rate" ? (wide ? "▼ 1023 MiB/s  (99.9 Mbps)" : "▼ 1023 MiB/s") : kinds[k] === "top" ? (wide ? "▼ Top: 1023 MiB/s" : "▼ Top: 1023 MiB/s") : "▼ Total: 1023 GiB" });
        }
        dirs.push(o);
    }
    return { wide: wide, sub: sub, graph: graph, dirs: dirs, per: per, natH: 2 * LIFT + SUB.top + 6 * lh + SUB.foot, minH: 2 * LIFT + SUB.top + 2 * lh + SUB.foot, h: HH, rects: rects,
             minW: subW + GAP + GRAPH_MIN };
}

// ---- sensors, npu ------------------------------------------------------------------------------------------------------------
function sensorsPlan(W, H, f, m) {
    const lh = m.lh;
    const n = Math.max(1, f.count | 0);
    const valW = _w(m, "12000 rpm");
    const labMin = 90;
    const colMin = labMin + SP + 30 + SP + valW;
    const colGap = 14;
    const maxCols = Math.max(1, Math.floor((W + colGap) / (colMin + colGap)));
    const rowsFit = H > 0 ? Math.max(1, Math.floor(H / lh)) : Math.ceil(n / maxCols);
    // As few columns as the height allows (wider labels); what still does not fit is not shown (hottest first: the box
    // orders them).
    const cols = Math.max(1, Math.min(maxCols, Math.ceil(n / rowsFit)));
    const rows = Math.min(rowsFit, Math.ceil(n / cols));
    const shown = Math.min(f.count | 0, rows * cols);
    const colW = Math.floor((W - (cols - 1) * colGap) / cols);
    const meterW = Math.max(30, Math.min(80, colW - labMin - 2 * SP - valW));
    const rects = [];
    for (let i = 0; i < shown; i++) {
        const x = Math.floor(i / rows) * (colW + colGap);
        const y = (i % rows) * lh;
        rects.push({ id: "s" + i + ".label", x: x, y: y, w: colW - meterW - valW - 2 * SP, h: lh },
                   { id: "s" + i + ".meter", x: x + colW - valW - SP - meterW, y: y, w: meterW, h: lh },
                   { id: "s" + i + ".val", x: x + colW - valW, y: y, w: valW, h: lh, tpl: "12000 rpm" });
    }
    return { cols: cols, rows: rows, shown: shown, colW: colW, colGap: colGap, meterW: meterW, valW: valW,
             // natural: one column (whole labels); a short box folds into columns, then drops the coolest
             natH: n * lh, minH: Math.min(n, 3) * lh, h: rows * lh, rects: rects, minW: colMin };
}

function npuPlan(W, H, f, m) {
    const lh = m.lh;
    const n = Math.max(1, f.count | 0);
    const pctW = _w(m, "100%");
    const avail = H > 0 ? Math.max(2 * n, Math.floor(H / lh)) : 3 * n;
    const extra = avail - 2 * n;
    const list = [];
    const rects = [];
    let y = 0;
    for (let i = 0; i < (f.count | 0); i++) {
        const gl = 1 + _share(extra, n, i);
        list.push({ y: y, name: { x: 0, w: W - pctW - SP }, pct: { x: W - pctW, w: pctW }, graph: { x: 0, y: y + lh + 1, w: W, h: gl * lh - 2 } });
        rects.push({ id: "p" + i + ".name", x: 0, y: y, w: W - pctW - SP, h: lh }, { id: "p" + i + ".pct", x: W - pctW, y: y, w: pctW, h: lh, tpl: "100%" },
                   { id: "p" + i + ".graph", x: 0, y: y + lh, w: W, h: gl * lh });
        y += (1 + gl) * lh;
    }
    // No NPU: one line says so, and the box asks for no more.
    if ((f.count | 0) === 0)
        return { list: [], empty: true, natH: lh, minH: lh, h: lh, rects: [{ id: "none", x: 0, y: 0, w: W, h: lh }], minW: 140 };
    return { list: list, natH: 3 * n * lh, minH: 2 * n * lh, h: Math.max(lh, y), rects: rects, minW: 140 };
}

// ---- the process table (btop: Proc::draw) --------------------------------------------------------------------------------
// btop's columns plus ltop's; each one the user can switch off (options, o / F2: kept in view.json), the command off by
// default (the user's call). The flexible column (the command when shown, else the program) takes what is left; a narrow
// table drops columns by btop's order (threads and the long user go first in btop; ltop's own go before them). Every
// header slot keeps room for the sort arrow, so sorting never cuts a name. The cpu column carries btop's mini graph.
const PROC_COLS = [
    { key: "pid", label: "Pid:", tpl: "9999999", align: "r", drop: 99, sort: "pid" },
    { key: "name", label: "Program:", tpl: "", align: "l", drop: 99, sort: "name", flex: 1 },
    { key: "cmd", label: "Command:", tpl: "", align: "l", drop: 9, sort: "command", flex: 2 },
    { key: "threads", label: "Threads:", tpl: "9999", align: "r", drop: 6, sort: "threads" },
    { key: "user", label: "User:", tpl: "", align: "l", drop: 7, sort: "user" },
    { key: "mem", label: "MemB", tpl: "1023M", align: "r", drop: 98, sort: "memory" },
    { key: "gpu", label: "GPU%", tpl: "99.9", align: "r", drop: 4, sort: "gpu" },
    { key: "gmem", label: "VRAM", tpl: "1023M", align: "r", drop: 3, sort: "gpu memory" },
    { key: "net", label: "Net ▼▲", tpl: "999K 999K", align: "r", drop: 2, sort: "network" },
    { key: "io", label: "Disk r/w", tpl: "999K 999K", align: "r", drop: 1, sort: "disk" },
    { key: "graph", label: "", tpl: "", align: "l", drop: 8, sort: "" },
    { key: "cpu", label: "Cpu%", tpl: "99.9", align: "r", drop: 99, sort: "cpu" }
];
const PROC_DEFAULT_COLS = ["pid", "name", "threads", "user", "mem", "gpu", "gmem", "net", "io", "graph", "cpu"];
// What ltopd has to read for the columns that stand (`keys`), the order and an open detail, beside what every process has: its GPU
// clients ("gpu"), its network, its disk (docs/contracts/ltop.md, `watch`).
function dataCols(keys, sort, detail) {
    const need = keys.concat(PROC_COLS.filter(c => c.sort === sort).map(c => c.key), detail ? ["gpu", "net"] : []);
    return [["gpu", "gmem"], ["net"], ["io"]].filter(any => any.some(k => need.indexOf(k) >= 0)).map(any => any[0]);
}
const COL_GAP = 7;
const SCROLLBAR = 10;

// f: { cols (the keys switched on), tree, memBytes }
function procPlan(W, H, f, m) {
    const lh = m.lh;
    const on = f.cols || PROC_DEFAULT_COLS;
    // the headers are bold (LtopProcBox): measured bold, or a sorted name with its arrow ran past its slot
    const hw = s => Math.ceil(m.twb ? m.twb(s) : m.tw(s));
    const arrow = hw(" ↓");
    const avail = W - SCROLLBAR;
    const colWidth = (c, narrow) => {
        const lab = c.key === "mem" ? (f.memBytes ? "MemB" : "Mem%") : c.label;
        const head = lab === "" ? 0 : hw(lab) + arrow;
        switch (c.key) {
        case "name": return Math.max(head, Math.round((narrow ? 8 : 16) * m.cw));
        case "cmd": return Math.max(head, 60);
        case "user": return Math.max(head, Math.round((narrow ? 5 : 10) * m.cw));
        case "graph": return Math.round(5 * m.cw);
        }
        return Math.max(head, _w(m, c.tpl));
    };
    // The user's order (the options' drag: round 3), the cpu graph always right before the cpu figure: one column of the
    // table to the eye (round 3, "Process cpu graph"), still its own switch.
    let shown = [];
    for (let i = 0; i < on.length; i++) {
        const c = PROC_COLS.find(x => x.key === on[i]);
        if (c && shown.indexOf(c) < 0)
            shown.push(c);
    }
    const gi = shown.findIndex(c => c.key === "graph");
    if (gi >= 0 && shown.some(c => c.key === "cpu")) {
        const gc = shown[gi];
        shown.splice(gi, 1);
        shown.splice(shown.findIndex(c => c.key === "cpu"), 0, gc);
    }
    let narrow = false;
    // the gap after a column: the graph and its figure stand SP apart, every other pair COL_GAP
    const gapAfter = (list, i) => i >= list.length - 1 ? 0 : list[i].key === "graph" && list[i + 1].key === "cpu" ? SP : COL_GAP;
    const total = list => list.reduce((s, c, i) => s + colWidth(c, narrow) + gapAfter(list, i), 0);
    const dropped = [];
    // What a short table gives up, in order: ltop's own columns (disk, net, VRAM, GPU), then btop's narrow widths (the
    // program and the user cut to 8 and 5 cells), then btop's threads, the user, the mini graph, the command.
    const dropLow = below => {
        let low = null;
        for (const c of shown)
            if (c.drop < below && (!low || c.drop < low.drop))
                low = c;
        if (low) {
            dropped.push(low.key);
            shown = shown.filter(c => c !== low);
        }
        return !!low;
    };
    while (total(shown) > avail && dropLow(5)) {}
    if (total(shown) > avail)
        narrow = true;
    while (total(shown) > avail && dropLow(98)) {}
    const flexKey = shown.some(c => c.key === "cmd") ? "cmd" : "name";
    const fixed = total(shown);
    const extra = Math.max(0, avail - fixed);
    let x = 0;
    let past = false;
    // Each column also says where it stands from the list's RIGHT edge (xr) and whether it stands after the flexible one:
    // a drag then moves only the flexible column's end and what stands right of it by the same amount, so the box can keep
    // its column list (round 2: a new list a step re-ran every cell's bindings).
    const cols = shown.map((c, i) => {
        const flex = c.key === flexKey;
        const w = colWidth(c, narrow) + (flex ? extra : 0);
        const o = { key: c.key, label: c.key === "mem" ? (f.memBytes ? "MemB" : "Mem%") : c.label, align: c.align, sort: c.sort, x: x, w: w, arrow: arrow,
                    flex: flex, after: past, xr: avail - x, endR: avail - x - w };
        if (flex)
            past = true;
        x += w + gapAfter(shown, i);
        return o;
    });
    // the cpu's header over its graph and its figure, centred across both (`head`: its x and width from the cpu column's x)
    for (let i = 1; i < cols.length; i++)
        if (cols[i].key === "cpu" && cols[i - 1].key === "graph") {
            cols[i].head = { dx: cols[i - 1].x - cols[i].x, w: cols[i].x + cols[i].w - cols[i - 1].x };
        }
    const banner = f.banner ? lh : 0;
    const listH = Math.max(lh, (H > 0 ? H : 8 * lh) - lh - banner);
    const rows = Math.floor(listH / lh);
    const rects = cols.map(c => ({ id: "col." + c.key, x: c.x, y: 0, w: c.w, h: lh }));
    rects.push({ id: "list", x: 0, y: lh, w: W - SCROLLBAR, h: listH }, { id: "scroll", x: W - SCROLLBAR + 4, y: lh, w: SCROLLBAR - 4, h: listH });
    const minW = PROC_COLS.filter(c => c.drop >= 98 && on.indexOf(c.key) >= 0).reduce((s, c) => s + colWidth(c, true) + COL_GAP, 0) + SCROLLBAR + 40;
    return { cols: cols, flex: flexKey, dropped: dropped, narrow: narrow, listY: lh, listH: listH, rows: rows, banner: banner,
             natH: lh + 12 * lh, minH: lh + 5 * lh + banner, h: H, rects: rects, minW: minW, scrollX: W - SCROLLBAR + 4, avail: avail };
}

// The key of a column list that stays put through a drag: what each column is and where it stands from its own side (the
// flexible column's width and the right-hand columns' x follow the width live: procColX / procColW).
function procColsKey(cols) {
    let k = "";
    for (let i = 0; i < cols.length; i++) {
        const c = cols[i];
        k += c.key + ":" + c.label + ":" + (c.after ? "r" + c.xr : c.x) + ":" + (c.flex ? "f" + c.endR : c.w) + "|";
    }
    return k;
}
function procColX(c, avail) {
    return c.after ? avail - c.xr : c.x;
}
function procColW(c, avail) {
    return c.flex ? Math.max(0, avail - c.endR - c.x) : c.w;
}

// ---- the popup: where the boxes go -----------------------------------------------------------------------------------
// btop's arrangement (Draw::calcSizes): cpu across the top, the GPU box under it, then the left column (mem, net, disks,
// sensors, npu) beside the process list. Every box takes its natural height; the process list takes the rest of the
// height (the user's: spare room is the list's), the left column's graphs the rest of theirs (net's first, then mem's,
// then the disks'). Without the list the left boxes take the whole width (two columns from three boxes up); without the
// lower boxes the cpu box (else the gpu box) takes the height. Returns { boxes: {name: {x, y, w, h}}, plans: {name: plan},
// ok } in content coordinates; a box's plan is in ITS content's coordinates (inside its chrome).
// facts: { cores, temp, watts, gpus: [...gpuBand facts], swap, disks, devices, io, sensors, npus, procCols, tree, memBytes,
//          procBanner }
const LEFT = ["mem", "net", "disks", "sensors", "npu"];
// who takes the spare height: graphs first (npu before sensors: rows past the last sensor are blank room)
const GROW = ["net", "mem", "disks", "npu", "sensors"];

function chromeH(name) {
    return CH.top + CH.bottom + (name === "proc" ? CH.foot : 0);
}

function boxPlan(name, W, H, fa, m) {
    switch (name) {
    case "cpu": return cpuPlan(W, H, { cores: fa.cores, temp: fa.temp, watts: fa.watts, gpuBrief: fa.gpuBrief, coreGraphs: fa.coreGraphs }, m);
    case "gpu": return gpuPlan(W, H, fa.gpus, m);
    case "mem": return memPlan(W, H, { swap: fa.swap }, m);
    case "disks": return disksPlan(W, H, { disks: fa.disks, devices: fa.devices, io: fa.io }, m);
    case "net": return netPlan(W, H, {}, m);
    case "sensors": return sensorsPlan(W, H, { count: fa.sensors }, m);
    case "npu": return npuPlan(W, H, { count: fa.npus }, m);
    case "proc": return procPlan(W, H, { cols: fa.procCols, tree: fa.tree, memBytes: fa.memBytes, banner: fa.procBanner }, m);
    }
    return null;
}

function _inner(w) {
    return w - 2 * CH.side;
}

// Stack `names` in a column of height `h`: each its minimum, then up to its natural height in order, the rest to the
// first growing box. Returns heights (whole boxes, chrome included).
function _stack(names, W, h, fa, m) {
    const g = BOX_GAP * Math.max(0, names.length - 1);
    const mins = {};
    const nats = {};
    for (const n of names) {
        const p = boxPlan(n, _inner(W), 0, fa, m);
        mins[n] = (p.minH !== undefined ? p.minH : p.natH) + chromeH(n);
        nats[n] = p.natH + chromeH(n);
    }
    const hs = {};
    let left = h - g;
    for (const n of names) {
        hs[n] = mins[n];
        left -= mins[n];
    }
    const grow = GROW.find(n => names.indexOf(n) >= 0) || names[names.length - 1];
    for (const n of names) {
        if (n === grow || nats[n] - hs[n] > left)
            continue;
        left -= nats[n] - hs[n];
        hs[n] = nats[n];
    }
    if (left > 0)
        hs[grow] += left;
    return hs;
}

function layout(shown, W, H, fa, m) {
    const has = n => shown.indexOf(n) >= 0;
    const boxes = {};
    const plans = {};
    const left = LEFT.filter(has);
    const lower = left.length > 0 || has("proc");
    let y = 0;
    const place = (n, x, yy, w, h) => {
        boxes[n] = { x: x, y: yy, w: w, h: h };
        plans[n] = boxPlan(n, _inner(w), h - chromeH(n), fa, m);
    };
    const gpuNat = has("gpu") ? boxPlan("gpu", _inner(W), 0, fa, m).natH + chromeH("gpu") : 0;
    if (has("cpu")) {
        let h;
        if (lower)
            h = boxPlan("cpu", _inner(W), 0, fa, m).natH + chromeH("cpu");
        else
            h = H - (has("gpu") ? gpuNat + BOX_GAP : 0);
        place("cpu", 0, 0, W, h);
        y = h + BOX_GAP;
    }
    if (has("gpu")) {
        const h = lower || has("cpu") ? gpuNat : H - y;
        place("gpu", 0, y, W, h);
        y += h + BOX_GAP;
    }
    const rest = H - y;
    if (lower && rest > 0) {
        if (has("proc") && left.length > 0) {
            const procMin = boxPlan("proc", 10000, 0, fa, m).minW + 2 * CH.side;
            let leftMin = 0;
            for (const n of left)
                leftMin = Math.max(leftMin, (boxPlan(n, 400, 0, fa, m).minW || 0) + 2 * CH.side);
            const lw = Math.max(leftMin, Math.min(Math.round(W * 0.38), 440, W - BOX_GAP - procMin));
            const hs = _stack(left, lw, rest, fa, m);
            let yy = y;
            for (const n of left) {
                place(n, 0, yy, lw, hs[n]);
                yy += hs[n] + BOX_GAP;
            }
            place("proc", lw + BOX_GAP, y, W - lw - BOX_GAP, rest);
        } else if (has("proc")) {
            place("proc", 0, y, W, rest);
        } else {
            const two = left.length >= 3;
            const halves = two ? [left.slice(0, Math.ceil(left.length / 2)), left.slice(Math.ceil(left.length / 2))] : [left];
            const cw = two ? Math.round((W - BOX_GAP) / 2) : W;
            for (let k = 0; k < halves.length; k++) {
                const x = k === 0 ? 0 : cw + BOX_GAP;
                const w = k === 0 ? cw : W - cw - BOX_GAP;
                const hs = _stack(halves[k], w, rest, fa, m);
                let yy = y;
                for (const n of halves[k]) {
                    place(n, x, yy, w, hs[n]);
                    yy += hs[n] + BOX_GAP;
                }
            }
        }
    }
    return { boxes: boxes, plans: plans };
}

// The smallest content that holds the shown boxes: the widest minimum of a row, the heights laid out at that width.
function minSize(shown, fa, m) {
    const has = n => shown.indexOf(n) >= 0;
    const left = LEFT.filter(has);
    let w = 0;
    if (has("cpu"))
        w = Math.max(w, cpuMinW(fa, m) + 2 * CH.side);
    if (has("gpu"))
        w = Math.max(w, gpuMinW(fa.gpus, m) + 2 * CH.side);
    let leftMin = 0;
    for (const n of left)
        leftMin = Math.max(leftMin, (boxPlan(n, 400, 0, fa, m).minW || 0) + 2 * CH.side);
    const procMin = has("proc") ? boxPlan("proc", 10000, 0, fa, m).minW + 2 * CH.side : 0;
    if (has("proc") && left.length > 0)
        w = Math.max(w, leftMin + BOX_GAP + procMin);
    else if (has("proc"))
        w = Math.max(w, procMin);
    else if (left.length >= 3)
        w = Math.max(w, 2 * leftMin + BOX_GAP);
    else
        w = Math.max(w, leftMin);
    w = Math.ceil(w);
    let h = 0;
    if (has("cpu"))
        h += boxPlan("cpu", _inner(w), 0, fa, m).natH + chromeH("cpu") + BOX_GAP;
    if (has("gpu"))
        h += boxPlan("gpu", _inner(w), 0, fa, m).natH + chromeH("gpu") + BOX_GAP;
    let lower = 0;
    const colMin = names => {
        let s = BOX_GAP * Math.max(0, names.length - 1);
        for (const n of names) {
            const p = boxPlan(n, 400, 0, fa, m);
            s += (p.minH !== undefined ? p.minH : p.natH) + chromeH(n);
        }
        return s;
    };
    if (has("proc"))
        lower = boxPlan("proc", 10000, 0, fa, m).minH + chromeH("proc");
    if (left.length > 0) {
        if (!has("proc") && left.length >= 3)
            lower = Math.max(lower, colMin(left.slice(0, Math.ceil(left.length / 2))), colMin(left.slice(Math.ceil(left.length / 2))));
        else
            lower = Math.max(lower, colMin(left));
    }
    if (lower > 0)
        h += lower;
    else if (h > 0)
        h -= BOX_GAP;
    return { w: w, h: Math.ceil(h) };
}

// ---- the labels on each box's border (btop's: the key letter highlighted in its word, a click does what the key does) ----
// st: { interval, preset, battery, filter, mode, sort, reversed, paused, perCore, following, iface, auto, sync, ip, io,
//       procBanner, selected }. Parts with an `id` show a live figure in a slot sized by their `tpl` (the box fills them).
const SORT_TPL = "gpu memory";

function _k(t, act) {
    return { t: t, key: true, act: act };
}
function _t(t, act) {
    return { t: t, act: act };
}
// A live part's slot. THE SLOT FOLLOWS ITS TEXT'S SHAPE (round 3, feedback/ltop.md "More dynamic size container headers"): the
// popup hands the shape of every live text (`st.shapes`: its digits written 0, so 12.4W and 98.1W are one shape and a figure
// never moves its notch; LtopPopup.shapes), and a slot is that wide; with no shape yet it is its template. A slot whose shape
// is "" is no width, and a label made only of such slots is not drawn (the iGPU's clock when the card gives none).
function _dyn(st, id, tpl, extra) {
    const sh = st && st.shapes ? st.shapes[id] : undefined;
    return Object.assign({ id: id, t: "", tpl: sh !== undefined ? sh : tpl }, extra || {});
}
function _title(name, key) {
    return { id: "title", side: "l", prio: 100, parts: [{ t: key, sup: true }, { t: name, title: true }] };
}

function boxLabels(name, st) {
    const s = st || {};
    switch (name) {
    case "cpu": {
        const top = [_title("cpu", "1"),
                     { id: "preset", side: "l", prio: 40, parts: [_k("p", "preset-next"), _t("reset", "preset-next"), _dyn(s, "preset", " 9", { act: "preset-next" })] },
                     { id: "clock", side: "c", prio: 50, parts: [_dyn(s, "clock", "23:59:59")] }];
        // the machine's whole draw (LtopService.powerW: a sensor, the discharge, or "~" an estimate), apart from the battery's
        // in / out (the user's: the battery label stays the battery's, 0.00W when full on AC as btop)
        if (s.power)
            top.push({ id: "pwr", side: "r", prio: 65, parts: [{ t: "PWR" }, _dyn(s, "pwr", " ~99.9W", { align: "r" })] });
        if (s.battery) {
            const sym = _dyn(s, "batsym", "▲");
            const pct = _dyn(s, "batpct", " 100% ", { align: "r" });
            const time = _dyn(s, "battime", " 99:59", { align: "r" });
            const w = _dyn(s, "batw", " 99.99W", { align: "r" });
            top.push({ id: "bat", side: "r", prio: 70,
                       parts: [{ t: "BAT" }, sym, pct, { meter: 52, id: "batmeter" }, time, w],
                       alts: [[{ t: "BAT" }, sym, pct, { meter: 52, id: "batmeter" }, w],
                              [{ t: "BAT" }, sym, _dyn(s, "batpct", " 100%", { align: "r" })]] });
        }
        top.push({ id: "rate", side: "r", prio: 90, parts: [_k("-", "rate-down"), _dyn(s, "rate", " 10000ms ", { align: "c" }), _k("+", "rate-up")] });
        return { top: top };
    }
    case "gpu":
        return { top: [_title("gpu", "5")] };
    case "mem":
        return { top: [_title("mem", "2")] };
    case "disks":
        return { top: [_title("disks", "6"), { id: "io", side: "r", prio: 40, on: !!s.io, parts: [_k("i", "io-mode"), _t("o", "io-mode")] }] };
    case "net": {
        const top = [_title("net", "3")];
        if (s.ip)
            top.push({ id: "ip", side: "l", prio: 10, parts: [{ id: "ip", t: "", tpl: s.ip }] });
        top.push({ id: "sync", side: "r", prio: 30, on: !!s.sync, parts: [_t("s", "net-sync"), _k("y", "net-sync"), _t("nc", "net-sync")] },
                 { id: "auto", side: "r", prio: 35, on: !!s.auto, parts: [_k("a", "net-auto"), _t("uto", "net-auto")] },
                 { id: "zero", side: "r", prio: 40, parts: [_k("z", "net-zero"), _t("ero", "net-zero")] },
                 { id: "iface", side: "r", prio: 80, parts: [_t("‹", "net-prev"), _k("b", "net-prev"), _t(" "), { id: "iface", t: "", tpl: s.iface || "lo", elide: 30, act: "open-aerial" }, _t(" "), _k("n", "net-next"), _t("›", "net-next")] });
        return { top: top };
    }
    case "proc": {
        const filt = s.filter && s.filter !== ""
            ? [_k("f", "filter"), _t(" "), { id: "filter", t: "", tpl: s.filter + "▌", elide: 24, act: "filter" }]
            : [_k("f", "filter"), _t("ilter", "filter")];
        const top = [_title("proc", "4"),
                     { id: "filter", side: "l", prio: 95, on: !!s.filter, parts: filt },
                     { id: "pause", side: "r", prio: 20, on: !!s.paused, parts: [_t("pa", "pause"), _k("u", "pause"), _t("se", "pause")] },
                     { id: "percore", side: "r", prio: 30, on: !!s.perCore, parts: [_t("per-", "per-core"), _k("c", "per-core"), _t("ore", "per-core")] },
                     { id: "reverse", side: "r", prio: 40, on: !!s.reversed, parts: [_k("r", "reverse"), _t("everse", "reverse")] },
                     { id: "tree", side: "r", prio: 50, on: s.mode === "tree", parts: [_t("tre", "tree"), _k("e", "tree")] },
                     { id: "apps", side: "r", prio: 45, on: s.mode === "apps", parts: [_t("apps", "apps"), { t: "g", key: true, sup: true, act: "apps" }] },
                     { id: "sort", side: "r", prio: 90, parts: [_k("‹", "sort-prev"), _t(" "), _dyn(s, "sort", SORT_TPL, { align: "c" }), _t(" "), _k("›", "sort-next")] }];
        const on = !!s.selected;
        const foot = [{ id: "select", side: "l", prio: 60, parts: [_k("↑", "select-up"), _t(" select "), _k("↓", "select-down")] },
                      { id: "info", side: "l", prio: 55, on: on, parts: [_t("info ", "detail"), _k("↵", "detail")] },
                      { id: "terminate", side: "l", prio: 35, on: on, parts: [_k("t", "terminate"), _t("erminate", "terminate")] },
                      { id: "kill", side: "l", prio: 50, on: on, parts: [_k("k", "kill"), _t("ill", "kill")] },
                      { id: "signals", side: "l", prio: 45, on: on, parts: [_k("s", "signals"), _t("ignals", "signals")] },
                      { id: "follow", side: "l", prio: 15, on: !!s.following, parts: [_k("F", "follow"), _t("ollow", "follow")] },
                      { id: "options", side: "l", prio: 40, parts: [_k("o", "options"), _t("ptions", "options")] },
                      { id: "count", side: "r", prio: 99, parts: [_dyn(s, "count", "99999/99999", { align: "r" })] }];
        return { top: top, foot: foot };
    }
    case "sensors":
        return { top: [_title("sensors", "7")] };
    case "npu":
        return { top: [_title("npu", "8")] };
    }
    return { top: [] };
}

// THE DOTS' SCALE (round 4, feedback/ltop.md "Chart can vary in profile"): a dot / block column is a WHOLE number of samples
// (`group`), or a sample a whole number of columns (`per`), and that number comes from the span (the wheel's zoom) ALONE.
// Round 3 took it from the span over the graph's columns, so a width change (the per-core graphs coming or going) flipped
// `floor(span / cols)` and the same history came out as another profile; now a width change only shows more or less of
// the same columns (btop's graphs: a column a sample, a narrower graph shows less). `DOT_COLS` columns cover the span; the
// default span (graphSeconds 120) is one sample a column.
const DOT_COLS = 160;
// the widest a dots graph is asked to fill (a ~1600 px graph at a 2.5 px pitch)
const DOT_MAX_COLS = 640;
function dotScale(span) {
    const s = Math.max(1, span);
    if (s >= DOT_COLS)
        return { group: Math.max(1, Math.round(s / DOT_COLS)), per: 1 };
    return { group: 1, per: Math.max(1, Math.round(DOT_COLS / s)) };
}

// How many samples a graph asks the history for: its span (the wheel's zoom), never its width in pixels (a graph narrower
// than its span would stop part-way across; round 1's boxes passed their width, which its popup ignored: a trap kept shut).
// Dots and blocks draw as many columns as the width holds at the span's scale (dotScale), so they ask for what the widest
// graph can show, plus one group (a group pinned to the samples' count starts part-way).
function seriesSpan(span, symbol) {
    if (symbol !== "dots" && symbol !== "blocks")
        return span;
    const d = dotScale(span);
    return Math.max(span, Math.ceil(DOT_MAX_COLS / d.per) * d.group + d.group);
}

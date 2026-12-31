.pragma library
.import "SceneGeometry.js" as Base

// =============================================================================
// SoloGeometry.js -- the board of a machine whose graphics are in the processor: SceneGeometry's board without the card.
//
// It is SceneGeometry's own json() with the difference applied to it, so a part that moves there moves here: the card, its slot and latch, its HDMI plug and the
// copper that only the card uses are gone, and the board is cut shorter at the back by SHIFT, the RAM and the back edge's lane coming forward with the edge.
// What takes the card's place:
//   - the zone's -z stub carries the memory's lanes, a pair to each stick, where the PCIe lanes ran to the slot;
//   - the zone's -x stub runs round the back edge to an M.2 drive, a picture like the RAM's sockets;
//   - the CPU's row of displays has a fourth, the graphics' load, in the light of the package's graphics tile, with the graphics' own name beside it.
// One hologram stands on it, the CPU's (HOLOS), and it is as wide as its board is at the other one's scale (WIDTH).
//
// It has no CARD, SLOT, LATCH, BRACKET or HDMI and no gpuHolo anchor: a reader that needs one asks first (IsoCamera.js, PopupLayout.js). Its shaders
// are the same templates with this geometry (tools/dev/board_gen/scenes/silicon_solo.js), its mask is silkscreen_solo.png.
// =============================================================================

var SHIFT = 27.0;            // mm the back edge and all that stands along it come forward

// ---- the traces' own arithmetic ----
function _cum(pts) {
    var c = [0];
    for (var i = 0; i + 1 < pts.length; i++)
        c.push(c[i] + Math.sqrt(Math.pow(pts[i + 1][0] - pts[i][0], 2) + Math.pow(pts[i + 1][1] - pts[i][1], 2)));
    return c;
}

// a trace of the package's own traffic: `s0` the flow's coordinate where it starts, `d0` the power-on sweep's distance there (SceneGeometry: THE FLOW)
function _trace(name, pts, width, blend, s0, d0) {
    var c = _cum(pts);
    return { name: name, kind: "signal", width: width, from: "cpu", blend: blend, pts: pts, length: c[c.length - 1], role: "cpu", fromPack: d0, ch: Base.FLOW_CH.cpu,
             s: c.map(function (a) { return s0 + a; }), soft: [], fade: { kind: 0, a: 0, b: 1 }, hand: { a: 1e4, b: 1e4 + 1 }, disp: { m0: 1e4, m1: 1e4 + 1 }, g: null };
}

function _shiftParts(parts, dz) {
    parts.forEach(function (p) {
        p.min[2] += dz;
        p.max[2] += dz;
        (p.foot || []).forEach(function (r) {
            r[1] += dz;
            r[3] += dz;
        });
    });
}

function build() {
    var G = JSON.parse(Base.json()), MAT = G.MAT, Z = G.ZONE, ZH = Z.half;
    G.BOARD.z0 += SHIFT;
    G.BOUNDS.min[2] += SHIFT;

    // ---- what goes with the card ----
    ["CARD", "SLOT", "LATCH", "BRACKET", "HDMI"].forEach(function (k) { delete G[k]; });
    delete G.ANCHORS.gpuHolo;
    G.PARTS = G.PARTS.filter(function (p) {
        return p.group !== "card" && p.group !== "hdmi" && ["slot", "latch", "mlccSlot"].indexOf(p.name) < 0;
    });
    G.PARTS[0].min[2] = G.BOARD.z0;                    // the board itself

    // ---- the RAM stands along the back edge ----
    var R = G.RAM;
    ["z0", "zFront", "wallZ1"].forEach(function (k) { R[k] += SHIFT; });
    R.chip.z = R.chip.z.map(function (z) { return z + SHIFT; });
    [R.spd, R.pmic, R.caps.a, R.caps.b].forEach(function (o) { o.z += SHIFT; });
    _shiftParts(G.PARTS.filter(function (p) { return p.cluster === "ram"; }), SHIFT);

    // ---- the displays: the CPU's row moves clear of the memory's lanes and grows by the graphics' load; the RAM's stands beside its sticks ----
    var row = -45.0, rowZ = G.SEG7[4].z, step = G.SEG7[5].x - G.SEG7[4].x;
    G.SEG7 = G.SEG7.map(function (d, i) {
        if (d.key === "ram") {
            d.x = -18.0;
            d.z = -49.0;
        } else if (i >= 4) {
            d.x = row + (i - 4) * step;
        }
        return d;
    });
    G.SEG7.push({ name: "segGpu", key: "gpuLoad", cells: 3, colon: false, colour: "graphics", x: row + 3 * step, z: rowZ, label: { text: "GPU %", size: 2.4 } });
    G.SEG7.forEach(Base.segDisplay);
    G.PARTS = G.PARTS.filter(function (p) { return p.mat !== MAT.DISPLAY; });
    var at = G.PARTS.map(function (p) { return p.name; }).indexOf("dipLever") + 1;
    G.SEG7.forEach(function (d, i) {
        G.PARTS.splice(at + i, 0, Base.B(d.name, MAT.DISPLAY, "board", [d.body[0], 0, d.body[1]], [d.body[2], G.SEG.h, d.body[3]], { idx: i, empty: true }));
    });

    // ---- the M.2 drive in the back right corner: a connector, the stick held level in it by a screw at its far end, two flash chips and the controller ----
    var M = G.M2 = { x0: 18.0, z0: -53.0, conn: 4.6, len: 38.0, w: 22.0, y0: 2.2, y1: 3.0 };
    var mz1 = M.z0 + M.w, mcz = M.z0 + M.w / 2, mx0 = M.x0 + M.conn - 1.2, mx1 = mx0 + M.len;
    var opt = { bake: true, cluster: "m2", cast: false, empty: true }, on = { bake: true, cluster: "m2", cast: false, ao: false };
    G.PARTS.push(Base.B("m2Conn", MAT.CONNECTOR, "board", [M.x0, 0, M.z0 - 0.8], [M.x0 + M.conn, 4.0, mz1 + 0.8], opt));
    G.PARTS.push(Base.B("m2Post", MAT.SCREW, "board", [mx1 - 2.6, 0, mcz - 2.2], [mx1 + 1.8, M.y0, mcz + 2.2], { bake: true, cluster: "m2", cast: false, shape: "cylY" }));
    G.PARTS.push(Base.B("m2Pcb", MAT.GPU_SUBSTRATE, "board", [mx0, M.y0, M.z0], [mx1, M.y1, mz1], { bake: true, cluster: "m2", aoFloat: true }));
    G.PARTS.push(Base.B("m2Screw", MAT.SCREW, "board", [mx1 - 2.0, M.y1, mcz - 1.6], [mx1 + 1.2, M.y1 + 0.7, mcz + 1.6], { bake: true, cluster: "m2", cast: false, ao: false, shape: "cylY" }));
    G.PARTS.push(Base.B("m2Ctrl", MAT.GDDR, "board", [mx0 + 3.4, M.y1, M.z0 + 2.2], [mx0 + 11.4, M.y1 + 0.9, M.z0 + 10.2], on));
    G.PARTS.push(Base.B("m2Cache", MAT.GDDR, "board", [mx0 + 3.4, M.y1, M.z0 + 12.4], [mx0 + 11.4, M.y1 + 0.9, mz1 - 2.2], on));
    G.PARTS.push(Base.ROW("m2Flash", MAT.GDDR, "board", [mx0 + 13.2, M.y1, M.z0 + 4.0], [9.4, 1.1, 14.0], [10.6, 0], [2, 1], on));

    // ---- the traces ----
    var by = {};
    G.TRACES.forEach(function (t) { by[t.name] = t; });
    var keep = ["stubPx", "stubNx", "stubPz", "stubNz", "packCpu", "jackPack", "cpuFrontStem", "cpuFront"].map(function (n) { return by[n]; });
    // the way of a card's picture to the display is nobody's here
    keep.forEach(function (t) {
        t.g = null;
        t.disp = { m0: 1e4, m1: 1e4 + 1 };
    });
    var E0 = by.stubNz.s[1], D0 = by.cpuFront.fromPack;             // the zone's edge, on the flow and on the sweep
    var edge = Z.cz - ZH;
    var lanes = [-7.0, -5.4, 5.4, 7.0].map(function (off, i) {      // a pair to each stick: they end under it
        var fan = Base.fanLane(Z.cx, edge, 0, -1, 13, off, 2.2, 0.8, 12);
        return _trace("mem" + i, fan.concat([[Z.cx + off, R.zFront + R.stick.depth - 4.0]]), 0.8, "mem", E0, D0);
    });
    // the back edge's lane: out of the -x stub round a bend of 3 mm, along the left and the back edge, and down into the drive's connector
    var EX = Base.EDGE_X, TZ = Base.TOP_Z + SHIFT, r = 3.0, tr = Base.TURN_R, dx = M.x0 - 6.0;
    var pts = Base.arcPts(EX + r, Z.cz - r, r, 90, 180, 10).map(function (p, i) { return [p[0], p[1], 2.2 - 1.4 * Base.sm5(i / 10)]; });
    pts.push([EX, TZ + tr]);
    pts = pts.concat(Base.arcPts(EX + tr, TZ + tr, tr, 180, 270, 6).slice(1), Base.arcPts(dx - tr, TZ + tr, tr, 270, 360, 6),
                     Base.arcPts(dx + tr, mcz - tr, tr, 180, 90, 6), [[M.x0 + 2.0, mcz]]);
    G.TRACES = keep.slice(0, 6).concat(lanes, [_trace("cpuOut", pts, 0.8, undefined, E0, D0)], keep.slice(6));

    // ---- the silkscreen ----
    var gone = ["GPU", "PCIe x16", "RAM GB", "GHZ", "LOAD %", "TEMP \u00b0C"];
    G.LABELS = G.LABELS.filter(function (l) { return gone.indexOf(l.text) < 0; });
    G.LABELS.push({ text: "M.2", x: 53.0, z: -27.0, size: 2.8, rot: 0 });
    G.SEG7.slice(3).forEach(function (d) {
        G.LABELS.push({ text: d.label.text, x: d.label.x, z: d.label.z, size: d.label.size, rot: 0, data: true });
    });
    G.PRINTS.forEach(function (p) {
        if (p.key === "gpu") {
            p.x = 30.0;
            p.z = rowZ + 4.2;
            p.w = 28.0;
        }
    });

    G.HOLOS = ["cpuHolo"];
    G.MASK = "silkscreen_solo";
    // as many px a mm as the other board has at its width (the camera's margins are 14 px a side)
    var span = function (B) { return B.x1 - B.x0 + B.z1 - B.z0; };
    G.WIDTH = Math.round(28 + (Base.WIDTH - 28) * span(G.BOARD) / span(Base.BOARD));
    return G;
}

function json() {
    return JSON.stringify(build());
}

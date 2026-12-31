.pragma library
.import "../../common/locale/Names.js" as Names

// =============================================================================
// PhoneDesign.js -- a phone somebody drew (mockups/phone.qml): the few things a person can say about a phone, and the whole table
// BodyGeometry.js wants (one of its SKINS) worked out from them.
//
// A DESIGN is one flat object, an entry of config/phones.json. Lengths are millimetres. What a person reads off a phone is what is
// written, never a coordinate: a key is so far from the head, a camera so far in from its side, a lens so wide across. So one
// value can change without the others having to follow, and every combination is a phone: what does not fit is made smaller or
// moved until it does (table(), below), never refused.
//
//   FIELDS                 what a design may say, in ConfigCheck.js's grammar (its defaults are the phone `generic`)
//   table(design)          the table of it, as an entry of SKINS (a design that Check.read(FIELDS, ...) filled in)
//   heightFor(design, a)   how long the body is whose screen is `a` times as long as it is wide
//   norm(name)             a name as two spellings of it meet (tools/bridge/bridgelib/merge.py's norm)
//   keyFor(phones, dev, devices)   the design a phone wears: the one drawn under its own name; else the one its `skin` in
//                          bridge.jsonc names; "" for none
//
// table() goes to two readers: the shader (BodyGeometry.layout) and the painter of the pictures (tools/bridge/make_decor.py
// `plain`, through tools/bridge/phone_decor.py), so both always speak of the same phone. The back is `plain`'s: one sheet, ONE bump,
// up to three cameras that stand proud of it (the shader's own limit), a lamp and a microphone.
// =============================================================================

var LAYOUTS = ["pill", "square", "circle", "bar", "lenses"];
var SIDES = ["usual", "left", "middle", "right"];
var FINISHES = ["frosted", "glossy", "metal"];
var BUMPS = ["darker", "same", "frame", "black", "own"];

var _HEX = { re: "^#[0-9A-Fa-f]{6}$", words: "a colour, \"#RRGGBB\"" };

var FIELDS = {
    // the body
    width: ["num", 71.5, 60, 85],
    height: ["num", 154, 120, 180],
    thick: ["num", 8.3, 5, 14],
    corner: ["num", 9.6, 0.6, 16],
    edge: ["num", 0.9, 0.3, 3],
    borderSide: ["num", 2, 1, 8],
    borderEnd: ["num", 2, 1, 22],
    // its paint
    frameColor: ["text", "#858A91", _HEX],
    backColor: ["text", "#5E6670", _HEX],
    finish: ["word", "frosted", FINISHES],
    // the cameras
    layout: ["word", "pill", LAYOUTS],
    lenses: ["int", 2, 1, 3],
    lensSize: ["num", 14.6, 6, 22],
    lensGap: ["num", 2.6, 0.4, 10],
    lensHeight: ["num", 0.7, 0.2, 3],
    cameraSide: ["word", "usual", SIDES],
    cameraIn: ["num", 5.4, 1, 30],
    cameraDown: ["num", 5.4, 1, 60],
    // the bump they stand on
    bumpMargin: ["num", 2.5, 0.6, 9],
    bumpCorner: ["num", 10, 0.5, 25],
    bumpHeight: ["num", 1.3, 0.2, 4],
    barWide: ["num", 100, 40, 100],
    bumpLook: ["word", "darker", BUMPS],
    bumpColor: ["text", "#30343A", _HEX],
    lamp: ["bool", true],
    lampX: ["num", 0, -60, 60],
    lampY: ["num", 0, -60, 60],
    // the keys: how far below the head one begins, and how long it is
    volume: ["word", "one", ["one", "two", "none"]],
    volumeSide: ["word", "right", ["right", "left"]],
    volumeAt: ["num", 27, 5, 120],
    volumeLong: ["num", 17, 8, 40],
    powerSide: ["word", "right", ["right", "left"]],
    powerAt: ["num", 50.5, 5, 120],
    powerLong: ["num", 10, 4, 25],
    extra: ["word", "none", ["none", "left", "right"]],
    extraAt: ["num", 18, 5, 140],
    extraLong: ["num", 6, 3, 20],
    // the holes
    antennas: ["bool", true],
    sim: ["word", "bottom", ["bottom", "left", "right", "none"]],
    jack: ["word", "none", ["none", "top", "bottom"]]
};

var PILL = 5;                   // BodyGeometry.js KEY_PILL
var LAMP = 1.9;                 // a lamp's radius, where there is room for it
var BLACK = [0.022, 0.023, 0.028];

// What a back is made of, as make_decor.py paints it: how rough, metal or not, no glass over it, an anodised tooth.
var FINISH = {
    frosted: { rough: 0.46, metal: 0, bare: 0, tooth: 0 },
    glossy: { rough: 0.1, metal: 0, bare: 0, tooth: 0 },
    metal: { rough: 0.52, metal: 1, bare: 1, tooth: 0.018 }
};

function _r(v) {
    return Math.round(v * 1000) / 1000;
}

function _clamp(v, lo, hi) {
    return Math.max(lo, Math.min(Math.max(lo, hi), v));
}

function _rgb(hex) {
    return [1, 3, 5].map(i => _r(parseInt(hex.substring(i, i + 2), 16) / 255));
}

function _shade(c, k) {
    return c.map(v => _r(Math.min(1, v * k)));
}

function heightFor(d, aspect) {
    const f = FIELDS.height;
    return Math.round(_clamp((d.width - 2 * d.borderSide) * aspect + 2 * d.borderEnd, f[2], f[3]) * 10) / 10;
}

// The cameras round their own middle: [x, y] of each lens, the half extents of the bump round them, and where inside it a lamp and
// a microphone have room ([x, y, radius] and [x, y]; null: they go beside it). `s` is the lens' width, the gap, the margin.
function _group(d, s, wide) {
    const n = d.lenses, r = s.size / 2, p = s.size + s.gap;
    if (d.layout === "square") {
        if (n === 1)
            return { at: [[0, 0]], hw: r + s.margin, hh: r + s.margin, lamp: null, mic: null };
        const h = p / 2 + r + s.margin, room = h - 1.2 - r - 0.8, x = p / 2;
        const lr = Math.min(LAMP, room / 2);
        const y = r + 0.8 + room / 2;
        return {
            at: n === 2 ? [[-x, -x], [-x, x]] : [[-x, -x], [-x, x], [x, 0]], hw: h, hh: h,
            lamp: n === 2 ? [x, -x, LAMP] : (lr >= 0.8 ? [x, -y, lr] : null),
            mic: n === 2 ? [x, -x + 5.6] : (lr >= 0.8 ? [x, y] : null)
        };
    }
    if (d.layout === "circle") {
        if (n === 1)
            return { at: [[0, 0]], hw: r + s.margin, hh: r + s.margin, lamp: null, mic: null };
        if (n === 2) {
            const R = p / 2 + r + s.margin, clear = r + LAMP + 0.6;
            const x0 = clear > p / 2 ? Math.sqrt(clear * clear - p * p / 4) : 0, x1 = R - 1.2 - LAMP;
            const x = (x0 + x1) / 2;
            return { at: [[0, -p / 2], [0, p / 2]], hw: R, hh: R, lamp: x1 >= x0 ? [x, 0, LAMP] : null, mic: x1 >= x0 ? [-x, 0] : null };
        }
        const c = p / Math.sqrt(3), R = c + r + s.margin, lr = Math.min(LAMP, c - r - 0.6);
        return { at: [[0, -c], [-p / 2, c / 2], [p / 2, c / 2]], hw: R, hh: R, lamp: lr >= 0.8 ? [0, 0, lr] : null, mic: null };
    }
    if (d.layout === "bar") {
        // the lamp stands in the row after the lenses, when the bar is long enough for it
        const row = n * p - s.gap, tail = 3 + 2 * LAMP;
        const hw = Math.max(row / 2 + s.margin, wide / 2), hh = r + s.margin;
        const fits = d.lamp && row + tail + 2 * s.margin <= 2 * hw + 0.001 && LAMP + 1 <= hh;
        const x0 = -(row + (fits ? tail : 0)) / 2, xl = x0 + row + 3 + LAMP;
        const at = [];
        for (let i = 0; i < n; i++)
            at.push([x0 + r + i * p, 0]);
        return { at: at, hw: hw, hh: hh, lamp: fits ? [xl, 0, LAMP] : null, mic: fits && hh >= 6.4 ? [xl, 5.4] : null };
    }
    // a pill, or no bump at all: one under the other
    const m = d.layout === "lenses" ? 0 : s.margin;
    const at = [];
    for (let i = 0; i < n; i++)
        at.push([0, (i - (n - 1) / 2) * p]);
    return { at: at, hw: r + m, hh: (n * p - s.gap) / 2 + m, lamp: null, mic: null };
}

function _camera(d, w, h, edge) {
    const rim = edge + 0.6;                      // nothing stands on the frame's own rounded edge
    const maxW = w - 2 * rim, maxH = h - 2 * rim;
    // too large for this back: everything of the camera smaller, in one measure
    let k = 1;
    let g = null;
    for (let i = 0; i < 40; i++) {
        g = _group(d, { size: d.lensSize * k, gap: d.lensGap * k, margin: d.bumpMargin * k }, Math.min(maxW, w * d.barWide / 100));
        if (2 * g.hw <= maxW + 0.001 && 2 * g.hh <= maxH + 0.001)
            break;
        k *= 0.96;
    }
    const lensR = d.lensSize * k / 2;
    const loose = d.layout === "lenses";
    const round = Math.min(g.hw, g.hh);
    const corner = d.layout === "square" || d.layout === "bar" ? Math.min(d.bumpCorner, round) : round;
    // where it stands: so far in from its side and from the head
    const side = d.cameraSide === "usual" ? (d.layout === "circle" || d.layout === "bar" ? "middle" : "left") : d.cameraSide;
    const limX = w / 2 - rim - g.hw, limY = h / 2 - rim - g.hh;
    let cx = side === "middle" ? 0 : _clamp(w / 2 - d.cameraIn - g.hw, 0, limX) * (side === "left" ? -1 : 1);
    let cy = _clamp(d.cameraDown + g.hh - h / 2, -limY, limY);
    // the body's own round corner: a bump's corner inside it, or the bump is moved in until it is
    for (let i = 0; i < 200; i++) {
        const ax = Math.abs(cx) + g.hw - corner - (w / 2 - d.corner), ay = Math.abs(cy) + g.hh - corner - (h / 2 - d.corner);
        if (ax <= 0 || ay <= 0 || Math.hypot(ax, ay) + corner <= d.corner - rim)
            break;
        cx -= Math.sign(cx) * Math.min(0.1, Math.abs(cx));
        cy -= Math.sign(cy) * Math.min(0.1, Math.abs(cy));
    }
    const lenses = g.at.map(a => ({ x: _r(cx + a[0]), y: _r(cy + a[1]), r: _r(lensR), glass: _r(lensR * 0.863) }));
    const box = { x0: cx - g.hw, y0: cy - g.hh, x1: cx + g.hw, y1: cy + g.hh };
    // the lamp: in the bump, or beside it at the first lens' height (under it when neither side has the room)
    let flash = null, mic = null;
    if (d.lamp) {
        let L = g.lamp ? [cx + g.lamp[0], cy + g.lamp[1], g.lamp[2]] : null;
        let M = g.mic ? [cx + g.mic[0], cy + g.mic[1]] : null;
        if (!L) {
            const out = 6.15, need = out + LAMP + rim;
            if (cx <= 0 ? w / 2 - box.x1 >= need : w / 2 + box.x0 < need && w / 2 - box.x1 >= need)
                L = [box.x1 + out, lenses[0].y, LAMP];
            else if (w / 2 + box.x0 >= need)
                L = [box.x0 - out, lenses[0].y, LAMP];
            else
                L = [Math.min(box.x1, w / 2 - rim) - LAMP - 3, box.y1 + 4.5, LAMP];
            M = [L[0], L[1] + 5.6];
        }
        const mx = w / 2 - rim - 0.4 - L[2], my = h / 2 - rim - 0.4 - L[2];
        const at = [_clamp(L[0] + d.lampX, -mx, mx), _clamp(L[1] + d.lampY, -my, my)];
        flash = { x: _r(at[0]), y: _r(at[1]), r: _r(L[2]) };
        if (M)
            mic = { x: _r(_clamp(M[0] + at[0] - L[0], -mx, mx)), y: _r(_clamp(M[1] + at[1] - L[1], -my, my)), r: 0.4 };
    }
    // No bump: the shader raises its lenses only from one, so a sliver of it stays hidden under the first lens.
    const bump = loose ? { x0: lenses[0].x - 1, y0: lenses[0].y - 1, x1: lenses[0].x + 1, y1: lenses[0].y + 1, r: 1, h: 0.05, edge: 0.02 }
                       : { x0: box.x0, y0: box.y0, x1: box.x1, y1: box.y1, r: corner, h: d.bumpHeight, edge: Math.min(1, d.bumpHeight * 0.77, corner) };
    for (const p in bump)
        bump[p] = _r(bump[p]);
    return { bump: bump, lenses: lenses, flash: flash, mic: mic };
}

// The keys of one side do not lie over one another, nor on the round corner: each takes the nearest free place to the one asked for,
// the volume first. A key that finds none at all is left out.
function _keys(d, h, hz) {
    const want = [];
    if (d.volume !== "none")
        want.push({ id: "volume", side: d.volumeSide === "left" ? -1 : 1, at: d.volumeAt, len: d.volumeLong });
    want.push({ id: "power", side: d.powerSide === "left" ? -1 : 1, at: d.powerAt, len: d.powerLong });
    if (d.extra !== "none")
        want.push({ id: "action", side: d.extra === "left" ? -1 : 1, at: d.extraAt, len: d.extraLong });
    const lo = d.corner * 0.8 + 2, hi = h - lo, gap = 1.6, taken = [], out = [];
    for (const k of want) {
        const others = taken.filter(t => t.side === k.side);
        const free = a => a >= lo - 1e-6 && a + k.len <= hi + 1e-6 && others.every(t => a >= t.at + t.len + gap - 1e-6 || a + k.len <= t.at - gap + 1e-6);
        const places = [_clamp(k.at, lo, hi - k.len)].concat(...others.map(t => [t.at + t.len + gap, t.at - gap - k.len])).filter(free);
        if (places.length === 0)
            continue;
        k.at = places.reduce((a, b) => Math.abs(b - k.at) < Math.abs(a - k.at) ? b : a);
        taken.push(k);
        const y0 = k.at - h / 2, y1 = y0 + k.len;
        if (k.id === "volume" && d.volume === "two") {
            const half = (k.len - 1.6) / 2;
            out.push({ id: "volup", side: k.side, y0: _r(y0), y1: _r(y0 + half), kind: PILL, hz: hz });
            out.push({ id: "voldown", side: k.side, y0: _r(y1 - half), y1: _r(y1), kind: PILL, hz: hz });
        } else if (k.id === "volume") {
            out.push({ id: "volume", press: ["volup", "voldown"], side: k.side, y0: _r(y0), y1: _r(y1), kind: PILL, hz: hz });
        } else {
            out.push({ id: k.id, side: k.side, y0: _r(y0), y1: _r(y1), kind: PILL, hz: hz });
        }
    }
    return out;
}

// What the four walls carry. A side wall runs down from the head, an end wall across as the front is seen; what has no room between
// what is there already and the round corner is left out.
function _walls(d, w, h, keys) {
    const walls = { right: [], left: [], top: [], bottom: [] };
    const span = { right: h / 2 - d.corner * 0.8 - 1.5, left: h / 2 - d.corner * 0.8 - 1.5, top: w / 2 - d.corner * 0.8 - 1.5, bottom: w / 2 - d.corner * 0.8 - 1.5 };
    const used = { right: [], left: [], top: [], bottom: [] };
    function put(wall, part, a, b) {
        if (a < -span[wall] || b > span[wall] || used[wall].some(u => a < u[1] + 0.8 && b > u[0] - 0.8))
            return false;
        used[wall].push([a, b]);
        walls[wall].push(part);
        return true;
    }
    for (const k of keys)
        put(k.side < 0 ? "left" : "right", { kind: "rocker", a: k.y0, b: k.y1, hz: k.hz }, k.y0, k.y1);
    put("bottom", { kind: "usb", at: 0, w: 9 }, -4.5, 4.5);
    if (d.jack !== "none")
        put(d.jack, { kind: "jack", at: d.jack === "top" ? 16 : -16 }, d.jack === "top" ? 13.6 : -18.4, d.jack === "top" ? 18.4 : -13.6);
    if (d.sim !== "none") {
        const tray = 13.5;
        if (d.sim === "bottom") {
            // (a headphone socket in its place: the tray goes to the head)
            if (!put("bottom", { kind: "sim", a: -25, b: -11.5 }, -25, -11.5))
                put("top", { kind: "sim", a: -17, b: -3.5 }, -17, -3.5);
        } else {
            // the first free place down from the camera's height
            for (let a = _r(-h / 2 + 32); a < h / 2 - 32; a += 2)
                if (put(d.sim, { kind: "sim", a: _r(a), b: _r(a + tray) }, a, a + tray))
                    break;
        }
    }
    put("bottom", { kind: "mic", at: 8.6 }, 8, 9.2);
    put("top", { kind: "mic", at: 12 }, 11.4, 12.6) || put("top", { kind: "mic", at: -9 }, -9.6, -8.4);
    const end = Math.min(23.5, Math.floor(span.bottom * 2) / 2);
    if (end - 12.5 >= 4)
        put("bottom", { kind: "grille", a: 12.5, b: end, n: Math.max(2, Math.round((end - 12.5) / 2.2)) }, 12.5, end);
    if (d.antennas) {
        for (const wall of ["right", "left"])
            for (const at of [-(h / 2 - 15), h / 2 - 15])
                put(wall, { kind: "antenna", at: _r(at) }, at - 0.4, at + 0.4);
        const x = _r(w / 2 - 14.75);
        for (const at of [-x, x])
            put("top", { kind: "antenna", at: at }, at - 0.4, at + 0.4);
    }
    for (const wall in walls)
        walls[wall].sort((a, b) => (a.a !== undefined ? a.a : a.at) - (b.a !== undefined ? b.a : b.at));
    return walls;
}

function table(d) {
    const w = d.width, h = d.height, t = d.thick;
    const edge = _r(Math.min(d.edge, t / 2 - 1.2, d.corner));
    const corner = Math.max(d.corner, edge);
    const frame = _rgb(d.frameColor), back = _rgb(d.backColor);
    const hz = _r(Math.min(1.15, t * 0.14));
    const lip = _r(Math.min(0.85, Math.min(d.borderSide, d.borderEnd) - 0.3));
    const cam = _camera(d, w, h, edge);
    const keys = _keys(d, h, hz);
    const finish = FINISH[d.finish];
    const glass = { rough: 0.16, metal: 0, bare: 0 }, metal = { rough: 0.4, metal: 1, bare: 1 };
    const own = d.finish === "metal" ? metal : glass;
    const bump = d.bumpLook === "frame" ? Object.assign({ rgb: frame }, metal)
        : d.bumpLook === "black" ? { rgb: BLACK, rough: 0.08, metal: 0, bare: 0 }
        : d.bumpLook === "same" ? { rgb: back, rough: finish.rough, metal: finish.metal, bare: finish.bare }
        : Object.assign({ rgb: d.bumpLook === "own" ? _rgb(d.bumpColor) : _shade(back, 0.8) }, own);
    return {
        w: w, h: h, t: t, corner: corner, edge: edge,
        // the display's corner is the outline's, less how far in it lies
        display: { w: _r(w - 2 * d.borderSide), h: _r(h - 2 * d.borderEnd), r: _r(Math.max(0.4, corner - Math.max(d.borderSide, d.borderEnd))) },
        lip: lip, slit: { w: 11, h: 0.3 },
        sheet: { x0: _r(-w / 2 + 5.45), y0: _r(-h / 2 + 49), x1: _r(w / 2 - 5.45), y1: _r(h / 2 - 5.4), r: 5 },
        keyProud: 0.4,
        back: {
            kind: "plain", finish: finish, bump: bump,
            plateau: cam.bump, ringH: d.lensHeight, ringEdge: _r(Math.min(0.6, d.lensHeight * 0.86)),
            lenses: cam.lenses, flash: cam.flash, mic: cam.mic, screws: []
        },
        keys: keys, walls: _walls(d, w, h, keys), port: { x: 0, w: 9 },
        frame: frame, backBase: back, bezel: BLACK, accent: frame
    };
}

function norm(name) {
    return Names.words(name).join("");
}

function keyFor(phones, dev, devices) {
    if (!dev || !phones)
        return "";
    const said = devices ? (devices[dev.key] || devices[dev.name] || {}).skin : "";
    for (const want of [norm(dev.name), norm(said)])
        if (want !== "")
            for (const k in phones)
                if (norm(k) === want)
                    return k;
    return "";
}

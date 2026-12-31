#!/usr/bin/env node
// A phone somebody drew (modules/bridge/body/PhoneDesign.js): the default one is `generic`, EVERY combination of the values is a body that can be
// drawn (random designs, always the same ones), which design a device wears, and the editor's rows are the values' own limits.
//
//   node tools/dev/phone_design_cases.js            last line: PHONE-DESIGN RESULT PASS|FAIL
//   ARM=all node tools/dev/phone_design_cases.js    each fault below, put into a copy of the text; the named case must go red
"use strict";
const fs = require("fs"), path = require("path");
const ROOT = path.join(__dirname, "..", "..");
const { Check } = require("./config_node.js");
const DESIGN = "modules/bridge/body/PhoneDesign.js", MOCKUP = "mockups/phone.qml";

const ARMS = [
    { name: "nocorner", file: DESIGN, from: "Math.hypot(ax, ay) + corner <= d.corner - rim", to: "true", red: "the bump lies inside the outline" },
    { name: "noshrink", file: DESIGN, from: "k *= 0.96;", to: "k *= 1;", red: "the bump lies inside the outline" },
    { name: "overkeys", file: DESIGN, from: "const others = taken.filter(t => t.side === k.side);", to: "const others = [];", red: "no two keys of a side touch" },
    { name: "walls", file: DESIGN, from: "|| used[wall].some(u => a < u[1] + 0.8 && b > u[0] - 0.8)", to: "", red: "nothing on a wall lies over another" },
    { name: "lamp", file: DESIGN, from: "[0, 0, lr] : null", to: "[0, 0, LAMP] : null", red: "the lamp is clear of the lenses" },
    { name: "drift", file: DESIGN, from: "at: n === 2 ? [[-x, -x], [-x, x]]", to: "at: n === 2 ? [[-x, -x], [-x, x + 1]]", red: "every lens stands on the bump" },
    { name: "notgeneric", file: DESIGN, from: "cameraDown: [\"num\", 5.4,", to: "cameraDown: [\"num\", 5.5,", red: "the default design is the phone `generic`" },
    { name: "order", file: DESIGN, from: "[norm(dev.name), norm(said)]", to: "[norm(said), norm(dev.name)]", red: "the design drawn under its own name wins" },
    { name: "latin", file: DESIGN, from: 'return Names.words(name).join("");', to: 'return String(name).toLowerCase().replace(/[^a-z0-9]/g, "");', red: "a name in another script is a name" },
    { name: "range", file: DESIGN, from: "lensSize: [\"num\", 14.6, 6, 22]", to: "lensSize: [\"num\", 14.6, 6, 23]", red: "the editor's rows are the values' own" }
];

function run(arm) {
    const out = [];
    const check = (name, ok, text) => out.push({ name, ok: !!ok, text: ok ? "" : String(text === undefined ? "" : text) });
    const lib = (rel, names, uses) => {
        let s = fs.readFileSync(path.join(ROOT, rel), "utf8");
        if (arm && arm.file === rel) {
            if (s.split(arm.from).length !== 2) throw new Error(`ARM ${arm.name}: its anchor is not in ${rel} once`);
            s = s.replace(arm.from, () => arm.to);
        }
        return new Function(...Object.keys(uses || {}), s.replace(/^\.(pragma|import).*$/mg, "") + `\nreturn { ${names.map(n => `${n}: ${n}`).join(", ")} };`)(...Object.values(uses || {}));
    };
    const D = lib(DESIGN, ["FIELDS", "FINISH", "table", "heightFor", "keyFor", "norm"], { Names: lib("modules/common/locale/Names.js", ["words"]) });
    const G = lib("modules/bridge/body/BodyGeometry.js", ["SKINS", "KEY_PILL", "layout", "keys", "zones"]);
    const read = o => Check.read(D.FIELDS, o).settings;

    // ---- the default ------------------------------------------------------------------------------------------------
    const gen = G.SKINS.generic, def = D.table(read({}));
    const far = [];
    (function walk(a, b, at) {
        for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) {
            const x = a[k], y = b[k], p = at + "." + k;
            if (p === ".fits" || p === ".back.finish" || p === ".back.bump") continue;
            if (x && y && typeof x === "object" && typeof y === "object") walk(x, y, p);
            else if (typeof x === "number" && typeof y === "number" ? Math.abs(x - y) > 0.004 : x !== y) far.push(`${p} ${x} ${y}`);
        }
    })(gen, def, "");
    check("the default design is the phone `generic`", far.length === 0, far.join("; "));

    // ---- every combination --------------------------------------------------------------------------------------------
    let seed = 20261229;
    const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
    const any = () => {
        const o = {};
        for (const k in D.FIELDS) {
            const f = D.FIELDS[k];
            if (rnd() < 0.25) continue;
            const end = rnd();
            if (f[0] === "num" || f[0] === "int") {
                const v = end < 0.12 ? f[2] : end > 0.88 ? f[3] : f[2] + (f[3] - f[2]) * rnd();
                o[k] = f[0] === "int" ? Math.round(v) : Math.round(v * 10) / 10;
            } else if (f[0] === "word") o[k] = f[2][Math.floor(rnd() * f[2].length)];
            else if (f[0] === "bool") o[k] = rnd() < 0.7;
        }
        if (rnd() < 0.8) o.lampX = o.lampY = 0;
        return o;
    };
    const bad = {};
    const want = (name, ok, o, why) => { bad[name] = bad[name] || []; if (!ok && bad[name].length < 2) bad[name].push(why + " " + JSON.stringify(o)); };
    const E = 0.011;
    for (let i = 0; i < 6000; i++) {
        const o = any(), d = read(o), t = D.table(d), B = t.back, P = B.plateau, W = t.w / 2, H = t.h / 2;
        want("every number is one", !/null|NaN/.test(JSON.stringify(t).replace(/"(flash|mic)":null/g, "")), o, "");
        want("the display lies inside the glass", t.display.w <= t.w - 2 + E && t.display.h <= t.h - 2 + E && t.display.w > 40 && t.display.h > 70 && t.lip > 0.2, o, JSON.stringify(t.display));
        // the bump, its round corner in the body's: the corner's farthest point from the body's own corner's middle
        const ax = Math.max(Math.abs(P.x0), Math.abs(P.x1)) - P.r - (W - t.corner), ay = Math.max(Math.abs(P.y0), Math.abs(P.y1)) - P.r - (H - t.corner);
        const nest = ax > 0 && ay > 0 ? Math.hypot(ax, ay) + P.r <= t.corner - t.edge + 0.02 : true;
        want("the bump lies inside the outline", P.x0 > -W + t.edge && P.x1 < W - t.edge && P.y0 > -H + t.edge && P.y1 < H - t.edge && P.x1 > P.x0 && P.y1 > P.y0 && nest, o, JSON.stringify(P));
        want("the bump's numbers are the shader's", P.r > 0 && P.r <= Math.min(P.x1 - P.x0, P.y1 - P.y0) / 2 + E && P.h > 0 && P.edge <= P.h && P.edge <= P.r && B.ringH > 0 && B.ringEdge <= B.ringH, o, JSON.stringify(P));
        want("as many lenses as asked for", B.lenses.length === d.lenses && B.lenses.every(l => l.r > 1 && l.glass < l.r), o, JSON.stringify(B.lenses));
        const cx = (P.x0 + P.x1) / 2, cy = (P.y0 + P.y1) / 2;
        const inBump = (x, y, r) => d.layout === "circle" ? Math.hypot(x - cx, y - cy) + r <= P.r + E : x - r >= P.x0 - E && x + r <= P.x1 + E && y - r >= P.y0 - E && y + r <= P.y1 + E;
        want("every lens stands on the bump", d.layout === "lenses" || B.lenses.every(l => inBump(l.x, l.y, l.r)), o, JSON.stringify([P, B.lenses]));
        want("a lens without a bump stands on the back", B.lenses.every(l => Math.abs(l.x) + l.r < W - t.edge && Math.abs(l.y) + l.r < H - t.edge), o, JSON.stringify(B.lenses));
        want("no two lenses touch", B.lenses.every((a, m) => B.lenses.every((b, n) => m === n || Math.hypot(a.x - b.x, a.y - b.y) > a.r + b.r)), o, JSON.stringify(B.lenses));
        want("a lamp when one is asked for", !!B.flash === d.lamp && (d.lamp || !B.mic), o, JSON.stringify(B.flash));
        if (B.flash && d.lampX === 0 && d.lampY === 0)
            want("the lamp is clear of the lenses", B.lenses.every(l => Math.hypot(l.x - B.flash.x, l.y - B.flash.y) > l.r + B.flash.r + 0.3), o, JSON.stringify([B.lenses, B.flash]));
        for (const s of [B.flash, B.mic])
            want("the lamp and the microphone are on the back", !s || (Math.abs(s.x) + s.r < W - t.edge && Math.abs(s.y) + s.r < H - t.edge), o, JSON.stringify(s));
        want("no key is lost", t.keys.length === (d.volume === "none" ? 0 : d.volume === "two" ? 2 : 1) + 1 + (d.extra === "none" ? 0 : 1) && t.keys.length <= 4, o, JSON.stringify(t.keys));
        want("a key stands on the straight of its side", t.keys.every(k => k.y0 > -H + t.corner * 0.7 && k.y1 < H - t.corner * 0.7 && k.y1 - k.y0 >= 2.9 && k.kind === G.KEY_PILL && k.hz < t.t / 2), o, JSON.stringify(t.keys));
        want("no two keys of a side touch", t.keys.every((a, m) => t.keys.every((b, n) => m === n || a.side !== b.side || a.y1 + 1 < b.y0 || b.y1 + 1 < a.y0)), o, JSON.stringify(t.keys));
        for (const wall in t.walls) {
            const spans = t.walls[wall].map(p => p.a !== undefined ? [p.a, p.b] : [p.at - (p.w || 0) / 2, p.at + (p.w || 0) / 2]);
            want("nothing on a wall lies over another", spans.every((s, n) => n === 0 || s[0] > spans[n - 1][1]), o, wall + JSON.stringify(t.walls[wall]));
            want("nothing on a wall runs round the corner", spans.every(s => Math.max(-s[0], s[1]) < (wall === "left" || wall === "right" ? H : W) - t.corner * 0.7), o, wall + JSON.stringify(t.walls[wall]));
        }
        want("the port is there", t.walls.bottom.some(p => p.kind === "usb"), o, "");
        const lay = G.layout(t, 342, 664, 1.25, { pxPerMm: 3.7, top: 30, camDist: 2000 });
        want("the stage can lay it out", G.keys(t, lay).filter(k => k[3] > 0).length === t.keys.length && [lay.plateau, lay.plateauB, ...lay.rings, Object.values(lay.plate)].every(a => a.every(Number.isFinite)) && lay.plate.w > 0 && lay.plate.h > 0, o, "");
    }
    for (const name in bad) check(name, bad[name].length === 0, bad[name].join("\n        "));

    // ---- the rest --------------------------------------------------------------------------------------------------------
    const tall = Check.read(D.FIELDS, { width: 74, borderSide: 1.5, borderEnd: 2 }).settings;
    const h = D.heightFor(tall, 20 / 9), t = D.table(Object.assign({}, tall, { height: h }));
    check("a body made for a screen has a display of its shape", Math.abs(t.display.h / t.display.w - 20 / 9) < 0.002, `${h}: ${t.display.h / t.display.w}`);
    check("a finish is what the painter knows", JSON.stringify(D.FINISH.frosted) === JSON.stringify(D.table(read({})).back.finish) && D.table(read({ finish: "metal" })).back.bump.bare === 1);
    const phones = { "Pixel 9": {}, "Blue one": {} }, dev = { key: "kdc:a", name: "PIXEL-9" };
    check("the design drawn under its own name wins", D.keyFor(phones, dev, { "PIXEL-9": { skin: "blue one" } }) === "Pixel 9", D.keyFor(phones, dev, { "PIXEL-9": { skin: "blue one" } }));
    check("bridge.jsonc can name a design for another phone", D.keyFor(phones, { key: "kdc:b", name: "Tablet" }, { "kdc:b": { skin: "Blue one" } }) === "Blue one");
    check("a name in another script is a name", ["Телефон", "我的手机", "Mi teléfono"].every((n, i, all) => D.keyFor(Object.fromEntries(all.map(k => [k, {}])), { key: "kdc:c", name: n }, {}) === n));
    check("no design for a phone nobody drew", D.keyFor(phones, { key: "kdc:b", name: "Tablet" }, {}) === "" && D.keyFor(phones, null, {}) === "" && D.keyFor({}, dev, {}) === "" && D.keyFor({ "": {} }, { key: "x", name: "" }, {}) === "");

    // ---- the editor ------------------------------------------------------------------------------------------------------
    const rows = {}, wrong = [];
    const src = fs.readFileSync(path.join(ROOT, MOCKUP), "utf8");
    for (const m of src.matchAll(/^    readonly property var \w+Rows: (\[[\s\S]*?^    \])$/gm))
        for (const r of new Function("return " + m[1])()) rows[r.prop] = r;
    for (const k in D.FIELDS) {
        const f = D.FIELDS[k], r = rows[k];
        const same = r && (f[0] === "word" ? r.val === f[2].indexOf(f[1]) && r.choices.length === f[2].length
            : r.val === f[1] && (f[0] === "num" || f[0] === "int" ? r.from === f[2] && r.to === f[3] : true));
        if (!same) wrong.push(k + (r ? "" : " (no row)"));
    }
    for (const k in rows) if (!D.FIELDS[k]) wrong.push(k + " (no such value)");
    check("the editor's rows are the values' own", wrong.length === 0, wrong.join(", "));
    return out;
}

if (process.env.ARM === "all") {
    let miss = 0;
    for (const arm of ARMS) {
        const red = run(arm).filter(c => !c.ok).map(c => c.name);
        const ok = red.includes(arm.red);
        if (!ok) miss++;
        console.log(`${ok ? "ok  " : "FAIL"} ARM ${arm.name}: ${ok ? "red as it should" : "NOT caught"} (${red.join("; ") || "nothing red"})`);
    }
    console.log(`PHONE-DESIGN ARMS RESULT ${miss ? "FAIL" : "PASS"}`);
    process.exit(miss ? 1 : 0);
}
const all = run(null);
for (const c of all) console.log(`${c.ok ? "ok  " : "FAIL"} ${c.name}${c.text ? "\n        " + c.text : ""}`);
const n = all.filter(c => !c.ok).length;
console.log(`PHONE-DESIGN RESULT ${n ? `FAIL (${n})` : "PASS"}`);
process.exit(n ? 1 : 0);

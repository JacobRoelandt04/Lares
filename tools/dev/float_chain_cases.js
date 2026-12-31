// tools/dev/float_chain_cases.js -- A FLOATING POPUP AND ITS DETAILS ARE ONE SHAPE (GooeyGeometry.js `adrift`; GooeyEngine, THE FLOATING
// POPUP): over a fullscreen window a detail is joined to its popup as it is on a bar, at every depth, and the chain is joined to nothing else.
//
//   node tools/dev/float_chain_cases.js          FLOAT_CHAIN RESULT PASS | FAIL
//   ARM=free     the chain's bodies are `free`, related to nothing at all, as they were: every "joined" case must fail
//   ARM=join     the way home fades the detail's own join with the bars' (`presence` by the body's `join`): "way home" must fail
//
// The field of a popup, its detail and the detail's detail (each out of a side of the one before, from closed to open, at the four sides) is
// asked of GooeyGeometry.fieldShape twice, once `adrift` and once as a chain with no bar near:
//   joined     the same bodies, fillets and seams, to 1e-9: the joints are those of a popup on its bar
//   alone      with bars in the chain's way the chain is drawn the same, and the bars as if there were no chain
//   way home   while the joins with the bars come in (`join` 0 .. 1) the detail's joint with its popup is whole at every step
//   strangers  two chains side by side (one closing, one opening) share no fillet and no seam
const fs = require("fs");
const path = require("path");

const ARM = process.env.ARM || "";
let src = fs.readFileSync(path.join(__dirname, "../../modules/bar/gooey/GooeyGeometry.js"), "utf8").replace(/^\.pragma library.*$/m, "");
if (ARM === "join") {
    const a = "const join = Gb.parent === H.id ? 1 : Gb.join;";
    if (src.split(a).length !== 2) {
        console.log("FLOAT_CHAIN RESULT FAIL (ARM join: its anchor is gone)");
        process.exit(1);
    }
    src = src.replace(a, "const join = Gb.join;");
}
const G = new Function(src + "\nreturn { fieldShape };")();

const P = {
    blendRadius: 20, attachDistance: 12, snapDistance: 50, stickiness: 0.75, stretchMax: 60, sideStretch: 1, settleMs: 0, flushSnap: 3,
    skyOutset: 0, maxFillets: 200, maxSeams: 200, maxTiles: 64, clip: { x0: 0, y0: 0, x1: 2560, y1: 1440 }, forceSingleTile: false
};
const field = bodies => G.fieldShape(bodies, P, {}, 16);
const round = v => typeof v === "number" ? Math.round(v * 1e9) / 1e9 : v;
const plain = (o, skip) => JSON.stringify(o, (k, v) => skip.indexOf(k) >= 0 ? undefined : round(v));
// what is drawn, less the names of the inputs
const drawn = f => ({
    bodies: f.bodies.map(b => plain(b, ["adrift", "free", "join", "id", "claims"])).sort(),
    fillets: f.fillets.map(x => plain(x, [])).sort(),
    seams: f.seams.map(x => plain(x, [])).sort()
});
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

// One detail out of `side` of `h`, `out` of its size, somewhere along that side.
function detail(id, parent, h, side, w, d, out, at) {
    const along = side === "left" || side === "right";
    const L = along ? h.y1 - h.y0 : h.x1 - h.x0;
    const c = (along ? h.y0 : h.x0) + at * (L - w);
    const e = d * out;
    const b = side === "right" ? { x0: h.x1, x1: h.x1 + e, y0: c, y1: c + w } : side === "left" ? { x0: h.x0 - e, x1: h.x0, y0: c, y1: c + w }
        : side === "bottom" ? { x0: c, x1: c + w, y0: h.y1, y1: h.y1 + e } : { x0: c, x1: c + w, y0: h.y0 - e, y1: h.y0 };
    return Object.assign(b, { id: id, parent: parent, rx: Math.min(20, e / 2), ry: 20, mobile: true, host: "bar:topR", wallJoin: "" });
}
function chain(side, o1, o2, at) {
    const p = { id: "slotA", x0: 900, y0: 500, x1: 1500, y1: 900, rx: 20, ry: 20, mobile: true, parent: "", host: "bar:topR", wallJoin: "top" };
    const out = [p];
    if (o1 > 0)
        out.push(detail("child", "slotA", p, side, 220, 260, o1, at));
    if (o1 > 0 && o2 > 0)
        out.push(detail("grandchild", "child", out[1], side, 120, 200, o2, at));
    return out;
}
const afloat = (bodies, name) => bodies.map(b => Object.assign({}, b, ARM === "free" ? { free: true } : { adrift: name || "slotA" }));

let fails = 0, checks = 0;
const tally = {};
function check(group, ok, what) {
    checks++;
    tally[group] = tally[group] || { n: 0, bad: [] };
    tally[group].n++;
    if (!ok) {
        fails++;
        tally[group].bad.push(what);
    }
}

const SIDES = ["right", "left", "bottom", "top"];
const OUTS = [0.02, 0.1, 0.35, 0.7, 1];
// bars that run through, touch and stand beside every place the chain can be
const BARS = [
    { id: "bar:topR", x0: 1000, y0: 460, x1: 1700, y1: 500, r: 20, mobile: false, parent: "" },
    { id: "bar:right", x0: 1764, y0: 0, x1: 1770, y1: 1440, r: 3, mobile: false, parent: "" }
];
for (const side of SIDES) {
    for (const at of [0, 0.5, 1]) {
        for (const o1 of OUTS) {
            for (const o2 of [0].concat(OUTS)) {
                const what = side + " at " + at + " out " + o1 + "/" + o2;
                const c = chain(side, o1, o2, at);
                const ref = field(c);
                const f = field(afloat(c));
                check("joined", ref.fillets.length > 0 && same(drawn(ref), drawn(f)), what + " fillets " + f.fillets.length + " of " + ref.fillets.length);
                const both = drawn(field(BARS.concat(afloat(c))));
                const bars = drawn(field(BARS));
                const lone = drawn(f);
                for (const k of ["bodies", "fillets", "seams"])
                    check("alone", same(both[k], bars[k].concat(lone[k]).sort()), what + " " + k);
                // (far from any bar: only the joints of the chain itself are in the field)
                for (const j of [0, 0.25, 0.5, 0.99]) {
                    const h = field(c.map(b => Object.assign({}, b, { join: j })));
                    check("way home", same(drawn(ref).fillets, drawn(h).fillets), what + " join " + j);
                }
            }
        }
    }
}
{
    const a = afloat(chain("right", 1, 1, 0.5), "slotA");
    const b = afloat(chain("left", 1, 1, 0.5).map(x => Object.assign({}, x, { id: x.id + "2", parent: x.parent ? x.parent + "2" : "" })), "slotA2")
        .map(x => Object.assign(x, { x0: x.x0 + 600, x1: x.x1 + 600 }));
    const two = drawn(field(a.concat(b))), fa = drawn(field(a)), fb = drawn(field(b));
    for (const k of ["bodies", "fillets", "seams"])
        check("strangers", same(two[k], fa[k].concat(fb[k]).sort()), k);
}
for (const g in tally)
    console.log("FLOAT_CHAIN " + g + " " + (tally[g].bad.length ? "FAIL" : "PASS") + " (" + tally[g].n + " cases" + (tally[g].bad.length ? ", " + tally[g].bad.length + " bad: " + tally[g].bad.slice(0, 3).join("; ") : "") + ")");
const need = { free: "joined", join: "way home" };
if (ARM) {
    if (!need[ARM]) {
        console.log("unknown ARM=" + ARM);
        process.exit(2);
    }
    const ok = tally[need[ARM]].bad.length > 0;
    console.log("ARM " + ARM + (ok ? ": failed as it must (" + need[ARM] + ")" : ": DID NOT FAIL -- '" + need[ARM] + "' passed"));
    process.exit(ok ? 0 : 1);
}
console.log("FLOAT_CHAIN RESULT " + (fails ? "FAIL (" + fails + " of " + checks + ")" : "PASS (" + checks + "/" + checks + ")"));
process.exit(fails ? 1 : 0);

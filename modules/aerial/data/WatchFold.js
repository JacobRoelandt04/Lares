.pragma library

// =============================================================================
// WatchFold.js -- the network watch's run (tools/aerial/lares-netwatch, docs/aerial.md "The network watch") folded into what the panel
// draws. Pure: records in, a plain view out. The service feeds it the lines it tails, the mock the lines it makes up; neither holds a rule.
//
//   fresh()            an empty fold
//   add(st, rec)       one parsed JSONL record, folded IN PLACE (the fold is the service's private state)
//   view(st, nowMs)    a plain object for the fact: { header, summary, verdict, spanStartMs, spanEndMs, layers, faults, events, samples }
//                      layers[l] = { runs: [[fromMs, toMs, "ok"|"slow"|"fail"]], n, slow, fail, lossPct, p50, p95, last }
//
// A layer's samples become RUNS of one state (a strip is a few dozen rectangles, never one per sample); a gap longer than three periods
// (a suspend, the layer off) ends a run. Latencies are kept for the percentiles: the newest MAX_VALS only.
// =============================================================================

var LAYERS = ["link", "gateway", "rdns", "pdns", "net"];
var PERIOD_MS = { link: 2000, gateway: 1000, rdns: 5000, pdns: 5000, net: 5000 };
var MAX_VALS = 1200;

function fresh() {
    var layers = {};
    for (var i = 0; i < LAYERS.length; i++)
        layers[LAYERS[i]] = { runs: [], n: 0, slow: 0, fail: 0, vals: [], last: null };
    return { header: null, summary: null, layers: layers, faults: [], open: {}, events: [], lastMs: 0 };
}

function add(st, r) {
    if (!r || typeof r !== "object")
        return;
    if (r.t === "header") {
        st.header = r;
    } else if (r.t === "s" && st.layers[r.l]) {
        var ly = st.layers[r.l], ms = r.ms, per = PERIOD_MS[r.l];
        st.lastMs = Math.max(st.lastMs, ms);
        ly.n++;
        if (r.st === "slow") ly.slow++;
        if (r.st === "fail") ly.fail++;
        if (r.v !== undefined && r.st !== "fail") {
            ly.vals.push(r.v);
            if (ly.vals.length > MAX_VALS)
                ly.vals.shift();
        }
        ly.last = { ms: ms, st: r.st, v: r.v === undefined ? null : r.v };
        var last = ly.runs.length > 0 ? ly.runs[ly.runs.length - 1] : null;
        if (last && last[2] === r.st && ms - last[1] < 3 * per)
            last[1] = ms + per;
        else
            ly.runs.push([ms, ms + per, r.st]);
        if (last && last[2] !== r.st && last[1] > ms)
            last[1] = ms;
    } else if (r.t === "fault") {
        st.lastMs = Math.max(st.lastMs, r.endMs || r.startMs || 0);
        if (r.open) {
            st.open[r.l] = { l: r.l, startMs: r.startMs, endMs: 0, kind: r.kind, ongoing: true };
        } else {
            delete st.open[r.l];
            st.faults.push({ l: r.l, startMs: r.startMs, endMs: r.endMs, kind: r.kind, ongoing: r.ongoing === true });
        }
    } else if (r.t === "event") {
        st.events.push({ ms: r.ms, kind: r.kind });
        if (st.events.length > 200)
            st.events.shift();
    } else if (r.t === "summary") {
        st.summary = r;
    }
}

function pct(vals, p) {
    if (vals.length === 0)
        return null;
    var s = vals.slice().sort(function (a, b) { return a - b; });
    return s[Math.min(s.length - 1, Math.floor(p / 100 * s.length))];
}

function view(st, nowMs) {
    var layers = {};
    for (var i = 0; i < LAYERS.length; i++) {
        var l = LAYERS[i], ly = st.layers[l];
        layers[l] = { runs: ly.runs, n: ly.n, slow: ly.slow, fail: ly.fail, lossPct: ly.n > 0 ? Math.round(1000 * ly.fail / ly.n) / 10 : 0,
                      p50: pct(ly.vals, 50), p95: pct(ly.vals, 95), last: ly.last };
    }
    var faults = st.faults.slice();
    for (var k in st.open)
        faults.push({ l: k, startMs: st.open[k].startMs, endMs: Math.max(st.lastMs, st.open[k].startMs), kind: st.open[k].kind, ongoing: true });
    faults.sort(function (a, b) { return a.startMs - b.startMs; });
    var h = st.header;
    var start = h ? h.startMs : 0;
    var end = st.summary ? st.summary.endMs : (h && h.plannedMs > 0 ? start + h.plannedMs : Math.max(nowMs, st.lastMs));
    return { header: h, summary: st.summary, verdict: st.summary ? st.summary.verdict : null, spanStartMs: start, spanEndMs: Math.max(end, start + 1),
             layers: layers, faults: faults, events: st.events, samples: st.lastMs };
}

// the band of a layer as three path strings in strip coordinates (x 0..w, y 0..h) for an ok / slow / fail Shape (a run is at least `minW` wide)
function bands(runs, from, to, w, h, minW) {
    var out = { ok: "", slow: "", fail: "" }, span = Math.max(1, to - from);
    for (var i = 0; i < runs.length; i++) {
        var r = runs[i];
        var x0 = (Math.max(r[0], from) - from) / span * w, x1 = (Math.min(r[1], to) - from) / span * w;
        if (x1 <= x0 && r[1] < from)
            continue;
        x1 = Math.max(x1, x0 + minW);
        if (x0 > w)
            continue;
        x1 = Math.min(x1, w);
        out[r[2]] += "M " + x0 + " 0 L " + x1 + " 0 L " + x1 + " " + h + " L " + x0 + " " + h + " Z ";
    }
    return out;
}

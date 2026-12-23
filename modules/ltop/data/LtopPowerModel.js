.pragma library

// =============================================================================
// LtopPowerModel.js -- ltop's TOTAL POWER (the whole machine's draw), with no Qt in it: which figure to show, and the model that
// estimates it on AC. LtopPower.qml feeds it every tick; tools/dev/ltop_power_cases.js holds it to synthetic traces.
//
// THE DECISION (`decide`), first that holds:
//   sensor     the daemon read a sensor for the whole draw (tick.power.totalW: RAPL psys, a PSU's hwmon) -- shown as it is
//   battery    the battery is discharging: its watts ARE the total (nothing else feeds the machine)
//   estimate   on AC (charging, full, "not charging", no battery) with no sensor: the model below, from the cpu's and the GPUs' watts
//              and the screen. Learned while discharging; until enough is learned, from the seeds (the source says which).
//   ""         nothing to show (no sensor, no battery figure, no cpu watts, or the estimate switched off)
//
// THE MODEL. total = base + kCpu * cpuW + kGpu * gpuW + kScreen * screen, where
//   cpuW     RAPL package watts (it already holds an Intel iGPU's "uncore": that card's watts are never added again)
//   gpuW     the discrete GPUs' own watts (a runtime-suspended card counts 0; an awake card nobody reads leaves the tick unlearnable)
//   screen   the internal panel's backlight fraction x the mean LINEAR luminance of what is on it (0..1). An OLED's draw follows the
//            light it emits: white at 15 % can draw more than black at 100 %. Without a picture the luminance is the mean seen so far.
//   base     everything else (memory, the platform, Wi-Fi, the panel's own floor, the regulators' losses that do not scale)
// kCpu / kGpu are a bit over 1 (the converters' losses on top of what the chips report).
//
// THE FIT: bounded ridge least squares with exponential forgetting, over sufficient statistics (S = sum w x x', b = sum w x y). Each
// learning sample multiplies the old ones by LAMBDA (a memory of ~MEMORY samples); the solve adds a ridge toward the seeds worth
// PRIOR_N samples of each feature's typical size, so a feature that never moved (a dGPU always asleep) keeps its seed instead of
// winding up (the plain RLS's covariance grows without bound in an unexcited direction). A coefficient outside its physical range is
// pinned at the bound and the others are solved again with it fixed. A 4 x 4 solve per sample: nothing.
//
// THE SAMPLES (`track`). The battery's power_now updates about once a second, is noisy and LAGS the load (the gauge averages).
// Both sides are smoothed on the same time constant (TAU_LONG_S, by time, not samples), and a sample is learned only when
// steady: discharging for SETTLE_S since the last status change (a plug or unplug), no step in the load for STEP_HOLD_S, the fast
// and slow means of the battery and of the load within STEADY_W / STEADY_FRAC of each other, and the screen's picture fresh.
// One learning sample every SAMPLE_EVERY_S.
// =============================================================================

var VERSION = 1;
var NAMES = ["base", "cpu", "gpu", "screen"];

// seeds before data: a laptop (base: a laptop's floor with the panel at its dimmest) and a machine with no battery (a desktop: the
// board, the fans, the drives and the PSU's loss are a lot more; it never learns, so the source says "rough")
var SEEDS = { laptop: [4.0, 1.08, 1.05, 6.0], desktop: [30.0, 1.15, 1.12, 0.0] };
var LO = [0.3, 0.6, 0.6, 0.0];
var HI = [60.0, 1.8, 1.8, 30.0];
// each feature's typical size: the prior's weight is PRIOR_N samples of a feature this big
var SCALE = [1.0, 10.0, 10.0, 0.3];

var DEFAULTS = {
    tauLongS: 30,         // the smoothing both sides share (s)
    tauShortS: 4,         // the fast mean the steadiness compares with, and the estimate's own smoothing (s)
    settleS: 90,          // after a status change, nothing is learned for this long (the gauge's average still holds the old load)
    stepHoldS: 30,        // after a load step (fast and slow means apart), nothing is learned for this long
    steadyW: 1.0,         // fast and slow within max(steadyW, steadyFrac x slow)
    steadyFrac: 0.08,
    sampleEveryS: 5,      // one learning sample this often
    lumaFreshS: 60,       // a picture older than this makes a tick unlearnable (screenContent on)
    memory: 1500,         // learning samples remembered (~2 h of steady discharge at one per 5 s)
    priorN: 40,
    learnedN: 60,         // effective samples before the estimate calls itself learned (5 min of steady discharge)
    steady: true,         // false: learn every sampled tick (an ARM)
    learnStatuses: ["discharging"]
};

function _opt(opts, k) {
    return opts && opts[k] !== undefined ? opts[k] : DEFAULTS[k];
}
function _num(v) {
    return typeof v === "number" && isFinite(v) ? v : null;
}

// ---- the model's state (what power-model.json holds) ------------------------------------------------------------------------------
function newModel(kind) {
    var k = kind === "desktop" ? "desktop" : "laptop";
    return { v: VERSION, seed: k, S: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], b: [0, 0, 0, 0], n: 0, samples: 0, learnedS: 0,
        lumaMean: 0.3, lumaN: 0 };
}

// a stored model, checked; anything unreadable is a fresh one
function fromJson(o, kind) {
    var m = newModel(kind);
    if (!o || typeof o !== "object" || o.v !== VERSION || !(o.S instanceof Array) || o.S.length !== 16 || !(o.b instanceof Array) || o.b.length !== 4)
        return m;
    for (var i = 0; i < 16; i++)
        if (_num(o.S[i]) === null)
            return m;
    for (var j = 0; j < 4; j++)
        if (_num(o.b[j]) === null)
            return m;
    m.S = o.S.slice();
    m.b = o.b.slice();
    m.n = _num(o.n) || 0;
    m.samples = _num(o.samples) || 0;
    m.learnedS = _num(o.learnedS) || 0;
    m.lumaMean = _num(o.lumaMean) !== null ? Math.min(1, Math.max(0, o.lumaMean)) : 0.3;
    m.lumaN = _num(o.lumaN) || 0;
    if (o.seed === "desktop" || o.seed === "laptop")
        m.seed = o.seed;
    return m;
}

function addSample(m, x, y, opts) {
    var lambda = 1 - 1 / _opt(opts, "memory");
    for (var i = 0; i < 16; i++)
        m.S[i] *= lambda;
    for (var j = 0; j < 4; j++) {
        m.b[j] = m.b[j] * lambda + x[j] * y;
        for (var k = 0; k < 4; k++)
            m.S[j * 4 + k] += x[j] * x[k];
    }
    m.n = m.n * lambda + 1;
    m.samples++;
    return m;
}

// Solve A t = r for the free indices (Gaussian elimination with partial pivoting); fixed ones keep their value.
function _solve(A, r, fixed, t) {
    var idx = [];
    for (var i = 0; i < 4; i++)
        if (fixed[i] === undefined)
            idx.push(i);
    var n = idx.length;
    var M = [];
    for (var a = 0; a < n; a++) {
        var row = [];
        var rhs = r[idx[a]];
        for (var f = 0; f < 4; f++)
            if (fixed[f] !== undefined)
                rhs -= A[idx[a] * 4 + f] * fixed[f];
        for (var c = 0; c < n; c++)
            row.push(A[idx[a] * 4 + idx[c]]);
        row.push(rhs);
        M.push(row);
    }
    for (var p = 0; p < n; p++) {
        var best = p;
        for (var q = p + 1; q < n; q++)
            if (Math.abs(M[q][p]) > Math.abs(M[best][p]))
                best = q;
        var tmp = M[p];
        M[p] = M[best];
        M[best] = tmp;
        if (Math.abs(M[p][p]) < 1e-12)
            return false;
        for (var s = p + 1; s < n; s++) {
            var fct = M[s][p] / M[p][p];
            for (var u = p; u <= n; u++)
                M[s][u] -= fct * M[p][u];
        }
    }
    for (var back = n - 1; back >= 0; back--) {
        var v = M[back][n];
        for (var w = back + 1; w < n; w++)
            v -= M[back][w] * t[idx[w]];
        t[idx[back]] = v / M[back][back];
    }
    for (var g = 0; g < 4; g++)
        if (fixed[g] !== undefined)
            t[g] = fixed[g];
    return true;
}

// the coefficients [base, kCpu, kGpu, kScreen]
function coeffs(m, opts) {
    var seed = SEEDS[m.seed] || SEEDS.laptop;
    var pn = _opt(opts, "priorN");
    var A = m.S.slice();
    var r = m.b.slice();
    for (var i = 0; i < 4; i++) {
        var lam = pn * SCALE[i] * SCALE[i];
        A[i * 5] += lam;
        r[i] += lam * seed[i];
    }
    var fixed = {};
    var t = seed.slice();
    for (var pass = 0; pass < 4; pass++) {
        if (!_solve(A, r, fixed, t))
            return seed.slice();
        var moved = false;
        for (var j = 0; j < 4; j++) {
            if (fixed[j] !== undefined)
                continue;
            if (t[j] < LO[j]) {
                fixed[j] = LO[j];
                moved = true;
            } else if (t[j] > HI[j]) {
                fixed[j] = HI[j];
                moved = true;
            }
        }
        if (!moved)
            break;
    }
    for (var k = 0; k < 4; k++)
        t[k] = Math.min(HI[k], Math.max(LO[k], t[k]));
    return t;
}

function predict(c, x) {
    return c[0] * x[0] + c[1] * x[1] + c[2] * x[2] + c[3] * x[3];
}

function learned(m, opts) {
    return m.n >= _opt(opts, "learnedN");
}

// ---- reading a tick ----------------------------------------------------------------------------------------------------------------
// The GPUs' own watts that are not already in the cpu's package figure. { w, unread } -- unread: an awake card with no figure.
function gpuWatts(gpus) {
    var w = 0, unread = false;
    if (!(gpus instanceof Array) && !(gpus && typeof gpus.length === "number"))
        return { w: 0, unread: false };
    for (var i = 0; i < gpus.length; i++) {
        var g = gpus[i];
        if (!g)
            continue;
        // an integrated GPU's figure is part of the package's (Intel: RAPL's uncore; an AMD APU: a small carve-out of VRAM)
        if (g.vendor === "intel" && g.bootVga === true)
            continue;
        if (g.vendor === "amd" && _num(g.vramTotal) !== null && g.vramTotal < 1.5 * 1073741824)
            continue;
        if (g.state === "asleep")
            continue;
        var v = _num(g.watts);
        if (v === null) {
            unread = true;
            continue;
        }
        w += Math.max(0, v);
    }
    return { w: w, unread: unread };
}

// What a tick says, flattened. tick: the daemon's; screen: { bl (0..1 | null), luma (0..1 | null), lumaAge (s) } from the shell.
function observe(tick, screen) {
    var t = tick || {};
    var bat = t.sensors && t.sensors.battery ? t.sensors.battery : null;
    var g = gpuWatts(t.gpus);
    var pw = t.power && typeof t.power === "object" ? t.power : null;
    var s = screen || {};
    return {
        wall: _num(t.wall),
        sensorW: pw ? _num(pw.totalW) : null,
        sensorSource: pw && typeof pw.source === "string" ? pw.source : "",
        hasBattery: !!bat,
        status: bat && typeof bat.status === "string" ? bat.status.toLowerCase() : "",
        batW: bat ? _num(bat.watts) : null,
        cpuW: t.cpu ? _num(t.cpu.watts) : null,
        gpuW: g.w,
        gpuUnread: g.unread,
        bl: _num(s.bl),
        luma: _num(s.luma),
        lumaAge: _num(s.lumaAge)
    };
}

// the screen feature: backlight x luminance (the mean seen so far without a fresh picture); 0 with no panel
function screenTerm(o, m, opts, useContent) {
    if (o.bl === null)
        return { x: 0, fresh: true };
    var fresh = useContent && o.luma !== null && o.lumaAge !== null && o.lumaAge <= _opt(opts, "lumaFreshS");
    var l = fresh ? o.luma : m.lumaMean;
    return { x: Math.max(0, Math.min(1, o.bl)) * l, fresh: !useContent || fresh };
}

// ---- the tracker: smoothing, steadiness, learning ----------------------------------------------------------------------------------
function newTracker() {
    return { t: null, status: "", statusAt: null, stepAt: null, lastSample: null, yL: null, yS: null, cL: null, cS: null, gL: null, gS: null,
        xL: null, xS: null };
}

function _ema(prev, v, dt, tau) {
    if (prev === null || tau <= 0)
        return v;
    return prev + (v - prev) * (1 - Math.exp(-dt / tau));
}
function _close(a, b, opts) {
    return Math.abs(a - b) <= Math.max(_opt(opts, "steadyW"), _opt(opts, "steadyFrac") * Math.abs(b));
}

// One tick into the tracker and (when it is a steady discharge sample) into the model. Returns { learnedNow, why } (why: the reason
// nothing was learned, for the probe). cfg: { screenContent }.
function track(tr, m, o, cfg, opts) {
    var res = { learnedNow: false, why: "" };
    if (o.wall === null)
        return (res.why = "no time", res);
    var dt = tr.t === null ? 1 : Math.max(0, (o.wall - tr.t) / 1000);
    if (tr.t !== null && (dt <= 0 || dt > 30)) {
        // a gap (a suspend, a stall, a clock step): the means start again
        tr.yL = tr.yS = tr.cL = tr.cS = tr.gL = tr.gS = tr.xL = tr.xS = null;
        tr.stepAt = o.wall;
    }
    tr.t = o.wall;
    if (o.status !== tr.status) {
        tr.status = o.status;
        tr.statusAt = o.wall;
        tr.yL = tr.yS = null;
    }
    var useContent = !cfg || cfg.screenContent !== false;
    if (useContent && o.luma !== null && o.lumaAge !== null && o.lumaAge < 1.5) {
        // a fresh picture: the running mean of what the screen shows, for the ticks with none
        var a = 1 / Math.min(200, m.lumaN + 1);
        m.lumaMean += (o.luma - m.lumaMean) * a;
        m.lumaN = Math.min(200, m.lumaN + 1);
    }
    var sc = screenTerm(o, m, opts, useContent);
    var tl = _opt(opts, "tauLongS"), ts = _opt(opts, "tauShortS");
    if (o.cpuW !== null) {
        tr.cL = _ema(tr.cL, o.cpuW, dt, tl);
        tr.cS = _ema(tr.cS, o.cpuW, dt, ts);
    }
    tr.gL = _ema(tr.gL, o.gpuW, dt, tl);
    tr.gS = _ema(tr.gS, o.gpuW, dt, ts);
    tr.xL = _ema(tr.xL, sc.x, dt, tl);
    tr.xS = _ema(tr.xS, sc.x, dt, ts);
    var discharging = o.status === "discharging";
    if (o.batW !== null) {
        var y = discharging ? Math.abs(o.batW) : o.batW;
        tr.yL = _ema(tr.yL, y, dt, tl);
        tr.yS = _ema(tr.yS, y, dt, ts);
    }
    var steadyOn = _opt(opts, "steady");
    var loadS = (tr.cS || 0) + tr.gS, loadL = (tr.cL || 0) + tr.gL;
    if (steadyOn && tr.cS !== null && !_close(loadS, loadL, opts))
        tr.stepAt = o.wall;
    if (_opt(opts, "learnStatuses").indexOf(o.status) < 0)
        return (res.why = "not discharging", res);
    if (o.cpuW === null || o.batW === null)
        return (res.why = "no figure", res);
    if (o.gpuUnread)
        return (res.why = "a gpu is awake and unread", res);
    if (!sc.fresh)
        return (res.why = "no fresh picture", res);
    if (steadyOn) {
        if (tr.statusAt === null || o.wall - tr.statusAt < _opt(opts, "settleS") * 1000)
            return (res.why = "settling", res);
        if (tr.stepAt !== null && o.wall - tr.stepAt < _opt(opts, "stepHoldS") * 1000)
            return (res.why = "load step", res);
        if (!_close(tr.yS, tr.yL, opts))
            return (res.why = "battery moving", res);
    }
    if (tr.lastSample !== null && o.wall - tr.lastSample < _opt(opts, "sampleEveryS") * 1000)
        return (res.why = "between samples", res);
    var gap = tr.lastSample === null ? _opt(opts, "sampleEveryS") : Math.min(60, (o.wall - tr.lastSample) / 1000);
    tr.lastSample = o.wall;
    addSample(m, [1, tr.cL, tr.gL, tr.xL], tr.yL, opts);
    m.learnedS += gap;
    res.learnedNow = true;
    return res;
}

// ---- what to show ------------------------------------------------------------------------------------------------------------------
function _hours(s) {
    if (s < 3600)
        return Math.max(1, Math.round(s / 60)) + " min";
    return (Math.round(s / 360) / 10) + " h";
}

// -> { totalW (NaN: none), kind, source }. cfg: { estimate, screenContent }.
function decide(o, tr, m, cfg, opts) {
    if (o.sensorW !== null)
        return { totalW: o.sensorW, kind: "sensor", source: o.sensorSource !== "" ? o.sensorSource : "sensor" };
    if (o.status === "discharging" && o.batW !== null)
        return { totalW: Math.abs(o.batW), kind: "battery", source: "battery" };
    if (cfg && cfg.estimate === false)
        return { totalW: NaN, kind: "", source: "" };
    if (o.cpuW === null)
        return { totalW: NaN, kind: "", source: "" };
    var useContent = !cfg || cfg.screenContent !== false;
    var sc = screenTerm(o, m, opts, useContent);
    var c = coeffs(m, opts);
    var x = [1, tr && tr.cS !== null ? tr.cS : o.cpuW, tr && tr.gS !== null ? tr.gS : o.gpuW, tr && tr.xS !== null ? tr.xS : sc.x];
    var w = predict(c, x);
    var parts = "cpu + gpu" + (o.bl !== null ? " + screen" : "");
    var how;
    if (!o.hasBattery)
        how = "rough: " + parts + " + " + Math.round(c[0]) + " W for the rest (no battery to learn from)";
    else if (learned(m, opts))
        how = "estimated from " + parts + ", learned " + _hours(m.learnedS);
    else
        how = "estimated from " + parts + ", defaults (learns on battery)";
    if (o.gpuUnread)
        how += "; an awake GPU is not read";
    return { totalW: w, kind: "estimate", source: how };
}

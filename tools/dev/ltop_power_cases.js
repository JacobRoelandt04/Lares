#!/usr/bin/env node
// ltop_power_cases.js -- modules/ltop/data/LtopPowerModel.js held to its rules in node: the decision (sensor, battery, estimate, none),
// which GPU watts count, and the fit -- synthetic discharge traces made from KNOWN coefficients, read through a battery gauge that lags
// (first order, 12 s) and is noisy (0.5 W, rounded to 0.1 W as ltopd sends it), with the load stepping every one to four minutes,
// the dGPU waking now and then and the screen going light and dark at different brightness. The fit must recover the coefficients
// and estimate an AC trace (the same machine, charging) within a few percent; the model must round-trip through JSON.
//
//   node tools/dev/ltop_power_cases.js                 LTOP_POWER RESULT PASS|FAIL
//   ARM=nosmooth     no smoothing and no steadiness gate: the gauge's lag is learned as a weaker load   -> "fit: "
//   ARM=learncharge  charging samples learned too (the charger's watts are not the machine's)           -> "fit: "
//   ARM=igpucount    the Intel iGPU's watts (already in the package) added as a GPU                     -> "igpu: "
//   ARM=noridge      no pull toward the seeds: a dGPU that never woke takes any coefficient           -> "seed: "
//   ARM=nosensor     the sensor is not looked at first                                                 -> "sensor: "
//
// THE LESSONS: months of battery days in the shell's own rhythm (a tick every 5 s in a lesson, every 5 minutes outside one). The lessons
// must thin out and end; another place brings one back and no more; a machine that draws more than it did is noticed and learned again.
//   ARM=nogap        a lesson that held does not double the days to the next                           -> "lessons: further and further apart"
//   ARM=noplace      a new place is only noted down                                                     -> "place: "
//   ARM=nowatch      nobody holds the model against the battery once the lessons are over                 -> "off: "
//   ARM=nofade       what a machine was weighs on as it did                                             -> "off: learned again"
"use strict";
const fs = require("fs");
const path = require("path");
let src = fs.readFileSync(path.join(__dirname, "../../modules/ltop/data/LtopPowerModel.js"), "utf8").replace(/^\.pragma library\s*/, "");
const ARM = process.env.ARM || "";
function arm(a, b) {
    if (src.split(a).length !== 2) {
        console.log("ARM anchor gone: " + a);
        console.log("LTOP_POWER RESULT FAIL (ARM anchor gone)");
        process.exit(1);
    }
    src = src.replace(a, b);
}
if (ARM === "nosmooth")
    arm('steady: true,         // false', 'steady: false,        // false'), arm("tauLongS: 30,", "tauLongS: 0,"), arm("tauShortS: 4,", "tauShortS: 0,");
else if (ARM === "learncharge")
    arm('learnStatuses: ["discharging"]', 'learnStatuses: ["discharging", "charging"]');
else if (ARM === "igpucount")
    arm("g.separate === false ||", "");
else if (ARM === "noridge")
    arm("var lam = pn * SCALE[i] * SCALE[i];", "var lam = 1e-9;");
else if (ARM === "nosensor")
    arm("if (o.sensorW !== null)\n        return", "if (false)\n        return");
else if (ARM === "nogap")
    arm("p.gap = Math.max(1, 2 * p.gap);", "p.gap = 1;");
else if (ARM === "noplace")
    arm("if (p.places.length > 0)\n        _again(m, wall, opts);", "");
else if (ARM === "nowatch")
    arm("if (p.due !== null || (tr.offAt", "if (true || (tr.offAt");
else if (ARM === "nofade")
    arm("fade: 0.25,", "fade: 1,");
else if (ARM !== "")
    (console.log("unknown ARM=" + ARM), process.exit(2));
const M = new Function(src + "\nreturn { VERSION, SEEDS, LO, HI, newModel, fromJson, addSample, coeffs, predict, learned, gpuWatts, observe, newTracker, track, decide, at };")();

let fails = 0, n = 0;
function check(name, ok, info) {
    n++;
    if (!ok) {
        fails++;
        console.log("FAIL " + name + (info !== undefined ? "  " + JSON.stringify(info) : ""));
    }
}

// ---- a deterministic world -----------------------------------------------------------------------------------------------------------
let seed = 12345;
function rnd() {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
}
function gauss() {
    let u = 0, v = 0;
    while (u === 0) u = rnd();
    while (v === 0) v = rnd();
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
}
const TRUTH = [5.2, 1.12, 0.97, 7.5];
const r1 = v => Math.round(v * 10) / 10;

// A trace of `seconds` ticks, 1 s apart. status(t) -> battery status. Returns ticks with the shell's screen beside each.
function world(seconds, statusAt, opts) {
    const o = opts || {};
    const out = [];
    let cpu = 6, cpuUntil = 0, gpu = 0, gpuOn = false, gpuUntil = 0, bl = 0.5, luma = 0.3, scrUntil = 0;
    let gauge = null, shownLuma = luma, shownAt = 0;
    const t0 = 1.7e12 + (o.day || 0) * 86400000;
    for (let t = 0; t < seconds; t++) {
        if (t >= cpuUntil) {
            cpu = [3, 5, 8, 12, 18, 26, 38][Math.floor(rnd() * 7)];
            cpuUntil = t + 60 + Math.floor(rnd() * 180);
        }
        if (o.dgpu !== false && t >= gpuUntil) {
            gpuOn = rnd() < 0.3;
            gpu = gpuOn ? 15 + rnd() * 45 : 0;
            gpuUntil = t + 120 + Math.floor(rnd() * 240);
        }
        if (t >= scrUntil) {
            bl = 0.15 + rnd() * 0.85;
            luma = rnd() < 0.5 ? 0.04 + rnd() * 0.12 : 0.55 + rnd() * 0.35;
            scrUntil = t + 45 + Math.floor(rnd() * 150);
        }
        const cpuNow = Math.max(0.5, cpu + gauss() * 0.4);
        const gpuNow = gpuOn ? Math.max(0, gpu + gauss() * 1.0) : 0;
        const T = o.truth || TRUTH;
        const truth = T[0] + T[1] * cpuNow + T[2] * gpuNow + T[3] * bl * luma;
        gauge = gauge === null ? truth : gauge + (truth - gauge) * (1 - Math.exp(-1 / 12));
        if (t - shownAt >= 20) {
            shownLuma = luma;
            shownAt = t;
        }
        const status = statusAt(t);
        const gpus = [{ id: "card1", vendor: "intel", separate: false, state: "read", watts: r1(2 + rnd() * 3) }];
        gpus.push(gpuOn ? { id: "card0", vendor: "nvidia", separate: true, state: "read", watts: r1(gpuNow) } : { id: "card0", vendor: "nvidia", separate: true, state: "asleep" });
        const batW = status === "discharging" ? r1(gauge + gauss() * 0.5) : status === "charging" ? r1(45 + rnd() * 20) : 0;
        out.push({
            tick: { wall: t0 + t * 1000, cpu: { watts: r1(cpuNow) }, gpus: gpus, sensors: { battery: { status: status, watts: batW, percent: 70 } } },
            screen: { bl: bl, luma: shownLuma, lumaAge: t - shownAt },
            truth: truth
        });
    }
    return out;
}

// (one lesson after the other: what the samples teach, whatever the plan)
function learn(trace, m, tr) {
    const before = m.samples;
    for (const s of trace)
        M.track(tr, m, M.observe(s.tick, s.screen), { screenContent: true }, { holds: 0, young: Infinity, most: Infinity });
    return m.samples - before;
}

// ---- the decision ----------------------------------------------------------------------------------------------------------------------
{
    const m = M.newModel("laptop"), tr = M.newTracker();
    const cfg = { estimate: true, screenContent: true };
    const base = { wall: 1, cpu: { watts: 10 }, gpus: [], sensors: { battery: { status: "discharging", watts: 14.2 } } };
    let d = M.decide(M.observe(Object.assign({}, base, { power: { totalW: 31.5, source: "psys" } }), {}), tr, m, cfg);
    check("sensor: a sensor wins over the battery", d.kind === "sensor" && d.totalW === 31.5 && d.source === "psys", d);
    d = M.decide(M.observe(Object.assign({}, base, { power: { totalW: null, source: null } }), {}), tr, m, cfg);
    check("battery: discharging with a null sensor is the battery", d.kind === "battery" && d.totalW === 14.2, d);
    d = M.decide(M.observe(base, {}), tr, m, cfg);
    check("battery: no power field (an older daemon) is the battery", d.kind === "battery", d);
    const ac = Object.assign({}, base, { sensors: { battery: { status: "full", watts: 0 } } });
    d = M.decide(M.observe(ac, { bl: 0.5, luma: 0.5, lumaAge: 1 }), tr, m, cfg);
    check("estimate: on AC unlearned is the seeds", d.kind === "estimate" && /defaults/.test(d.source) && Math.abs(d.totalW - (4 + 1.08 * 10 + 6 * 0.25)) < 1e-9, d);
    d = M.decide(M.observe(Object.assign({}, ac, { power: { totalW: 40, source: "psu" } }), {}), tr, m, cfg);
    check("sensor: a sensor wins on AC too", d.kind === "sensor" && d.totalW === 40, d);
    d = M.decide(M.observe(ac, {}), tr, m, { estimate: false, screenContent: true });
    check("estimate off: AC with no sensor shows nothing", d.kind === "" && isNaN(d.totalW), d);
    d = M.decide(M.observe(Object.assign({}, ac, { cpu: { watts: null } }), {}), tr, m, cfg);
    check("estimate: no cpu watts, no estimate", d.kind === "", d);
    const desk = { wall: 1, cpu: { watts: 20 }, gpus: [{ vendor: "nvidia", state: "read", watts: 100 }], sensors: { battery: null } };
    d = M.decide(M.observe(desk, {}), tr, M.newModel("desktop"), cfg);
    check("estimate: a desktop says rough", d.kind === "estimate" && /rough/.test(d.source) && d.totalW > 140, d);
}

// ---- which GPU watts count ---------------------------------------------------------------------------------------------------------------
{
    const g = M.gpuWatts([
        { vendor: "intel", separate: false, state: "read", watts: 4 },
        { vendor: "nvidia", separate: true, state: "read", watts: 30 },
        { vendor: "amd", separate: false, state: "read", watts: 9 }
    ]);
    check("igpu: the Intel iGPU's uncore and an APU are already in the package", g.w === 30 && !g.unread, g);
    const old = M.gpuWatts([{ vendor: "intel", bootVga: true, state: "read", watts: 4 }, { vendor: "nvidia", bootVga: false, state: "read", watts: 30 }]);
    check("igpu: and with an ltopd that does not say which is separate", old.w === 30, old);
    check("gpus: a sleeping card counts 0", M.gpuWatts([{ vendor: "nvidia", state: "asleep" }]).w === 0);
    check("gpus: an awake card with no figure is unread", M.gpuWatts([{ vendor: "nvidia", state: "idle" }]).unread === true);
}

// ---- the fit ---------------------------------------------------------------------------------------------------------------------------
{
    // three hours: mostly discharging, with two charging stretches (unplugged and plugged back)
    const status = t => (t > 3000 && t < 4200) || (t > 7600 && t < 8200) ? "charging" : "discharging";
    const trace = world(3 * 3600, status);
    const m = M.newModel("laptop"), tr = M.newTracker();
    const nLearned = learn(trace, m, tr);
    const c = M.coeffs(m);
    check("fit: enough steady samples were learned", nLearned > 300, nLearned);
    check("fit: learned", M.learned(m));
    check("fit: base within 1.2 W", Math.abs(c[0] - TRUTH[0]) < 1.2, c);
    check("fit: kCpu within 0.06", Math.abs(c[1] - TRUTH[1]) < 0.06, c);
    check("fit: kGpu within 0.08", Math.abs(c[2] - TRUTH[2]) < 0.08, c);
    check("fit: kScreen within 1.5 W", Math.abs(c[3] - TRUTH[3]) < 1.5, c);

    // the same machine on AC: the estimate against the truth (after its own short smoothing has caught up with a step)
    seed = 999;
    const acTrace = world(3600, () => "charging");
    const atr = M.newTracker();
    let errSum = 0, errN = 0, worst = 0, kindsOk = true;
    for (let i = 0; i < acTrace.length; i++) {
        const o = M.observe(acTrace[i].tick, acTrace[i].screen);
        M.track(atr, m, o, { screenContent: true });
        const d = M.decide(o, atr, m, { estimate: true, screenContent: true });
        if (d.kind !== "estimate" || !/learned/.test(d.source))
            kindsOk = false;
        // compare where the load has stood for 20 s (a step is 4 s of smoothing away from its figure)
        if (i > 20 && Math.abs(acTrace[i].truth - acTrace[i - 20].truth) < 1.5) {
            const e = Math.abs(d.totalW - acTrace[i].truth) / acTrace[i].truth;
            errSum += e;
            errN++;
            worst = Math.max(worst, e);
        }
    }
    check("fit: the AC estimate says learned", kindsOk);
    check("fit: AC mean error under 4 %", errN > 600 && errSum / errN < 0.04, { mean: errSum / errN, n: errN, worst: worst });
    console.log("LTOPP fit " + JSON.stringify({ coeffs: c.map(v => Math.round(v * 1000) / 1000), truth: TRUTH, samples: nLearned,
        acMeanErrPct: Math.round(errSum / errN * 1000) / 10, acWorstPct: Math.round(worst * 1000) / 10 }));

    // the model's file round-trips, and a broken one is a fresh model
    const back = M.fromJson(JSON.parse(JSON.stringify(m)), "laptop");
    const c2 = M.coeffs(back);
    check("state: power-model.json round-trips", c2.every((v, i) => Math.abs(v - c[i]) < 1e-9) && back.samples === m.samples, c2);
    check("state: an unreadable file is a fresh model", M.fromJson({ v: 1, S: [1, 2] }, "laptop").n === 0 && M.fromJson(null, "laptop").n === 0);
    check("state: another version is a fresh model", M.fromJson(Object.assign({}, m, { v: 99 }), "laptop").n === 0);
}

// ---- a dGPU that never woke keeps its seed -------------------------------------------------------------------------------------------
{
    seed = 4242;
    const trace = world(2 * 3600, () => "discharging", { dgpu: false });
    const m = M.newModel("laptop"), tr = M.newTracker();
    learn(trace, m, tr);
    const c = M.coeffs(m);
    check("seed: kGpu stays at its seed with no gpu data", Math.abs(c[2] - M.SEEDS.laptop[2]) < 0.02, c);
    check("seed: the rest still fits", Math.abs(c[1] - TRUTH[1]) < 0.08 && Math.abs(c[3] - TRUTH[3]) < 2, c);
    // coefficients stay in their ranges
    check("bounds: in range", c.every((v, i) => v >= M.LO[i] && v <= M.HI[i]), c);
}

// ---- a feature barely seen keeps near its seed (the ridge) -------------------------------------------------------------------------------
{
    // 200 samples with the dGPU asleep, three with it just awake (0.5 W) and the gauge 1 W off: a plain least squares reads kGpu = 3
    seed = 31;
    const m = M.newModel("laptop");
    for (let i = 0; i < 200; i++) {
        const cpu = 3 + rnd() * 30, scr = rnd() * 0.6;
        M.addSample(m, [1, cpu, 0, scr], TRUTH[0] + TRUTH[1] * cpu + TRUTH[3] * scr + gauss() * 0.3);
    }
    for (let i = 0; i < 3; i++)
        M.addSample(m, [1, 10, 0.5, 0.2], TRUTH[0] + TRUTH[1] * 10 + TRUTH[2] * 0.5 + TRUTH[3] * 0.2 + 1.0);
    const c = M.coeffs(m);
    check("seed: three faint dGPU samples do not move kGpu far", Math.abs(c[2] - M.SEEDS.laptop[2]) < 0.15, c);
}

// ---- the iGPU's figure does not enter the fit ---------------------------------------------------------------------------------------------
{
    // a machine whose dGPU never wakes but whose iGPU reports a few watts every tick: those watts are inside the cpu's package
    seed = 777;
    const trace = world(2 * 3600, () => "discharging", { dgpu: false });
    const m = M.newModel("laptop"), tr = M.newTracker();
    learn(trace, m, tr);
    const c = M.coeffs(m);
    check("igpu: kGpu not dragged off its seed by the iGPU's watts", Math.abs(c[2] - M.SEEDS.laptop[2]) < 0.02, c);
}

// ---- learning gates --------------------------------------------------------------------------------------------------------------------
{
    const m = M.newModel("laptop"), tr = M.newTracker();
    const t0 = 1.7e12;
    let why = "";
    for (let t = 0; t < 60; t++) {
        const r = M.track(tr, m, M.observe({ wall: t0 + t * 1000, cpu: { watts: 8 }, gpus: [], sensors: { battery: { status: "discharging", watts: 14 } } },
            { bl: 0.5, luma: 0.3, lumaAge: 1 }), { screenContent: true });
        why = r.why;
    }
    check("gate: nothing learned in the first minute after unplugging", m.samples === 0 && why === "settling", { samples: m.samples, why: why });
    for (let t = 60; t < 200; t++)
        M.track(tr, m, M.observe({ wall: t0 + t * 1000, cpu: { watts: 8 }, gpus: [], sensors: { battery: { status: "discharging", watts: 14 } } },
            { bl: 0.5, luma: 0.3, lumaAge: 500 }), { screenContent: true });
    check("gate: a stale picture is not learned", m.samples === 0, m.samples);
    for (let t = 200; t < 260; t++)
        M.track(tr, m, M.observe({ wall: t0 + t * 1000, cpu: { watts: 8 }, gpus: [], sensors: { battery: { status: "discharging", watts: 14 } } },
            { bl: 0.5, luma: 0.3, lumaAge: 500 }), { screenContent: false });
    check("gate: screenContent off learns on the backlight alone", m.samples > 0, m.samples);
}

// ---- the lessons -------------------------------------------------------------------------------------------------------------------------
{
    // A machine on battery for `minutes` a day, the shell beside it: ticks every 5 s in a lesson and every 5 minutes else, a still every
    // 20 s of a lesson. Gives what it cost.
    const life = { m: M.newModel("laptop"), tr: M.newTracker(), day: 0 };
    const mean = l => l.reduce((a, b) => a + b, 0) / l.length;
    function live(days, minutes, place, truth) {
        const got = { stills: 0, ticks: 0, lessonDays: [], ended: null };
        for (let d = 0; d < days; d++, life.day++) {
            const trace = world(minutes * 60, () => "discharging", { day: life.day, truth: truth });
            const before = life.m.plan.lessons;
            let next = 0, lesson = false, still = null;
            for (let t = 0; t < trace.length; t++) {
                const s = trace[t];
                if (lesson && t % 20 === 0) {
                    still = { luma: s.screen.luma, at: t };
                    got.stills++;
                }
                if (t < next)
                    continue;
                if (M.at(life.m, place, s.tick.wall))
                    got.asked = true;
                const r = M.track(life.tr, life.m, M.observe(s.tick, { bl: s.screen.bl, luma: still ? still.luma : null, lumaAge: still ? t - still.at : null }), { screenContent: true });
                lesson = r.lesson;
                got.ticks++;
                next = t + (lesson ? 5 : 300);
            }
            if (life.m.plan.lessons !== before)
                got.lessonDays.push(life.day);
            if (life.m.plan.due === null && got.ended === null)
                got.ended = life.day;
        }
        return got;
    }
    // how far the model is from the truth of a day of this machine, a share of the draw
    const off = truth => {
        const tr = M.newTracker();
        return mean(world(1800, () => "charging", { day: life.day, truth: truth }).map(s => {
            const o = M.observe(s.tick, s.screen);
            M.track(tr, life.m, o, { screenContent: true });
            return [M.predict(M.coeffs(life.m), [1, tr.cS, tr.gS, tr.xS]), s.truth];
        }).filter((v, i) => i > 60).map(v => Math.abs(v[0] - v[1]) / v[1]));
    };
    seed = 2026;
    const young = live(120, 45, "kernel 7.3");
    const gaps = young.lessonDays.slice(1).map((d, i) => d - young.lessonDays[i]);
    check("lessons: they end", young.ended !== null && young.ended >= 60 && young.ended <= 100, { ended: young.ended, days: young.lessonDays });
    check("lessons: further and further apart", gaps.slice(-4).every((g, i, l) => i === 0 || g > l[i - 1]), gaps);
    check("lessons: what they taught holds", off(TRUTH) < 0.06, off(TRUTH));
    // today's: every 20 s of all of it
    check("lessons: a tenth of the stills, and none after them", young.stills < 120 * 45 * 3 / 10 && live(30, 45, "kernel 7.3").stills === 0, { stills: young.stills, before: 120 * 45 * 3 });
    // another kernel on the same machine: one lesson
    const kernel = live(40, 45, "kernel 7.4");
    check("place: a new one brings one lesson, that day", kernel.lessonDays.length === 1 && kernel.lessonDays[0] === life.day - 40 && life.m.plan.due === null, kernel);
    check("place: a known one brings none", live(10, 45, "kernel 7.3").lessonDays.length === 0);
    // the machine draws more (something new hangs on it, a driver keeps a part awake), and no line says so
    const more = [TRUTH[0] + 14, TRUTH[1], TRUTH[2], TRUTH[3]];
    const wasOff = off(more);
    const again = live(130, 45, "kernel 7.3", more);
    check("off: noticed within a week", wasOff > 0.15 && again.lessonDays.length > 0 && again.lessonDays[0] <= life.day - 130 + 7, { wasOff: wasOff, days: again.lessonDays });
    check("off: learned again", off(more) < 0.057 && life.m.plan.due === null, { off: off(more), plan: life.m.plan });
    // the file, and a file from before the lessons
    const back = M.fromJson(JSON.parse(JSON.stringify(life.m)), "laptop");
    check("lessons: the plan is in the file", JSON.stringify(back.plan) === JSON.stringify(life.m.plan), back.plan);
    const older = JSON.parse(JSON.stringify(life.m));
    delete older.plan;
    check("lessons: a model from before them begins a plan and keeps what it knows", M.fromJson(older, "laptop").plan.due === 0 && M.fromJson(older, "laptop").samples === life.m.samples);
    // a due date from a clock that was wrong
    const ahead = M.newModel("laptop");
    ahead.plan.due = 1.7e12 + 4000 * 86400000;
    ahead.plan.gap = 4;
    const o = M.observe(world(1, () => "discharging")[0].tick, { bl: null });
    check("lessons: a date no plan makes is not waited for", M.track(M.newTracker(), ahead, o, { screenContent: true }).lesson, ahead.plan);
    console.log("LTOPP lessons " + JSON.stringify({ days: young.lessonDays, stills: young.stills, stillsBefore: 120 * 45 * 3, againDays: again.lessonDays }));
}

console.log("LTOP_POWER " + (n - fails) + "/" + n + " checks");
console.log("LTOP_POWER RESULT " + (fails === 0 ? "PASS" : "FAIL"));
process.exit(fails === 0 ? 0 : 1);

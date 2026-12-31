#!/usr/bin/env node
// Pure logic tests for modules/clock/data/pomo_history.js.
//
//   node tools/dev/pomo_history_cases.js        POMO-HIST RESULT PASS|FAIL
//   node tools/dev/pomo_history_cases.js --arm  fault check (must fail with its own needle)
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const ROOT = path.join(__dirname, "..", "..");
const FILE = path.join(ROOT, "modules/clock/data/pomo_history.js");
const ARM = process.argv.includes("--arm");

function load(patch) {
    let src = fs.readFileSync(FILE, "utf8").replace(/^\.pragma library.*$/m, "");
    if (patch) src = patch(src);
    const ctx = { Date, Math, JSON, Number, String, Object, Array, isFinite, isNaN, parseInt, RegExp };
    vm.createContext(ctx);
    vm.runInContext(src, ctx, { filename: FILE });
    return ctx;
}

function runSuite(PH) {
    let fails = 0, checks = 0;
    const msgs = [];
    function check(name, ok, detail) {
        checks++;
        if (!ok) { fails++; msgs.push("PH FAIL " + name + (detail ? " [" + detail + "]" : "")); }
        else msgs.push("PH ok   " + name);
    }

    const MIN = 60000;
    const SEC = 1000;

    // 1. Break scoring tolerances
    check("5m exact -> 100%", PH.breakScore(5 * MIN, 5 * MIN) === 1, PH.breakScore(5 * MIN, 5 * MIN));
    check("5m +55s overshoot (within 1m grace) -> 100%", PH.breakScore(5 * MIN, 5 * MIN + 55 * SEC) === 1, PH.breakScore(5 * MIN, 5 * MIN + 55 * SEC));
    check("5m +60s overshoot (edge of 1m grace) -> 100%", PH.breakScore(5 * MIN, 6 * MIN) === 1, PH.breakScore(5 * MIN, 6 * MIN));
    check("5m -25s early return (within 30s grace) -> 100%", PH.breakScore(5 * MIN, 4 * MIN + 35 * SEC) === 1, PH.breakScore(5 * MIN, 4 * MIN + 35 * SEC));
    check("5m +2m (1m past grace) -> 80%", Math.abs(PH.breakScore(5 * MIN, 7 * MIN) - 0.8) < 1e-6, PH.breakScore(5 * MIN, 7 * MIN));
    check("5m +6m (5m past grace) -> 0%", PH.breakScore(5 * MIN, 11 * MIN) === 0, PH.breakScore(5 * MIN, 11 * MIN));
    check("5m skipped immediately (0s) -> 0%", PH.breakScore(5 * MIN, 0) === 0, PH.breakScore(5 * MIN, 0));
    check("30m long break +5m overshoot (within 20% = 6m grace) -> 100%", PH.breakScore(30 * MIN, 35 * MIN) === 1, PH.breakScore(30 * MIN, 35 * MIN));
    check("30m long break +21m (15m past 6m grace) -> 50%", Math.abs(PH.breakScore(30 * MIN, 51 * MIN) - 0.5) < 1e-6, PH.breakScore(30 * MIN, 51 * MIN));

    // 2. Session & break lifecycle
    const t0 = new Date(2026, 3, 20, 9, 0, 0).getTime(); // Mon Apr 20 09:00
    let h = PH.empty();
    // Focus 1 ends at 09:25
    h = PH.recordFocusDone(h, t0 + 25 * MIN, 25 * MIN, "short", 5 * MIN);
    // Break 1 ends at 09:30, user resumes Focus 2 at 09:30:45 (+45s within grace -> 100%)
    h = PH.recordBreakDone(h, t0 + 30 * MIN, "short", 5 * MIN, false);
    h = PH.recordFocusStarted(h, t0 + 30 * MIN + 45 * SEC);
    // Focus 2 ends at 09:55:45
    h = PH.recordFocusDone(h, t0 + 55 * MIN + 45 * SEC, 25 * MIN, "short", 5 * MIN);
    // User overshoots Break 2 by 2m30s (actual = 7m30s -> 1m30s past grace -> 70%)
    h = PH.recordBreakDone(h, t0 + 60 * MIN + 45 * SEC, "short", 5 * MIN, false);
    h = PH.recordFocusStarted(h, t0 + 63 * MIN + 15 * SEC);
    // Focus 3 ends, user skips break immediately (0s -> 0%)
    h = PH.recordFocusDone(h, t0 + 88 * MIN + 15 * SEC, 25 * MIN, "short", 5 * MIN);
    h = PH.recordBreakDone(h, t0 + 88 * MIN + 15 * SEC, "short", 5 * MIN, true);
    // Focus 4 ends, user goes to lunch for 3 hours before starting next session -> NOT counted as overshoot!
    h = PH.recordFocusDone(h, t0 + 113 * MIN + 15 * SEC, 25 * MIN, "short", 5 * MIN);
    h = PH.recordFocusStarted(h, t0 + 300 * MIN);

    const day = PH.daySummary(h, "2026-04-20");
    check("day sessions == 4", day.sessions === 4, day.sessions);
    check("day focusMs == 100 min", day.focusMs === 100 * MIN, day.focusMs);
    check("day recorded 3 breaks (lunch gap ignored)", day.breakCount === 3, day.breakCount);
    check("break 1 scored 100%", day.breaks[0].score === 1, day.breaks[0].score);
    check("break 2 scored 70%", Math.abs(day.breaks[1].score - 0.7) < 1e-6, day.breaks[1].score);
    check("break 3 skipped scored 0%", day.breaks[2].score === 0, day.breaks[2].score);
    check("day avg ~56.7%", Math.abs(day.breakAvg - (1.7 / 3)) < 1e-6, day.breakAvg);

    // 3. Cycle-end default stop vs continueCycle, tighter 2x boundary, away spans, Stop here, and manual excuse toggle
    const d2 = new Date(2026, 3, 22, 10, 0, 0).getTime(); // Wed Apr 22 10:00
    // 3a. Default long break (continueCycle = false) finishes muted "ended" and returning 18m later (48m total, inside 60m cap) NEVER penalizes it
    let h2 = PH.recordFocusDone(h, d2, 25 * MIN, "long", 30 * MIN, false);
    h2 = PH.recordBreakDone(h2, d2 + 30 * MIN, "long", 30 * MIN, false, false);
    h2 = PH.recordFocusStarted(h2, d2 + 48 * MIN); // 18m past long break end (48m total < 60m cap)
    const day2a = PH.daySummary(h2, "2026-04-22");
    check("long break default stop: muted 'ended', excluded from accuracy, never overwritten later",
          day2a.totalBreaks === 1 && day2a.breakCount === 0 && day2a.breakAvg === null
          && day2a.breaks[0].excused === true && day2a.breaks[0].reason === "ended" && day2a.breaks[0].actualMs === 30 * MIN,
          JSON.stringify(day2a));

    // 3b. Opted into another cycle (continueCycle = true): returning at 45m IS graded (70%); >60m (2x cap) logs muted "ended"
    let hCont = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "long", 30 * MIN, false);
    hCont = PH.recordBreakDone(hCont, d2 + 30 * MIN, "long", 30 * MIN, false, true);
    hCont = PH.recordFocusStarted(hCont, d2 + 45 * MIN); // 9m past 36m grace -> 70%
    const dCont = PH.daySummary(hCont, "2026-04-22");
    check("long break continueCycle=true: 45m overshoot graded at 70%",
          dCont.breakCount === 1 && !dCont.breaks[0].excused && Math.abs(dCont.breakAvg - 0.7) < 1e-6,
          JSON.stringify(dCont));

    let hCap = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "long", 30 * MIN, false);
    hCap = PH.recordBreakDone(hCap, d2 + 30 * MIN, "long", 30 * MIN, false, true);
    hCap = PH.recordFocusStarted(hCap, d2 + 70 * MIN); // > 60m (2x planned) -> fresh work block
    const dCap = PH.daySummary(hCap, "2026-04-22");
    check("long break >2x planned (70m) starts fresh block as muted 'ended'",
          dCap.breakCount === 0 && dCap.totalBreaks === 1 && dCap.breaks[0].excused && dCap.breaks[0].reason === "ended",
          JSON.stringify(dCap));

    // 3c. Short break tighter work-block boundary (>20m -> fresh block; 15m -> penalized)
    let hShortCap = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "short", 5 * MIN, false);
    hShortCap = PH.recordBreakDone(hShortCap, d2 + 5 * MIN, "short", 5 * MIN, false, false);
    hShortCap = PH.recordFocusStarted(hShortCap, d2 + 25 * MIN); // > 20m -> fresh block
    const dShortCap = PH.daySummary(hShortCap, "2026-04-22");
    check("short break >20m gap starts fresh block as muted 'ended'",
          dShortCap.breakCount === 0 && dShortCap.totalBreaks === 1 && dShortCap.breaks[0].excused && dShortCap.breaks[0].reason === "ended",
          JSON.stringify(dShortCap));

    // 3d. Lock/sleep away detection: locked past break end -> excused "away"; unlocked before break end -> penalized!
    let hAway = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "short", 5 * MIN, false);
    hAway = PH.recordAwayStart(hAway, d2 + 1 * MIN);
    hAway = PH.recordBreakDone(hAway, d2 + 5 * MIN, "short", 5 * MIN, false, false);
    hAway = PH.recordAwayEnd(hAway, d2 + 16 * MIN);
    hAway = PH.recordFocusStarted(hAway, d2 + 17 * MIN);
    const dAway = PH.daySummary(hAway, "2026-04-22");
    check("locked past break end -> excused 'away' (excluded from accuracy)",
          dAway.breakCount === 0 && dAway.totalBreaks === 1 && dAway.breaks[0].excused && dAway.breaks[0].reason === "away",
          JSON.stringify(dAway));

    let hUnlocked = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "short", 5 * MIN, false);
    hUnlocked = PH.recordAwayStart(hUnlocked, d2 + 1 * MIN);
    hUnlocked = PH.recordAwayEnd(hUnlocked, d2 + 3 * MIN); // unlocked BEFORE 5m break end!
    hUnlocked = PH.recordBreakDone(hUnlocked, d2 + 5 * MIN, "short", 5 * MIN, false, false);
    hUnlocked = PH.recordFocusStarted(hUnlocked, d2 + 14 * MIN); // procrastinated at unlocked PC
    const dUnlocked = PH.daySummary(hUnlocked, "2026-04-22");
    check("unlocked before break end then overshot -> NOT excused (penalized 0%)",
          dUnlocked.breakCount === 1 && !dUnlocked.breaks[0].excused && dUnlocked.breakAvg === 0,
          JSON.stringify(dUnlocked));

    // 3e. Explicit mid-cycle Stop here (`recordBlockStopped`)
    let hStop = PH.recordFocusDone(PH.empty(), d2, 25 * MIN, "short", 5 * MIN, false);
    hStop = PH.recordBlockStopped(hStop, d2 + 3 * MIN, true, "short", 5 * MIN);
    const dStop = PH.daySummary(hStop, "2026-04-22");
    check("mid-cycle Stop here excuses active short break as 'paused' and clears pending",
          dStop.sessions === 1 && dStop.breakCount === 0 && dStop.totalBreaks === 1
          && dStop.breaks[0].excused && dStop.breaks[0].reason === "paused" && hStop.pendingBreak === null,
          JSON.stringify(dStop));

    // 3f. Retroactive one-click toggleBreakExcused (excuse -> unexcuse restores exact score)
    const hExOn = PH.toggleBreakExcused(h, "2026-04-20", 2); // excuse the 0% skipped break!
    const dExOn = PH.daySummary(hExOn, "2026-04-20");
    check("toggleBreakExcused on: excludes 0% break and raises day avg to 85%",
          dExOn.breakCount === 2 && dExOn.breaks[2].excused && dExOn.breaks[2].reason === "manual"
          && Math.abs(dExOn.breakAvg - 0.85) < 1e-6,
          JSON.stringify(dExOn));
    const hExOff = PH.toggleBreakExcused(hExOn, "2026-04-20", 2);
    const dExOff = PH.daySummary(hExOff, "2026-04-20");
    check("toggleBreakExcused off: restores exact original score & 56.7% avg",
          dExOff.breakCount === 3 && !dExOff.breaks[2].excused && Math.abs(dExOff.breakAvg - (1.7 / 3)) < 1e-6,
          JSON.stringify(dExOff));

    // 4. Week & Month & Overlay summaries + JSON roundtrip
    const h3 = h2;
    const wk = PH.weekSummary(h3, new Date(2026, 3, 22), 1);
    check("week spans Mon-Sun", wk.from === "2026-04-20" && wk.to === "2026-04-26", wk.from + ".." + wk.to);
    check("week sessions == 5", wk.sessions === 5, wk.sessions);
    const from = [0, 6].map(ws => PH.weekSummary(h3, new Date(2026, 3, 22), ws).from).join(" ");
    check("week from Sunday and from Saturday", from === "2026-04-19 2026-04-18", from);
    const mo = PH.monthSummary(h3, 2026, 3);
    check("month sessions == 5", mo.sessions === 5 && mo.activeDays === 2, JSON.stringify(mo));
    const map = PH.overlayMap(h3, 2026, 3);
    check("overlayMap has both days", !!map["2026-04-20"] && !!map["2026-04-22"] && map["2026-04-20"].f === 1, JSON.stringify(map));

    const round = PH.ingest(JSON.parse(JSON.stringify(hExOn)));
    check("JSON roundtrip preserves days, breaks & excused flags",
          PH.daySummary(round, "2026-04-20").breakCount === 2
          && PH.daySummary(round, "2026-04-20").breaks[2].excused === true
          && PH.daySummary(round, "2026-04-20").breaks[2].reason === "manual",
          "");

    return { fails, checks, msgs };
}

if (ARM) {
    const arms = [
        {
            name: "nograce",
            patch: (s) => s.replace("return Math.max(60000, Math.round(plannedMs * 0.20));", "return 0;"),
            needle: "PH FAIL 5m +55s overshoot"
        },
        {
            name: "defaultpenalize",
            patch: (s) => s.replace("if (continueCycle) {", "if (true || continueCycle) {"),
            needle: "PH FAIL long break default stop"
        },
        {
            name: "noaway",
            patch: (s) => s.replace("var excusedAway = isOvershoot && awayMs > 0", "var excusedAway = false && isOvershoot && awayMs > 0"),
            needle: "PH FAIL locked past break end"
        },
        {
            name: "noexcuse",
            patch: (s) => s.replace("if (breaks[i].excused)\n            continue;", "if (false && breaks[i].excused)\n            continue;"),
            needle: "PH FAIL toggleBreakExcused on"
        }
    ];
    let ok = true;
    for (const a of arms) {
        const r = runSuite(load(a.patch));
        const hit = r.msgs.some((m) => m.includes(a.needle));
        console.log("ARM " + a.name + ": " + (hit ? "failed as it must" : "DID NOT FAIL"));
        if (!hit) ok = false;
    }
    process.exit(ok ? 0 : 1);
}

const r = runSuite(load());
for (const m of r.msgs) console.log(m);
console.log("POMO-HIST RESULT " + (r.fails === 0 ? "PASS" : "FAIL") + " (" + (r.checks - r.fails) + "/" + r.checks + " checks)");
process.exit(r.fails === 0 ? 0 : 1);

// node tools/dev/shell_remap_cases.js -- RemapRule.js (ShellScreen's rise watch) as a model of the watch: rises, frames, expiries.
// ARM=alwaysremap  an expiry remaps, asked or not, whatever came before      -> must FAIL "a quiet rise"
// ARM=once         one remap in ten seconds, whether it helped or not        -> must FAIL "covered again"
const fs = require("fs");
const vm = require("vm");
const src = fs.readFileSync(__dirname + "/../../modules/shell/RemapRule.js", "utf8").replace(".pragma library", "");
const ctx = {};
vm.runInNewContext(src + "\nthis.decide = decide; this.pauseMs = pauseMs;", ctx);
let decide = ctx.decide, pauseMs = ctx.pauseMs;
if (process.env.ARM === "alwaysremap") decide = () => "remap";
if (process.env.ARM === "once") pauseMs = (r, now, cool) => r.length ? Math.max(0, r[r.length - 1].at + cool - now) : 0;
const COOL = 10000, MOST = 3;
// One window's watch: the rises at `t`. `frame`: when a frame comes, "at-once", "after-ask", or "remapped" (only a new surface has one) or "never".
function run(rises) {
    const remaps = [];
    let made = 0, skips = 0, asks = 0, waits = [];
    for (const r of rises) {
        if (r.frame === "at-once") continue;          // afterAnimating stops the watch
        const pause = pauseMs(remaps, r.t, COOL, MOST);
        let d = decide(false, pause);                 // 64 ms: no frame
        if (d === "ask") { asks++; if (r.frame === "after-ask") continue; d = decide(true, pause); }
        if (d === "remap") { made++; remaps.push({ at: r.t, drew: r.frame === "remapped" }); } else if (d === "skip") { skips++; waits.push(pause); }
    }
    return { remaps: made, skips, asks, waits };
}
let fails = 0;
const check = (d, ok) => { console.log((ok ? "ok   " : "FAIL ") + d); if (!ok) fails++; };
const every = (n, ms, frame) => Array.from({ length: n }, (_, i) => ({ t: ms * i, frame }));
let r = run([{ t: 0, frame: "at-once" }]);
check("a rise with its frame asks and remaps nothing", r.remaps === 0 && r.asks === 0);
r = run([{ t: 0, frame: "after-ask" }]);
check("a quiet rise (the frame comes when asked) does not remap", r.remaps === 0 && r.asks === 1);
r = run([{ t: 0, frame: "never" }]);
check("a window that never draws is remapped once", r.remaps === 1);
r = run(every(6, 1000, "never"));
check("six rises in six seconds that no remap helps: one remap, five skipped", r.remaps === 1 && r.skips === 5);
check("... and each skip knows when the pause is over", r.waits.join() === "9000,8000,7000,6000,5000");
r = run([{ t: 0, frame: "never" }, { t: 11000, frame: "never" }]);
check("after the cool-down it remaps again", r.remaps === 2);
r = run([{ t: 0, frame: "remapped" }, { t: 2000, frame: "remapped" }]);
check("covered again two seconds after a remap that worked: remapped again", r.remaps === 2 && r.skips === 0);
r = run(every(6, 1000, "remapped"));
check("six in six seconds that all work: three, then none", r.remaps === 3 && r.skips === 3 && r.waits.join() === "7000,6000,5000");
r = run(every(12, 5000, "remapped"));
check("one every five seconds, all working: all of them", r.remaps === 12);
console.log(fails ? "SHELL_REMAP RESULT FAIL" : "SHELL_REMAP RESULT PASS");
process.exit(fails ? 1 : 0);

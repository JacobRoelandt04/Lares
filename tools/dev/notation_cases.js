#!/usr/bin/env node
// notation_cases.js -- how a time and a date are written: modules/common/locale/Notation.js and its twin for the tools, tools/lib/notation.py, on the
// formats that Qt gives for real locales, and nobody in modules/ writing one by itself.
//
//   node tools/dev/notation_cases.js           NOTATION RESULT PASS | FAIL
//   ARM=all node tools/dev/notation_cases.js   every fault in Notation.js must be seen: NOTATION ARMS PASS | FAIL
"use strict";
const fs = require("fs"), os = require("os"), path = require("path"), cp = require("child_process");
const ROOT = path.resolve(__dirname, "../..");
const ARMS = {
    midnight: ['var shown = s.h12 ? (h % 12 === 0 ? 12 : h % 12) : h;', 'var shown = s.h12 ? h % 12 : h;'],
    dayfirst: ['monthFirst: month >= 0 && day >= 0 && month < day', 'monthFirst: false'],
    quoted: ['.replace(/\'[^\']*\'/g, " ")', ""],
    weekday: ['.replace(/d{3,}/g, "")', ""]
};
// [Qt's short time, Qt's long date] of a locale -> 15:05 and 00:09 on 4 March 2026
const LOCALES = [
    ["C", "HH:mm", "dddd, d MMMM yyyy", "15:05", "00:09", "4 Mar 2026"],
    ["en_US", "h:mm Ap", "dddd, MMMM d, yyyy", "3:05 pm", "12:09 am", "Mar 4, 2026"],
    ["en_DK", "HH.mm", "dddd, d MMMM yyyy", "15.05", "00.09", "4 Mar 2026"],
    ["fi_FI", "H.mm", "dddd d. MMMM yyyy", "15.05", "0.09", "4 Mar 2026"],
    ["ja_JP", "H:mm", "yyyy年M月d日dddd", "15:05", "0:09", "Mar 4, 2026"],
    ["zh_TW", "Aph:mm", "yyyy年M月d日 dddd", "3:05 pm", "12:09 am", "Mar 4, 2026"],
    ["es_MX", "h:mm Ap", "dddd, d 'de' MMMM 'de' yyyy", "3:05 pm", "12:09 am", "4 Mar 2026"],
    ["written: no zero", "H:mm", "ddd d MMM", "15:05", "0:09", "4 Mar 2026"],
    ["written: 12 h with a zero", "hh:mm AP", "MMM d", "03:05 pm", "12:09 am", "Mar 4, 2026"],
    ["written: hh without AP is 24 h", "hh:mm", "dddd", "15:05", "00:09", "4 Mar 2026"],
    ["written: a word with an M", "HH:mm", "'Monat' d MMMM", "15:05", "00:09", "4 Mar 2026"],
    ["written: letters between", "HH'h'mm", "d MMM", "15:05", "00:09", "4 Mar 2026"]
];

function load(arm) {
    let src = fs.readFileSync(path.join(ROOT, "modules/common/locale/Notation.js"), "utf8").replace(/^\.pragma library/m, "");
    if (arm) {
        if (!src.includes(ARMS[arm][0]))
            throw new Error("the anchor of " + arm + " is gone");
        src = src.replace(ARMS[arm][0], () => ARMS[arm][1]);
    }
    return new Function(src + "\nreturn { fromFormats, clock, figures, hour, day, text };")();
}

function run(arm, twin) {
    const N = load(arm), fails = [];
    let n = 0;
    const is = (name, got, want) => { n++; if (got !== want) fails.push(name + ": [" + got + "] instead of [" + want + "]"); };
    const at = new Date(2026, 2, 4, 15, 5, 7), night = new Date(2026, 2, 4, 0, 9);
    for (const [name, t, d, noon, zero, date] of LOCALES) {
        const s = N.fromFormats(t, d);
        is(name + " afternoon", N.text(at, "HH:mm", s), noon);
        is(name + " after midnight", N.clock(0, 9, s), zero);
        is(name + " date", N.text(at.getTime(), "d MMM yyyy", s), date);
    }
    const us = N.fromFormats("h:mm Ap", "dddd, MMMM d, yyyy");
    is("no style is 24 hours", N.text(at, "ddd d MMM yyyy, HH:mm"), "Wed 4 Mar 2026, 15:05");
    is("the long one", N.text(at, "ddd d MMM yyyy, HH:mm", us), "Wed Mar 4, 2026, 3:05 pm");
    is("seconds", N.text(at, "HH:mm:ss", us), "3:05:07 pm");
    is("full names", N.text(at, "dddd d MMMM", us), "Wednesday March 4");
    is("two figures of a year", N.text(at, "d MMM yy"), "4 Mar 26");
    is("figures only", N.text(at, "dd/MM", us) + " " + N.text(at, "dd/MM"), "03/04 04/03");
    is("a face", N.figures(0, 9, us) + " " + N.figures(15, 5, us), "12:09 3:05");
    is("an axis", [0, 6, 12, 18].map(h => N.hour(h, us) + "/" + N.hour(h)).join(" "), "12am/00 6am/06 12pm/12 6pm/18");
    is("no date", N.text(NaN, "HH:mm") + N.text(null, "HH:mm"), "");

    if (twin) {   // the tools' twin, on a locale.jsonc with the same formats, and on the system's own
        const dir = fs.mkdtempSync(path.join(os.tmpdir(), "notation."));
        try {
            LOCALES.forEach(([, t, d], i) => { fs.mkdirSync(dir + "/" + i); fs.writeFileSync(dir + "/" + i + "/locale.jsonc", "// x\n" + JSON.stringify({ timeFormat: t, dateFormat: d })); });
            const py = `
import os, sys
sys.path.insert(0, sys.argv[1])
import notation as n
for i in range(int(sys.argv[3])):
    os.environ["LARES_CONFIG_DIR"] = "%s/%d" % (sys.argv[2], i)
    s = n.style()
    print("|".join((n.clock(15, 5, s), n.clock(0, 9, s), n.day(4, 3, s, 2026))))
os.environ["LARES_CONFIG_DIR"] = sys.argv[2]
s = n.style()
print("|".join((n.clock(15, 5, s), n.clock(0, 9, s), n.day(4, 3, s, 2026))))`;
            const env = Object.assign({}, process.env, { LC_TIME: "C.UTF-8", HOME: dir });
            delete env.LC_ALL;
            const r = cp.spawnSync("python3", ["-B", "-c", py, path.join(ROOT, "tools/lib"), dir, String(LOCALES.length)], { env, encoding: "utf8" });
            const lines = r.stdout.trim().split("\n");
            LOCALES.forEach((l, i) => is("the tools, " + l[0], lines[i], l.slice(3).join("|")));
            is("the tools, no file: the system's", lines[LOCALES.length], "15:05|00:09|4 Mar 2026");
            if (r.status !== 0) fails.push(r.stderr);
        } finally {
            fs.rmSync(dir, { recursive: true, force: true });
        }
        // nobody writes a time by itself: Qt's formatter only for what is no notation (seconds alone, a file's name, a key)
        const files = cp.execFileSync("git", ["ls-files", "-co", "--exclude-standard", "modules/*.qml", "modules/*.js"], { cwd: ROOT, encoding: "utf8" }).trim().split("\n");
        for (const f of files) {
            if (f.startsWith("modules/common/locale/") || !fs.existsSync(path.join(ROOT, f)))
                continue;
            fs.readFileSync(path.join(ROOT, f), "utf8").split("\n").forEach((l, i) => {
                if (/^\s*\/\//.test(l))
                    return;
                if (/(formatTime|formatDate|formatDateTime|toLocale\w*String)\(.*"[^"]*([hH]{1,2}:mm|d MMM|dd\/MM)/.test(l) || /"Jan", ?"Feb"/.test(l) && !/MONTHS_SHORT/.test(l))
                    fails.push(f + ":" + (i + 1) + " writes a time or a date by itself: use Notation");
            });
        }
        n++;
    }
    return { fails, n };
}

if (process.env.ARM === "all") {
    let bad = 0;
    for (const a of Object.keys(ARMS)) {
        const r = run(a, false);
        bad += r.fails.length === 0;
        console.log("ARM " + a + ": " + (r.fails.length ? "fails as it must (" + r.fails[0] + ")" : "DID NOT FAIL"));
    }
    console.log("NOTATION ARMS " + (bad ? "FAIL" : "PASS"));
    process.exit(bad ? 1 : 0);
}
const r = run(process.env.ARM || "", !process.env.ARM);
r.fails.forEach(f => console.log("FAIL " + f));
console.log("NOTATION RESULT " + (r.fails.length ? "FAIL" : "PASS") + " (" + r.n + " checks)");
process.exit(r.fails.length ? 1 : 0);

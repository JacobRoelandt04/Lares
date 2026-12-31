#!/usr/bin/env node
// A name in any script (modules/common/locale/Names.js, tools/lib/names.py): the shell and the tools make the same words of it, and what is built on
// them keeps a name in Greek or in Chinese apart from another: the weather's places, a word rubbed out, an underscore inside a word.
//
//   node tools/dev/names_cases.js            last line: NAMES RESULT PASS|FAIL
//   ARM=all node tools/dev/names_cases.js    each fault below, put into a copy of the text; the named case must go red
"use strict";
const fs = require("fs"), path = require("path"), os = require("os"), cp = require("child_process");
const ROOT = path.join(__dirname, "..", "..");
const NAMES = "modules/common/locale/Names.js", TOOL = "tools/lib/names.py", PLACES = "modules/weather/data/PlaceMerge.js",
      KEYS = "modules/common/components/EditKeys.js", MD = "modules/common/components/Markdown.js";

const ARMS = [
    { name: "latin", file: NAMES, from: "return !GAPS.some(function (g) { return cp >= g[0] && cp <= g[1]; });", to: "return cp < 128 && /[a-z0-9]/i.test(String.fromCodePoint(cp));", red: "every letter and digit is one" },
    { name: "emoji", file: NAMES, from: "[0x1f000, 0x1faff]", to: "[0x1f000, 0x1f000]", red: "words" },
    { name: "sigma", file: NAMES, from: '.replace(/\\u03c2/g, "\\u03c3")', to: "", red: "the tools say the same" },
    { name: "tool", file: TOOL, from: '.lower().replace("\\u03c2", "\\u03c3")', to: ".lower().encode('ascii', 'ignore').decode()", red: "the tools say the same" },
    { name: "places", file: PLACES, from: "return Names.words(String(", to: 'return String(name).toLowerCase().replace(/[^a-z0-9]+/g, " ").trim().split(" ").concat(String(', red: "a place in the list once" },
    { name: "underscore", file: MD, from: 'var ok = !(c === "_" && inWord(prev))', to: 'var ok = !(c === "_" && _isWordChar(prev))', red: "an underscore inside a word" }
];

function run(arm) {
    const out = [], tmp = fs.mkdtempSync(path.join(process.env.SCRATCH || os.tmpdir(), "names."));
    const is = (name, got, want) => { const a = JSON.stringify(got), b = JSON.stringify(want); out.push({ name, ok: a === b, text: a === b ? "" : `${a}, not ${b}` }); };
    const text = rel => {
        const s = fs.readFileSync(path.join(ROOT, rel), "utf8");
        if (!arm || arm.file !== rel) return s;
        if (s.split(arm.from).length !== 2) throw new Error(`ARM ${arm.name}: its anchor is not in ${rel} once`);
        return s.replace(arm.from, () => arm.to);
    };
    const lib = (rel, names, uses) => new Function(...Object.keys(uses || {}), text(rel).replace(/^\.(pragma|import).*$/gm, "") + `\nreturn { ${names} };`)(...Object.values(uses || {}));
    const Names = lib(NAMES, "words, isWord, GAPS");

    const said = ["Galaxy S24", "Работа 2", "我的手机（工作）", "Café – Bar", "हिन्दी", "佐々木 さん", "ΟΔΟΣ", "🎮 Spiele_1", "Straße", "هاتف، أحمد", "İzmir", "한국어 폰", "  !!!  ", "", "Cafe\u0301"];
    is("words", said.slice(0, 9).map(n => Names.words(n).join("|")),
       ["galaxy|s24", "работа|2", "我的手机|工作", "café|bar", "हिन्दी", "佐々木|さん", "οδοσ", "spiele|1", "straße"]);
    is("nothing in it", ["  !!!  ", "", null, undefined, "🎮"].map(n => Names.words(n).length), [0, 0, 0, 0, 0]);
    is("one name in two spellings", Names.words("Cafe\u0301"), Names.words("CAFÉ"));

    // the letters Unicode knows (node has \p{L}, Qt has not): all of them, but signs that look like one (superscripts, ℂ, ①) in the blocks of signs
    const lost = [];
    for (let c = 0; c < 0x20000; c++)
        if ((c < 0xd800 || c > 0xf8ff) && /[\p{L}\p{Nd}]/u.test(String.fromCodePoint(c)) && !Names.isWord(c) && !(c >= 0x2000 && c <= 0x2bff))
            lost.push(c.toString(16));
    is("every letter and digit is one", lost.slice(0, 5), []);

    fs.writeFileSync(path.join(tmp, "names.py"), text(TOOL));
    const py = cp.spawnSync("python3", ["-B", "-c", "import json, sys; sys.path.insert(0, sys.argv[1]); import names; print(json.dumps([[names.words(n) for n in json.load(sys.stdin)], names.GAPS]))", tmp],
                            { input: JSON.stringify(said), encoding: "utf8" });
    is("the tools say the same", py.status === 0 ? JSON.parse(py.stdout) : py.stderr, [said.map(n => Names.words(n)), Names.GAPS]);
    fs.rmSync(tmp, { recursive: true });

    const at = name => ({ name, lat: 1, lon: 2 }), P = lib(PLACES, "mergeIndex", { Names });
    is("a place in the list once", [P.mergeIndex("Москва", [at("Казань"), at("Москва")]), P.mergeIndex("東京", [at("大阪"), at("東京 (mock)")]), P.mergeIndex("zurich", [at("Zürich, CH")]), P.mergeIndex("Αθήνα", [at("Πάτρα")])],
       [1, 1, 0, -1]);
    const K = lib(KEYS, "plan", { Names }), rub = t => { const p = K.plan("killWordBack", t, t.length, t.length, t.length); return t.slice(0, p.from) + t.slice(p.to); };
    is("a word rubbed out", ["foo bar.baz", "работа дом", "佐々木 さん", "شكرا، أحمد"].map(rub), ["foo bar.", "работа ", "佐々木 ", "شكرا، "]);
    const M = lib(MD, "blockHtml, parseBlocks", { Names }), html = s => M.parseBlocks(s).map(b => M.blockHtml(b, {})).join("").replace(/<\/?(p|div|span)[^>]*>/g, "");
    is("an underscore inside a word", ["отчёт_за_май", "имя_файла_", "snake_case_name", "это _важно_ тут"].map(s => /<i>|<em>/.test(html(s))), [false, false, false, true]);
    return out;
}

if (process.env.ARM === "all") {
    let miss = 0;
    for (const arm of ARMS) {
        const red = run(arm).filter(c => !c.ok).map(c => c.name), ok = red.includes(arm.red);
        if (!ok) miss++;
        console.log(`${ok ? "ok  " : "FAIL"} ARM ${arm.name}: ${ok ? "red as it should" : "NOT caught"} (${red.join("; ") || "nothing red"})`);
    }
    console.log(`NAMES ARMS RESULT ${miss ? "FAIL" : "PASS"}`);
    process.exit(miss ? 1 : 0);
}
const all = run(null), n = all.filter(c => !c.ok).length;
for (const c of all) console.log(`${c.ok ? "ok  " : "FAIL"} ${c.name}${c.text ? "\n        " + c.text : ""}`);
console.log(`NAMES RESULT ${n ? `FAIL (${n})` : "PASS"}`);
process.exit(n ? 1 : 0);

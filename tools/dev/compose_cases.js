#!/usr/bin/env node
// compose_cases.js -- what a dead key and the Compose key write where the keys are read one by one (modules/common/components/Compose.js, its table
// ComposeTable.js from tools/dev/compose_table.py): a password, a terminal, a phone.
//
//   node tools/dev/compose_cases.js           COMPOSE RESULT PASS | FAIL
//   ARM=all node tools/dev/compose_cases.js   every fault must be seen: COMPOSE ARMS PASS | FAIL
"use strict";
const fs = require("fs"), path = require("path");
const DIR = path.resolve(__dirname, "../../modules/common/components");
const ARMS = {
    shift: ["(first ? sign(key) : text)", '(first ? sign(key) : text || "?")'],
    kept: ['state.keys = t.open.has(keys) ? keys : "";', 'state.keys = t.open.has(keys) ? keys : state.keys;'],
    lost: [': text;\n}', ': "";\n}'],
    locale: ['(own ? Table.OF[own] : "")', '""'],
    shorter: ["        open.delete(keys);\n", ""],
    longer: ['return state.keys !== "" ? "" : t.ends', 'return state.keys !== "" && !t.ends.has(keys) ? "" : t.ends'],
    alone: ["return Table.ALONE[text] || text;", "return text;"],
    eager: ['if (!first && state.keys === "")', 'if (!first && !_of(locale).open.has(text) && state.keys === "")']
};
const SHIFT = 0x01000020, DEAD = { "`": 0x50, "´": 0x51, "^": 0x52, "~": 0x53, "¨": 0x57, "ˇ": 0x5a, "¸": 0x5b }, COMPOSE = 0x01001120;

function load(arm) {
    const read = f => fs.readFileSync(path.join(DIR, f), "utf8").replace(/^\.(pragma|import).*$/gm, "");
    let src = read("Compose.js");
    if (arm) {
        if (!src.includes(ARMS[arm][0]))
            throw new Error("the anchor of " + arm + " is gone");
        src = src.replace(ARMS[arm][0], () => ARMS[arm][1]);
    }
    const table = new Function(read("ComposeTable.js") + "\nreturn { ALL, OF, ALONE };")();
    const C = new Function("Table", src + "\nreturn { write, tables: _tables };")(table);
    return { table, write: C.write, tables: C.tables };
}

function run(arm) {
    const { table, write, tables } = load(arm), fails = [];
    let n = 0;
    const is = (name, got, want) => { n++; if (got !== want) fails.push(name + ": [" + got + "] instead of [" + want + "]"); };
    // keys: characters as they are; { d: "´" } a dead key, { c: 1 } the Compose key, { s: 1 } Shift
    const typed = (keys, locale) => {
        const state = { keys: "" };
        return keys.map(k => typeof k === "string" ? write(state, locale, 0x41, k) : write(state, locale, k.c ? COMPOSE : k.s ? SHIFT : 0x01001200 + DEAD[k.d], "")).join("");
    };
    const d = c => ({ d: c }), c = { c: 1 }, s = { s: 1 };
    is("plain letters", typed(["a", s, "B", "2", "é"], "nl_BE.UTF-8"), "aB2é");
    is("no table for plain letters", Object.keys(tables).length, 0);
    is("a password of a US International keyboard", typed(["a", s, d("^"), s, " ", s, d("~"), s, "n", d("´"), "e", d("´"), " ", "2"], "en_US.UTF-8"), "a^ñé'2");
    is("each with a space", typed(["`", "´", "^", "~", "¨"].flatMap(x => [d(x), " "]), ""), "`'^~\"");
    is("twice the same", typed([d("´"), d("´"), "x"], ""), "´x");
    is("a capital: Shift between them", typed([d("¨"), s, "U"], "de_DE.UTF-8"), "Ü");
    is("one that does not fit stands alone", typed([d("´"), "x", "e"], ""), "xe");
    is("Enter and Backspace stay what they are", typed([d("´"), "\r", d("´"), "\b", "e"], ""), "\r\be");
    is("the Compose key", typed([c, "o", "c", c, "-", "-", "-", c, "e", "=", "a"], ""), "©—€a");
    is("a dead key inside it", typed([c, d("´"), "e", "e"], ""), typed([c, d("´"), "e"], "") + "e");
    is("Portuguese", typed([d("´"), "c"], "pt_BR.UTF-8") + typed([d("´"), "c"], "nl_BE.UTF-8"), "çć");
    is("Finnish", typed([d("´"), " "], "fi_FI.UTF-8@x"), "´");
    is("Greek: its longer sequence, and its shorter one", typed([c, ">", "'", "α", c, "(", "c", ")"], "el_GR.UTF-8"), "ἄ©)");
    is("two letters on one key", typed(["\ufefb"], "ar_EG.UTF-8"), "\u0644\u0627");
    // every row can be typed, and writes what it says
    const sign = ch => ch >= "\ue000" && ch < "\ue300" ? 0x01001000 + (ch.charCodeAt(0) & 0xFFF) : 0;
    const wrong = [];
    for (const [locale, rows] of [["", table.ALL], ...Object.entries(table.OF)])
        for (const row of rows.split("\n").filter(r => r)) {
            const [keys, made] = row.split("\t"), state = { keys: "" };
            if ([...keys].map(ch => write(state, locale, sign(ch) || 0x41, sign(ch) ? "" : ch)).join("") !== made)
                wrong.push(locale + " " + JSON.stringify(row));
        }
    is("every sequence of the table", wrong.slice(0, 3).join(", "), "");
    is("how many there are", table.ALL.split("\n").length > 4900 && Object.keys(table.OF).length >= 9, true);
    return { fails, n };
}

if (process.env.ARM === "all") {
    let bad = 0;
    for (const a of Object.keys(ARMS)) {
        const r = run(a);
        bad += r.fails.length === 0;
        console.log("ARM " + a + ": " + (r.fails.length ? "fails as it must (" + r.fails[0] + ")" : "DID NOT FAIL"));
    }
    console.log("COMPOSE ARMS " + (bad ? "FAIL" : "PASS"));
    process.exit(bad ? 1 : 0);
}
const r = run(process.env.ARM || "");
r.fails.forEach(f => console.log("FAIL " + f));
console.log("COMPOSE RESULT " + (r.fails.length ? "FAIL" : "PASS") + " (" + r.n + " checks)");
process.exit(r.fails.length ? 1 : 0);

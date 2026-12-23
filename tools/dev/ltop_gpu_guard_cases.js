#!/usr/bin/env node
// The `holders` half of tools/dev/ltop_gpu_guard_cases.json through silicon's own rule
// (modules/silicon/data/CardwireParse.js lsofHolders); ltopd's guard runs the same table in `cargo test`.
// ARM=plumbing: the session's plumbing counts (must fail).
// Prints LTOP_GUARD_JS RESULT PASS|FAIL.
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const repo = path.resolve(__dirname, "../..");
const src = fs.readFileSync(path.join(repo, "modules/silicon/data/CardwireParse.js"), "utf8").replace(/^\.pragma.*$/m, "");
const ctx = {};
vm.createContext(ctx);
vm.runInContext(src, ctx);
const table = JSON.parse(fs.readFileSync(path.join(__dirname, "ltop_gpu_guard_cases.json"), "utf8"));
let ignored = ctx.IGNORED_HOLDERS.concat(table.ignoredExtra);
if (process.env.ARM === "plumbing") ignored = table.ignoredExtra.slice();
let bad = 0;
for (const c of table.holders) {
    const got = ctx.lsofHolders(c.devices, c.nodes, ignored);
    const ok = JSON.stringify(got) === JSON.stringify(c.expect);
    if (!ok) bad++;
    console.log((ok ? "ok   " : "FAIL ") + c.name + (ok ? "" : "  got " + JSON.stringify(got)));
}
console.log("LTOP_GUARD_JS RESULT " + (bad === 0 ? "PASS" : "FAIL") + " (" + table.holders.length + " cases, " + bad + " failed)");
process.exit(bad === 0 ? 0 : 1);

#!/usr/bin/env node
// system_defaults_cases.js -- the defaults that come from the system instead of from the machine Lares was made on: the city and the country of
// its time zone (tools/lib/system_place.sh, Place.js), whose prices the stocks count in (Markets.js), the second language of dictation
// (DictationText.js). And no default is a place: every string in every spec is held against tzdata's own list of cities and countries, and no
// file of the shell but its mocks writes a latitude or a longitude of its own.
//
//   node tools/dev/system_defaults_cases.js           SYSTEM_DEFAULTS RESULT PASS | FAIL
//   ARM=all node tools/dev/system_defaults_cases.js   every fault must be seen: SYSTEM_DEFAULTS ARMS PASS | FAIL
"use strict";
const fs = require("fs"), os = require("os"), path = require("path"), cp = require("child_process");
const ROOT = path.resolve(__dirname, "../..");
const PLACE = "modules/common/locale/Place.js", SH = "tools/lib/system_place.sh", MARKETS = "modules/stocks/data/Markets.js", MONEY = "modules/common/locale/Money.js", TEXT = "modules/dictation/DictationText.js";
// arm: [file, what it says, what the fault says, the start of the check that must see it]
const ARMS = {
    south: [PLACE, '(s[0] === "-" ? -1 : 1)', "1", "New York"],
    neighbour: [SH, 'if (zone in line) print line[zone]; else if', "if", "Amsterdam"],
    oldname: [SH, "|| $3 == now", "", "an old name"],
    dollars: [MARKETS, 'EURO.indexOf(country) >= 0 ? country : "EA"', "country", "prices"],
    ownwords: [TEXT, "chosen || system", "system", "the one chosen"],
    downunder: [PLACE, "winter > summer ? -35 : 45", "45", "the clock"],
    stone: [null, null, null, "no position in the code"],
    city: [null, null, null, "no default is a place"]
};

function load(rel, names, arm, uses) {
    let src = fs.readFileSync(path.join(ROOT, rel), "utf8");
    if (arm && ARMS[arm][0] === rel) {
        if (!src.includes(ARMS[arm][1])) throw new Error("the anchor of " + arm + " is gone");
        src = src.replace(ARMS[arm][1], () => ARMS[arm][2]);
    }
    return names ? new Function(...Object.keys(uses || {}), src.replace(/^\.(pragma|import).*$/mg, "") + "\nreturn { " + names + " };")(...Object.values(uses || {})) : src;
}

function run(arm) {
    const fails = [], tmp = fs.mkdtempSync(path.join(os.tmpdir(), "sysdef."));
    let n = 0;
    const is = (name, got, want) => { n++; if (JSON.stringify(got) !== JSON.stringify(want)) fails.push(name + ": " + JSON.stringify(got) + " instead of " + JSON.stringify(want)); };
    const P = load(PLACE, "read, byClock", arm), M = load(MARKETS, "hicpGeo, hicpUrl", arm, { Money: load(MONEY, "currencyOf, home, alpha3", arm) }), T = load(TEXT, "secondLanguage, config", arm);
    const sh = path.join(tmp, "place.sh");
    fs.writeFileSync(sh, load(SH, null, arm), { mode: 0o755 });

    // ---- the zone, as each system keeps it
    const data = "/usr/share/zoneinfo";
    const line = (env, root) => cp.spawnSync("sh", [sh, root || ""], { env: { PATH: process.env.PATH, ...env }, encoding: "utf8" }).stdout.trim();
    const city = (tz, locale) => { const r = P.read(line({ TZ: tz, TZDIR: data }), locale || "en_US"); return [r.country, r.place.name, r.place.lat, r.place.lon]; };
    is("New York", city("America/New_York"), ["US", "New York", 40.71, -74.01]);
    is("Buenos Aires", city("America/Argentina/Buenos_Aires"), ["AR", "Buenos Aires", -34.6, -58.45]);
    is("Amsterdam, a link to Brussels in tzdata", city("Europe/Amsterdam"), ["NL", "Amsterdam", 52.37, 4.9]);
    is("an old name", city("Asia/Calcutta"), ["IN", "Kolkata", 22.53, 88.37]);
    is("with a colon", city(":Asia/Tokyo"), ["JP", "Tokyo", 35.65, 139.74]);
    is("UTC", city("UTC", "nl_BE"), ["BE", "Greenwich", 51.48, 0]);
    is("a rule and no name", city("CET-1CEST", "C"), ["", "Greenwich", 51.48, 0]);
    const link = (name, at, to, table) => {
        const r = path.join(tmp, name);
        fs.mkdirSync(path.join(r, "etc"), { recursive: true });
        fs.mkdirSync(path.join(r, path.dirname(table)), { recursive: true });
        fs.symlinkSync(data, path.join(r, table));
        to === null ? fs.writeFileSync(path.join(r, at), "Asia/Tokyo\n") : fs.symlinkSync(to, path.join(r, at));
        return line({}, r).split("\t")[2];
    };
    is("a link, relative", link("arch", "etc/localtime", "../usr/share/zoneinfo/Europe/Lisbon", "usr/share/zoneinfo"), "Europe/Lisbon");
    is("NixOS", link("nixos", "etc/localtime", "/etc/zoneinfo/Europe/Paris", "etc/zoneinfo"), "Europe/Paris");
    is("a copy and /etc/timezone", link("debian", "etc/timezone", null, "usr/share/zoneinfo"), "Asia/Tokyo");
    is("posix", link("posix", "etc/localtime", "/usr/share/zoneinfo/posix/Europe/Rome", "usr/share/zoneinfo"), "Europe/Rome");

    const clock = tz => { process.env.TZ = tz; const at = P.byClock(2026); return [at.lat, at.lon]; };
    is("the clock alone", ["Europe/Lisbon", "America/New_York", "Asia/Kolkata", "Australia/Sydney", "UTC"].map(clock), [[45, 0], [45, -75], [45, 82.5], [-35, 150], [45, 0]]);

    // ---- what is made of it
    is("prices", ["BE", "GR", "SE", "US", ""].map(c => M.hicpGeo(c, "EUR")), ["BE", "GR", "EA", "EA", "EA"]);
    is("Greece by Eurostat's own code", /geo=EL&/.test(M.hicpUrl("GR")), true);
    is("the system's language", ["nl-BE", "de-DE", ""].map(l => T.secondLanguage("", [l, "en-US"])), ["nl", "en", "en"]);
    is("neither of the two", T.secondLanguage("", ["fr-FR"]), "en");
    is("the one chosen", T.secondLanguage("nl", ["en-US"]), "nl");
    is("null is not chosen", T.config({ altLanguage: null }).altLanguage, "");

    // ---- no default is a place
    const written = cp.spawnSync("grep", ["-rnE", "\\b_?(lat|lon|latitude|longitude)\"?\\s*:\\s*-?[0-9]+\\.[0-9]", "modules", "lock", "--include=*.qml", "--include=*.js"], { cwd: ROOT, encoding: "utf8" })
        .stdout.split("\n").concat(arm === "stone" ? ["modules/x.qml:1:    property real _lat: 38.72"] : [])
        .filter(l => l && !/Mock|^modules\/common\/locale\/Place\.js:/.test(l) && !/^[^:]*:\d+:\s*\/\//.test(l));
    is("no position in the code", written, []);
    const C = require("./config_node.js"), places = new Set();
    for (const l of fs.readFileSync(data + "/zone.tab", "utf8").split("\n").filter(l => l && l[0] !== "#"))
        places.add(l.split("\t")[2].split("/").pop().replace(/_/g, " ").toLowerCase());
    for (const l of fs.readFileSync(data + "/iso3166.tab", "utf8").split("\n").filter(l => l && l[0] !== "#"))
        places.add(l.split("\t")[1].toLowerCase());
    const found = [], isPlace = s => places.has(s.toLowerCase()) || /^[A-Z]{2}$/.test(s);
    const walk = (v, at) => {
        if (typeof v === "string") { if (isPlace(v)) found.push(at + " " + v); }
        else if (v !== null && typeof v === "object") Object.keys(v).forEach(k => walk(v[k], at + "." + k));
    };
    const specs = (node, at) => C.Check.isGroup(node) ? Object.keys(node).forEach(k => specs(node[k], at + "." + k)) : walk(node[1], at);
    if (arm === "city") specs({ x: ["text", "Lisbon"] }, "arm");
    Object.keys(C.specs).forEach(s => specs(C.specs[s], s));
    is("no default is a place", found, []);
    fs.rmSync(tmp, { recursive: true, force: true });
    return { n, fails };
}

if (process.env.ARM === "all") {
    let bad = 0;
    for (const arm of Object.keys(ARMS)) {
        const hit = run(arm).fails.find(f => f.startsWith(ARMS[arm][3]));
        if (!hit) bad++;
        console.log("  arm " + arm + ": " + (hit ? "failed as it must (" + hit.slice(0, 90) + ")" : "DID NOT BITE"));
    }
    console.log("SYSTEM_DEFAULTS ARMS " + (bad ? "FAIL" : "PASS"));
    process.exit(bad ? 1 : 0);
}
const r = run(process.env.ARM);
r.fails.forEach(f => console.log("  FAIL " + f));
console.log("SYSTEM_DEFAULTS RESULT " + (r.fails.length ? "FAIL" : "PASS") + " (" + r.n + " checks)");
process.exit(r.fails.length ? 1 : 0);

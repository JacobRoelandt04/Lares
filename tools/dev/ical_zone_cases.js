#!/usr/bin/env node
// Published calendars in another clock: ical.js's VTIMEZONE zones and rrule.js's zoned series, table-tested in node AND
// in QV4 (the shell's engine), every expected instant checked against Intl (an oracle that is not shell code).
// (feedback/clock.md "More calendar support": an iCloud link is webcal://, which curl refuses; an event in another zone
// landed at the machine's hour.)
//
//   node tools/dev/ical_zone_cases.js            ICAL_ZONE RESULT PASS | FAIL (<n> of <m>)
//   node tools/dev/ical_zone_cases.js --arm notz the zone conversion taken out of a copy of ical.js (its anchor must be
//                                                found): the zoned cases must go red, "ARM notz: failed as it must" + ICAL_ZONE ARM RESULT PASS, exit 0
//
// The run sets TZ=Europe/Brussels (the user's; ICZ_TZ overrides) before any Date exists. The feeds are made up here
// (stand-in names, no real calendar): an iCloud-shaped one (webcal link, Europe/Brussels and America/New_York blocks),
// an Outlook-shaped one (Windows zone names, 1601 DTSTARTs), a zone-less TZID, a UTC event.
process.env.TZ = process.env.ICZ_TZ || "Europe/Brussels";
const fs = require("fs");
const os = require("os");
const path = require("path");
const vm = require("vm");
const cp = require("child_process");

const ROOT = path.join(__dirname, "..", "..");
const DATA = path.join(ROOT, "modules", "clock", "data");
const QML = process.env.ICZ_QML || "/usr/lib/qt6/bin/qml";
const ARM = process.argv.includes("--arm") ? process.argv[process.argv.indexOf("--arm") + 1] : "";

// ---- the sources (the ARM edits the text it loads, never the tree)
let icalSrc = fs.readFileSync(path.join(DATA, "ical.js"), "utf8");
const rruleSrc = fs.readFileSync(path.join(DATA, "rrule.js"), "utf8");
if (ARM === "notz") {
    const a = "const z = place(ev.dtstart);";
    if (!icalSrc.includes(a)) { console.log("ARM notz: ANCHOR LOST in ical.js"); console.log("ICAL_ZONE RESULT FAIL (arm anchor lost)"); process.exit(1); }
    icalSrc = icalSrc.replace(a, "const z = null;").replace("place(ev.dtend);", "");
} else if (ARM) {
    console.log("unknown ARM " + ARM); process.exit(2);
}

function load(src) {
    const ctx = { Date, Math, JSON, Number, String, Object, Array, RegExp, Error, isFinite, isNaN, parseInt, parseFloat, Infinity, console };
    vm.createContext(ctx);
    vm.runInContext(src.replace(/^\.pragma library.*$/m, ""), ctx);
    return ctx;
}

// ---- the feeds
const NY = `BEGIN:VTIMEZONE
TZID:America/New_York
BEGIN:DAYLIGHT
TZOFFSETFROM:-0500
RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU
DTSTART:20070311T020000
TZNAME:EDT
TZOFFSETTO:-0400
END:DAYLIGHT
BEGIN:STANDARD
TZOFFSETFROM:-0400
RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU
DTSTART:20071104T020000
TZNAME:EST
TZOFFSETTO:-0500
END:STANDARD
END:VTIMEZONE`;
const BRU = `BEGIN:VTIMEZONE
TZID:Europe/Brussels
BEGIN:DAYLIGHT
TZOFFSETFROM:+0100
RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU
DTSTART:19810329T020000
TZNAME:CEST
TZOFFSETTO:+0200
END:DAYLIGHT
BEGIN:STANDARD
TZOFFSETFROM:+0200
RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU
DTSTART:19961027T030000
TZNAME:CET
TZOFFSETTO:+0100
END:STANDARD
END:VTIMEZONE`;
const ROMANCE = `BEGIN:VTIMEZONE
TZID:Romance Standard Time
BEGIN:STANDARD
DTSTART:16010101T030000
TZOFFSETFROM:+0200
TZOFFSETTO:+0100
RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=10
END:STANDARD
BEGIN:DAYLIGHT
DTSTART:16010101T020000
TZOFFSETFROM:+0100
TZOFFSETTO:+0200
RRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=3
END:DAYLIGHT
END:VTIMEZONE`;
const ev = (uid, lines) => "BEGIN:VEVENT\nUID:" + uid + "\nSUMMARY:" + uid + "\n" + lines + "\nEND:VEVENT";
const cal = (...blocks) => "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Acme//Cases//EN\r\n" + blocks.join("\n").replace(/\n/g, "\r\n") + "\r\nEND:VCALENDAR\r\n";

const ICLOUD = cal(
    ev("ny-call", "DTSTART;TZID=America/New_York:20260714T100000\nDTEND;TZID=America/New_York:20260714T110000"),
    ev("ny-weekly", "DTSTART;TZID=America/New_York:20260302T100000\nDTEND;TZID=America/New_York:20260302T103000\nRRULE:FREQ=WEEKLY;COUNT=6\nEXDATE;TZID=America/New_York:20260323T100000"),
    ev("bru-weekly", "DTSTART;TZID=Europe/Brussels:20260320T090000\nDTEND;TZID=Europe/Brussels:20260320T100000\nRRULE:FREQ=WEEKLY;COUNT=3"),
    NY, BRU);   // the blocks AFTER the events: a feed may send them in any order
const OUTLOOK = cal(ROMANCE,
    ev("win-before-fall", "DTSTART;TZID=Romance Standard Time:20261024T090000\nDTEND;TZID=Romance Standard Time:20261024T100000"),
    ev("win-after-fall", "DTSTART;TZID=Romance Standard Time:20261025T090000\nDTEND;TZID=Romance Standard Time:20261025T100000"),
    ev("win-before-spring", "DTSTART;TZID=Romance Standard Time:20260328T090000\nDTEND;TZID=Romance Standard Time:20260328T100000"),
    ev("win-after-spring", "DTSTART;TZID=Romance Standard Time:20260329T090000\nDTEND;TZID=Romance Standard Time:20260329T100000"));
const PLAIN = cal(
    ev("tz-no-block", "DTSTART;TZID=Europe/Brussels:20260601T090000\nDTEND;TZID=Europe/Brussels:20260601T100000"),
    ev("utc", "DTSTART:20260601T120000Z\nDTEND:20260601T130000Z"),
    ev("all-day", "DTSTART;VALUE=DATE:20260601\nDTEND;VALUE=DATE:20260602"));
const FEEDS = { icloud: ICLOUD, outlook: OUTLOOK, plain: PLAIN };
const RANGE = [Date.UTC(2025, 0, 1), Date.UTC(2027, 11, 31)];

// What both engines answer: per feed, every occurrence as [uid, start ms, end ms]; and fetchUrl of a few links.
const URLS = ["webcal://p00-caldav.icloud.com/published/2/AAAA", "WEBCAL://example.org/a.ics", "webcals://example.org/b.ics",
              "https://calendar.example.org/c.ics", "  webcal://example.org/d.ics  "];
function answer(ICal, RRule) {
    const out = { urls: URLS.map((u) => ICal.fetchUrl(u)) };
    for (const k of Object.keys(FEEDS)) {
        const p = ICal.parseIcs(FEEDS[k]);
        const occ = [];
        for (const e of p.events)
            for (const o of RRule.expandRRule(e, new Date(RANGE[0]), new Date(RANGE[1])))
                occ.push([o.uid, o.start.getTime(), o.end.getTime()]);
        out[k] = occ;
    }
    return out;
}

// ---- the oracle: the instant a wall time in an IANA zone is, by Intl
function wallToInstant(zone, y, mo, d, h, mi) {
    const want = Date.UTC(y, mo - 1, d, h, mi);
    let t = want;
    const fmt = new Intl.DateTimeFormat("en-GB", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" });
    for (let i = 0; i < 3; i++) {
        const p = {};
        for (const x of fmt.formatToParts(new Date(t))) p[x.type] = x.value;
        const seen = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute);
        t += want - seen;
    }
    return t;
}
const NYI = (y, mo, d, h, mi) => wallToInstant("America/New_York", y, mo, d, h, mi || 0);
const BRI = (y, mo, d, h, mi) => wallToInstant("Europe/Brussels", y, mo, d, h, mi || 0);

const EXPECT = {
    "ny-call": [[NYI(2026, 7, 14, 10), NYI(2026, 7, 14, 11)]],
    // 2 Mar (EST), 9 and 16 Mar (EDT while Brussels is still on winter time), 23 Mar excluded, 30 Mar and 6 Apr
    "ny-weekly": [[NYI(2026, 3, 2, 10), NYI(2026, 3, 2, 10, 30)], [NYI(2026, 3, 9, 10), NYI(2026, 3, 9, 10, 30)],
                  [NYI(2026, 3, 16, 10), NYI(2026, 3, 16, 10, 30)], [NYI(2026, 3, 30, 10), NYI(2026, 3, 30, 10, 30)],
                  [NYI(2026, 4, 6, 10), NYI(2026, 4, 6, 10, 30)]],
    "bru-weekly": [[BRI(2026, 3, 20, 9), BRI(2026, 3, 20, 10)], [BRI(2026, 3, 27, 9), BRI(2026, 3, 27, 10)], [BRI(2026, 4, 3, 9), BRI(2026, 4, 3, 10)]],
    "win-before-fall": [[BRI(2026, 10, 24, 9), BRI(2026, 10, 24, 10)]],
    "win-after-fall": [[BRI(2026, 10, 25, 9), BRI(2026, 10, 25, 10)]],
    "win-before-spring": [[BRI(2026, 3, 28, 9), BRI(2026, 3, 28, 10)]],
    "win-after-spring": [[BRI(2026, 3, 29, 9), BRI(2026, 3, 29, 10)]],
    "tz-no-block": [[new Date(2026, 5, 1, 9).getTime(), new Date(2026, 5, 1, 10).getTime()]],
    "utc": [[Date.UTC(2026, 5, 1, 12), Date.UTC(2026, 5, 1, 13)]],
    "all-day": [[new Date(2026, 5, 1).getTime(), new Date(2026, 5, 2).getTime()]]
};
const ZONED = ["ny-call", "ny-weekly"];   // what the ARM must break (a zone equal to the machine's passes without conversion)
const URL_WANT = ["https://p00-caldav.icloud.com/published/2/AAAA", "https://example.org/a.ics", "https://example.org/b.ics",
                  "https://calendar.example.org/c.ics", "https://example.org/d.ics"];

// ---- QV4: the same answer from the shell's engine
function qv4() {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "icz-"));
    try {
        fs.writeFileSync(path.join(dir, "ical.js"), icalSrc);
        fs.writeFileSync(path.join(dir, "rrule.js"), rruleSrc);
        const body = answer.toString();
        fs.writeFileSync(path.join(dir, "h.qml"), `import QtQuick
import "ical.js" as ICal
import "rrule.js" as RRule
QtObject {
    property string feedsJson: ${JSON.stringify(JSON.stringify(FEEDS))}
    property string urlsJson: ${JSON.stringify(JSON.stringify(URLS))}
    property var r: Timer { interval: 0; running: true; onTriggered: {
        const FEEDS = JSON.parse(feedsJson), URLS = JSON.parse(urlsJson), RANGE = ${JSON.stringify(RANGE)};
        ${body}
        console.log("ICZQV4 " + JSON.stringify(answer(ICal, RRule)));
        Qt.quit();
    } }
}
`);
        const r = cp.spawnSync(QML, [path.join(dir, "h.qml")], { env: Object.assign({}, process.env, { QT_QPA_PLATFORM: "offscreen", QT_FORCE_STDERR_LOGGING: "1", QT_QPA_PLATFORMTHEME: "" }), encoding: "utf8", timeout: 30000 });
        const m = /ICZQV4 (.*)$/m.exec((r.stdout || "") + (r.stderr || ""));
        return m ? JSON.parse(m[1]) : { error: ((r.stderr || "").split("\n").slice(0, 4).join(" | ") || "status " + r.status) };
    } finally {
        fs.rmSync(dir, { recursive: true, force: true });
    }
}

// ---- judge
let fails = 0, total = 0;
const failed = [];
function check(id, ok, what) {
    total++;
    if (!ok) { fails++; failed.push(id); }
    console.log("ICZ " + id + " " + (ok ? "ok" : "FAIL") + " " + what);
}
const iso = (t) => new Date(t).toISOString().replace(":00.000Z", "Z");
function judge(engine, a) {
    if (a.error) { check(engine + "-load", false, a.error); return; }
    check(engine + "-urls", JSON.stringify(a.urls) === JSON.stringify(URL_WANT), "webcal -> https: " + JSON.stringify(a.urls));
    const got = {};
    for (const k of Object.keys(FEEDS))
        for (const [uid, s, e] of a[k]) (got[uid] = got[uid] || []).push([s, e]);
    for (const uid of Object.keys(EXPECT)) {
        const g = (got[uid] || []).sort((x, y) => x[0] - y[0]);
        const ok = JSON.stringify(g) === JSON.stringify(EXPECT[uid]);
        check(engine + "-" + uid, ok, ok ? g.map((x) => iso(x[0])).join(" ") : "got " + g.map((x) => iso(x[0]) + ".." + iso(x[1])).join(" ") + " want " + EXPECT[uid].map((x) => iso(x[0]) + ".." + iso(x[1])).join(" "));
    }
}

const ICal = load(icalSrc), RRule = load(rruleSrc);
judge("node", answer(ICal, RRule));
if (fs.existsSync(QML)) judge("qv4", qv4());
else check("qv4-load", false, "no " + QML);

if (ARM) {
    const bit = ZONED.filter((u) => failed.includes("node-" + u) && failed.includes("qv4-" + u));
    if (bit.length === ZONED.length) {
        console.log("ARM " + ARM + ": failed as it must (" + bit.join(", ") + " red)");
        console.log("ICAL_ZONE ARM RESULT PASS");     // the gate grader reads the last verdict line
        process.exit(0);
    }
    console.log("ARM " + ARM + ": DID NOT FAIL (red: " + failed.join(", ") + ")");
    console.log("ICAL_ZONE ARM RESULT FAIL");
    process.exit(1);
}
console.log("ICAL_ZONE RESULT " + (fails ? "FAIL (" + fails + " of " + total + ")" : "PASS (" + total + " checks)"));
process.exit(fails ? 1 : 0);

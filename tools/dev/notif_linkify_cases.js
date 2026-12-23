// notif_linkify_cases.js -- the case table of modules/notifications/data/Linkify.js (and its seat after NotifyMarkup.sanitize).
//   node tools/dev/notif_linkify_cases.js     prints NOTIF_LINKIFY RESULT PASS|FAIL (<n> cases)
//   ARM=nobalance | notrail | nolink          a fault in an in-memory copy of the file; must FAIL
const fs = require("fs"), path = require("path"), vm = require("vm");
const dir = path.join(__dirname, "../../modules/notifications/data");
function load(file, patch) {
    let src = fs.readFileSync(path.join(dir, file), "utf8").replace(/^\.pragma library/m, "");
    if (patch) src = patch(src);
    const ctx = {};
    vm.runInNewContext(src + "\nthis.__x = typeof linkify !== 'undefined' ? { linkify } : { sanitize, plain };", ctx);
    return ctx.__x;
}
const arm = process.env.ARM || "";
const L = load("Linkify.js", s => {
    if (arm === "nobalance") return s.replace('_count(u, ")") > _count(u, "(")', "true");
    if (arm === "notrail") return s.replace('".,;:!?\'\\"".indexOf(c) >= 0', "false");
    if (arm === "nolink") return s.replace("if (inLink) ", "").replace("out += inLink ? p : _run(p);", "out += p;");
    return s;
});
const M = load("NotifyMarkup.js");
const a = (h, t) => '<a href="' + h + '">' + (t === undefined ? h : t) + "</a>";
const cases = [
    ["plain url", "see https://example.com/x now", "see " + a("https://example.com/x") + " now"],
    ["kde connect", "Alice: look at https://youtu.be/abc?t=5&v=1 lol", "Alice: look at " + a("https://youtu.be/abc?t=5&v=1", "https://youtu.be/abc?t=5&amp;v=1").replace('href="https://youtu.be/abc?t=5&amp;v=1"', 'href="https://youtu.be/abc?t=5&v=1"') + " lol"],
    ["trailing dot", "go to http://a.org/b.", "go to " + a("http://a.org/b") + "."],
    ["trailing mix", "(see https://a.org/x), ok?!", "(see " + a("https://a.org/x") + "), ok?!"],
    ["quote end", 'say "https://a.org/x" now', "say \"" + a("https://a.org/x") + "\" now"],
    ["balanced parens", "https://en.wikipedia.org/wiki/Foo_(bar) is", a("https://en.wikipedia.org/wiki/Foo_(bar)") + " is"],
    ["balanced then paren", "(https://en.wikipedia.org/wiki/Foo_(bar))", "(" + a("https://en.wikipedia.org/wiki/Foo_(bar)") + ")"],
    ["two urls", "http://a.io and https://b.io/c", a("http://a.io") + " and " + a("https://b.io/c")],
    ["www", "visit www.example.com/a today", "visit " + a("https://www.example.com/a".replace("https://", "https://"), "www.example.com/a") + " today"],
    ["not url e.g.", "e.g. a file.txt and www. and http://", "e.g. a file.txt and www. and http://"],
    ["not www glue", "awww.example.com", "awww.example.com"],
    ["existing link kept", '<a href="https://a.org">https://a.org</a> and https://b.org', a("https://a.org") + " and " + a("https://b.org")],
    ["markup text", "<b>bold https://a.org/x</b> <i>it</i>", "<b>bold " + a("https://a.org/x") + "</b> <i>it</i>"],
    ["angle brackets", "<https://a.org/x>", "&lt;" + a("https://a.org/x") + "&gt;"],
    ["nbsp ends", "https://a.org/x more", a("https://a.org/x") + "&nbsp;more"],
    ["br ends", "https://a.org/x\nnext", a("https://a.org/x") + "<br>next"],
    ["empty", "", ""],
    ["no markup in tag attr", '<a href="http://x.org/y">t</a>', a("http://x.org/y", "t")],
];
let fails = 0;
for (const [name, body, want] of cases) {
    const got = L.linkify(M.sanitize(body));
    const w = want;
    if (got !== w) { fails++; console.log("FAIL " + name + "\n  got  " + got + "\n  want " + w); }
}
// idempotent: a linkified body linkifies to itself
const once = L.linkify(M.sanitize("a https://a.org/x. b www.c.org"));
if (L.linkify(once) !== once) { fails++; console.log("FAIL idempotent"); }
// a hostile run stays linear
let t0 = Date.now();
L.linkify("http://" + "a".repeat(200000) + " " + "www.".repeat(20000));
if (Date.now() - t0 > 3000) { fails++; console.log("FAIL slow"); }
console.log("NOTIF_LINKIFY RESULT " + (fails ? "FAIL" : "PASS") + " (" + (cases.length + 2) + " cases)");
process.exit(fails ? 1 : 0);

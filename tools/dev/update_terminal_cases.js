// update_terminal_cases.js -- the update's terminal as a page of cells (modules/bar/system_update/components/TerminalScreen.js).
//
//   node tools/dev/update_terminal_cases.js        UPDATE_TERMINAL RESULT PASS | FAIL
//   ARMS=1 node tools/dev/update_terminal_cases.js  each fault below must be seen
//
// nano, less and nvim run on a real pty, are typed at, and what they print is fed twice: to TerminalScreen.js, cut into chunks at every
// size, and to nvim's own terminal (nvim_open_term). The two pages must hold the same text and the same cursor. Needs nvim and python3;
// an editor that is not installed is skipped and said.
"use strict";
const fs = require("fs"), path = require("path"), os = require("os"), cp = require("child_process");
const ROOT = path.join(__dirname, "../..");
const SRC = path.join(ROOT, "modules/bar/system_update/components/TerminalScreen.js");
const COLS = 90, ROWS = 24;
function load(edit) {
    let t = fs.readFileSync(SRC, "utf8").replace(/^\.pragma library$/m, "");
    if (edit) {
        if (t.split(edit[0]).length !== 2) throw new Error("the fault's anchor is not there once: " + edit[0]);
        t = t.replace(edit[0], () => edit[1]);
    }
    return new Function(t + "\nreturn { create, feed, resize, segments };")();
}
const has = p => cp.spawnSync("sh", ["-c", "command -v " + p]).status === 0;
const D = fs.mkdtempSync(path.join(os.tmpdir(), "uterm."));
process.on("exit", () => fs.rmSync(D, { recursive: true, force: true }));

// ---- what the programs print: a pty, keys at intervals, the bytes up to the last key's answer (the program is then hung up on)
const DOC = path.join(D, "PKGBUILD");
fs.writeFileSync(DOC, Array.from({ length: 80 }, (_, i) => i % 9 === 4 ? "\tmake DESTDIR=\"$pkgdir\" install  # naïve ✓ 漢字 " + i
    : "line " + i + " " + "lorem ipsum dolor ".repeat(i % 7)).join("\n") + "\n");
fs.writeFileSync(path.join(D, "rec.py"), `
import os, pty, sys, time, select, struct, fcntl, termios, signal, json
argv, keys, out = json.loads(sys.argv[1]), json.loads(sys.argv[2]), sys.argv[3]
pid, fd = pty.fork()
if pid == 0:
    time.sleep(0.1)
    os.environ.update(TERM="xterm-256color", LC_ALL="C.UTF-8", HOME=${JSON.stringify(D)}, NVIM_LOG_FILE="/dev/null")
    os.execvp(argv[0], argv)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", ${ROWS}, ${COLS}, 0, 0))
data = b""
def read(s):
    global data
    end = time.time() + s
    while time.time() < end:
        if select.select([fd], [], [], 0.05)[0]:
            try: data += os.read(fd, 65536)
            except OSError: return
read(1.2)
for k in keys:
    os.write(fd, k.encode()); read(0.25)
open(out, "wb").write(data)
os.kill(pid, signal.SIGKILL)
`);
const RUNS = [
    ["nano", ["nano", DOC], ["\x1b[B", "\x1b[B", "new text", "\r", "\x7f", "\x16", "\x16", "\x19", "\x0b", "\x17"]],
    ["less", ["less", DOC], [" ", "j", "j", "k", "b", "G", "/ipsum\r", "n"]],
    ["nvim", ["nvim", "-u", "NONE", "-i", "NONE", "-n", DOC], ["jjdd", "p", "ihello\x1b", "\x04", "\x15", "yyP", "GO", "x\x1b", ":set nu\r", ":split\r"]],
].filter(r => has(r[0]) || void console.log("    skipped, not installed: " + r[0]));

const recs = Promise.all(RUNS.map(([name, argv, keys]) => new Promise(done => {
    const out = path.join(D, name + ".raw");
    cp.spawn("python3", ["-I", path.join(D, "rec.py"), JSON.stringify(argv), JSON.stringify(keys), out], { stdio: "inherit" })
        .on("exit", () => done({ name, raw: fs.readFileSync(out) }));
})));

// ---- the reference: the same bytes in nvim's terminal
function reference(raw, name) {
    const lua = path.join(D, name + ".lua"), out = path.join(D, name + ".json"), src = path.join(D, name + ".raw");
    fs.writeFileSync(lua, `
vim.o.columns = ${COLS}; vim.o.lines = ${ROWS} + 1; vim.o.laststatus = 0; vim.o.showtabline = 0; vim.o.cmdheight = 1
local b = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(0, b)
local ch = vim.api.nvim_open_term(b, {})
local f = io.open("${src}", "rb"); vim.api.nvim_chan_send(ch, f:read("a")); f:close()
vim.wait(300, function() return false end)
local l = vim.api.nvim_buf_get_lines(b, 0, -1, false)
f = io.open("${out}", "w"); f:write(vim.json.encode({ lines = l, cursor = vim.api.nvim_win_get_cursor(0) })); f:close()
vim.cmd("qa!")`);
    cp.spawnSync("nvim", ["--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", lua], { env: { ...process.env, NVIM_LOG_FILE: "/dev/null" } });
    return JSON.parse(fs.readFileSync(out, "utf8")).lines.slice(-ROWS);
}

function page(S, text, chunk) {
    const at = text.search(/\x1b\[\?1049h/);
    if (at < 0) return ["no alternate screen"];
    const s = S.create(COLS, ROWS);
    for (let i = at + 8; i < text.length; i += chunk) S.feed(s, text.substring(i, i + chunk), () => {});
    const out = [];
    for (let y = 0; y < ROWS; y++) out.push(S.segments(s, y).map(g => g.text).join("").replace(/\s+$/, ""));
    return out;
}
// Cases no editor above is sure to print: [what, cols, rows, text, the page, the cursor]
const HAND = [
    ["a line longer than the page wraps", 5, 3, "abcdefg", ["abcde", "fg", ""], [2, 1]],
    ["the last column holds the cursor until the next character", 3, 2, "abc\rX", ["Xbc", ""], [1, 0]],
    ["a scroll region scrolls alone", 4, 4, "a\r\nb\r\nc\r\nd\x1b[2;3r\x1b[3;1H\nX", ["a", "c", "X", "d"], [1, 2]],
    ["rows put in and taken out", 4, 3, "a\r\nb\r\nc\x1b[2;1H\x1b[L\x1b[1;1H\x1b[M", ["", "b", ""], [0, 0]],
    ["cells put in, taken out, blanked", 6, 1, "abcdef\x1b[1;2H\x1b[2@\x1b[1;1H\x1b[P\x1b[1;4H\x1b[X", ["  b d"], [3, 0]],
    ["a repeated character and a box line", 6, 1, "x\x1b[3b\x1b(0q\x1b(B", ["xxxx─"], [5, 0]],
    ["reverse index at the top", 3, 2, "a\r\nb\x1b[H\x1bM", ["", "a"], [0, 0]],
    ["leaving gives back what follows", 3, 1, "a\x1b[?1049lrest", ["a"], [1, 0], "rest"],
];
function check(S, refs, say) {
    let bad = 0, n = 0;
    const is = (ok, what, more) => { n++; if (!ok) { bad++; say("    FAIL " + what + (more ? "\n" + more : "")); } };
    for (const r of refs) {
        const text = r.raw.toString("utf8");
        for (const chunk of [1, 7, 1000, 1e9]) {
            const got = page(S, text, chunk), y = got.findIndex((l, i) => l !== (r.ref[i] || "").replace(/\s+$/, ""));
            is(y < 0, r.name + " in chunks of " + chunk + ", row " + y, y < 0 ? "" : "      got  " + got[y] + "\n      want " + r.ref[y]);
        }
    }
    for (const [what, c, r, text, want, cur, rest] of HAND) {
        const s = S.create(c, r), after = S.feed(s, text, () => {});
        const got = want.map((_, y) => S.segments(s, y).map(g => g.text).join("").replace(/\s+$/, ""));
        is(JSON.stringify(got) === JSON.stringify(want) && s.x === cur[0] && s.y === cur[1] && after === (rest || ""), what,
           "      got  " + JSON.stringify([got, s.x, s.y, after]) + "\n      want " + JSON.stringify([want, ...cur, rest || ""]));
    }
    const s = S.create(6, 2);
    S.feed(s, "ab\x1b[7mcd\x1b[m", (pen, p) => { pen.reverse = p === "7"; });
    is(JSON.stringify(S.segments(s, 0).map(g => [g.text, g.reverse])) === '[["ab",false],["cd",true]]', "a colour belongs to its cells");
    S.resize(s, 3, 3);
    is(s.lines.length === 3 && s.lines[0].c.join("") === "abc" && s.lines[2].c.length === 3, "resized");
    return [n, bad];
}
const FAULTS = {
    nowrap: ["(s.wrap || s.x + w > s.cols)", "false"],
    nohold: ["if (len === 0) { s.hold = text.substring(i); return \"\"; }", "if (len === 0) return \"\";"],
    noregion: ["if (s.y === s.bottom) _scroll(s, s.top, s.bottom, 1);", "if (s.y === s.bottom) _scroll(s, 0, s.rows - 1, 1);"],
    noerase: ["case \"K\": _erase(s, s.y,", "case \"K\": if (false) _erase(s, s.y,"],
};
recs.then(list => {
    const refs = list.map(r => Object.assign(r, { ref: reference(r.raw, r.name) }));
    const [n, bad] = check(load(), refs, console.log);
    let blind = 0;
    if (process.env.ARMS)
        for (const f of Object.keys(FAULTS)) {
            const seen = check(load(FAULTS[f]), refs, () => {})[1];
            console.log("    ARM " + f + ": " + (seen ? "seen (" + seen + ")" : "NOT SEEN"));
            blind += seen ? 0 : 1;
        }
    const ok = bad === 0 && blind === 0 && refs.length > 0;
    console.log("UPDATE_TERMINAL RESULT " + (ok ? "PASS" : "FAIL") + " (" + (n - bad) + "/" + n + ", " + refs.map(r => r.name).join(" ") + ")");
    process.exit(ok ? 0 : 1);
});
